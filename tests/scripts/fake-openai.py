#!/usr/bin/env python3
"""A fake OpenAI-compatible server for flint's tests (tests/acp-local.py): POST /v1/chat/completions on
127.0.0.1, as Ollama, LM Studio, llama.cpp's server and vLLM serve it. usage:

  fake-openai.py --port-file FILE [--log FILE] [--key KEY]

The port it listens on (one the system picked) is written to --port-file once it listens. Every request is
appended to --log as a line of JSON: {"path", "auth" (the Authorization header), "body" (the parsed JSON)}.
With --key, a request without "Authorization: Bearer KEY" gets 401 and an OpenAI error body.

What the last message's text starts with says what the answer is (the answer streams as server-sent events
unless said otherwise):

  hello      a Markdown reply in two chunks
  think      reasoning_content in two chunks, then a reply
  slow       one chunk, then nothing until the client goes
  fail       HTTP 500 {"error": {"message": "The model is overloaded"}}
  plain      the whole reply as one JSON document (a server that ignores "stream")
  (else)     "You said: TEXT (N messages, model MODEL)", N the request's messages

A request for the model "missing" gets 404 with the words Ollama uses."""
import argparse
import json
import sys
import time
import socketserver
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

args = None


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def server_bind(self):
        # HTTPServer's own asks the resolver for this host's name, which takes many seconds on some
        # machines (macOS CI): the name is not needed
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *a):
        pass

    def answer(self, status, body):
        data = json.dumps(body).encode('utf-8')
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def event(self, delta, finish=None):
        chunk = {'id': 'chatcmpl-1', 'object': 'chat.completion.chunk',
                 'choices': [{'index': 0, 'delta': delta, 'finish_reason': finish}]}
        self.wfile.write(b'data: ' + json.dumps(chunk).encode('utf-8') + b'\n\n')
        self.wfile.flush()

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get('Content-Length', '0')))
        try:
            body = json.loads(raw)
        except ValueError:
            body = None
        auth = self.headers.get('Authorization')
        if args.log:
            with open(args.log, 'a', encoding='utf-8') as out:
                out.write(json.dumps({'path': self.path, 'auth': auth, 'body': body}) + '\n')
        if self.path != '/v1/chat/completions' or body is None:
            return self.answer(404, {'error': {'message': 'no such endpoint: ' + self.path}})
        if args.key and auth != 'Bearer ' + args.key:
            return self.answer(401, {'error': {'message': 'Invalid API key', 'type': 'invalid_request_error'}})
        model = body.get('model')
        if model == 'missing':
            return self.answer(404, {'error': {'message': 'model "missing" not found, try pulling it first'}})
        text = body['messages'][-1]['content']
        word = text.split(' ', 1)[0].strip()
        if word == 'fail':
            return self.answer(500, {'error': {'message': 'The model is overloaded'}})
        if word == 'plain':
            return self.answer(200, {'choices': [{'index': 0, 'finish_reason': 'stop', 'message': {
                'role': 'assistant', 'content': 'The whole reply at once.'}}]})
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.send_header('Connection', 'close')
        self.end_headers()
        self.close_connection = True
        self.event({'role': 'assistant', 'content': ''})
        if word == 'hello':
            self.event({'content': '# Hello\n\nThis is **bold** and `code`.\n\n'})
            self.event({'content': '- one\n- two\n'})
        elif word == 'think':
            self.event({'reasoning_content': 'Let me'})     # a model's tokens carry their blank in front
            self.event({'reasoning_content': ' think.'})
            self.event({'content': 'Thought about it.'})
        elif word == 'slow':
            self.event({'content': 'Working on it'})
            try:
                while True:                     # until the client goes (flint's Stop ends curl)
                    time.sleep(0.05)
                    self.wfile.write(b': waiting\n\n')
                    self.wfile.flush()
            except OSError:
                return
        else:
            self.event({'content': 'You said: ' + text})
            self.event({'content': ' (%d messages, model %s)' % (len(body['messages']), model)})
        self.event({}, 'stop')
        self.wfile.write(b'data: [DONE]\n\n')
        self.wfile.flush()


def main():
    global args
    parser = argparse.ArgumentParser()
    parser.add_argument('--port-file', required=True)
    parser.add_argument('--log')
    parser.add_argument('--key')
    args = parser.parse_args()
    server = Server(('127.0.0.1', 0), Handler)
    with open(args.port_file + '.tmp', 'w', encoding='utf-8') as out:
        out.write(str(server.server_address[1]))
    import os
    os.replace(args.port_file + '.tmp', args.port_file)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == '__main__':
    sys.exit(main())
