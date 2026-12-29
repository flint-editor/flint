#!/usr/bin/env python3
"""A model behind an OpenAI-compatible API in the agents panel (src/app/acp_local.s): [agents] local_url and
local_model make the agent "local", which the picker offers; its threads are ACP threads whose agent is
flint's own, talking to the chat completions endpoint. Against tests/scripts/fake-openai.py, over the control
socket, with tests/acp.py's harness."""
import json
import subprocess
import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import acp  # noqa: E402  (the harness: AcpCase)

SERVER = acp.ROOT / 'tests/scripts/fake-openai.py'


class LocalCase(acp.AcpCase):
    def setUp(self):
        super().setUp()
        self.server = None
        self.server_log = self.work / 'openai.log'

    def tearDown(self):
        if self.server:
            self.server.kill()
            self.server.wait()
        super().tearDown()

    def serve(self, key=None):
        """the fake server started; its base URL"""
        port_file = self.work / 'port'
        command = [str(acp.PYTHON), str(SERVER), '--port-file', str(port_file), '--log', str(self.server_log)]
        if key:
            command += ['--key', key]
        errors = self.work / 'openai.err'
        with open(errors, 'wb') as err:
            self.server = subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=err)
        deadline = time.monotonic() + 30
        while not port_file.exists():
            if time.monotonic() > deadline or self.server.poll() is not None:
                self.fail('the fake server did not start: ' + errors.read_text(errors='replace'))
            time.sleep(0.01)
        return f'http://127.0.0.1:{port_file.read_text()}/v1'

    def local(self, url, model='tiny', key=None, more=''):
        """flint with the local model set up"""
        lines = f'local_url = {url}\nlocal_model = {model}\n'
        if key:
            lines += f'local_key = {key}\n'
        self.start(agents=lines + more)

    def new(self):
        self.command('agent-new acp:local')

    def requests(self):
        if not self.server_log.exists():
            return []
        return [json.loads(line) for line in self.server_log.read_text(encoding='utf-8').splitlines()]

    def leftovers(self):
        """the request files in flint's state folder"""
        return [p.name for p in self.work.rglob('*.local-*')]


class LocalModelTest(LocalCase):
    def test_the_picker_offers_it_once_it_is_set_up(self):
        self.start(agents='')
        pick = self.command('print-acp-pick')
        self.assertIn('agents=0', pick)
        self.assertIn('local off', pick)
        output, ok = self.reply('agent-new acp:local')
        self.assertFalse(ok, output)
        self.stop()
        self.local(self.serve())
        pick = self.command('print-acp-pick')
        self.assertIn('agents=1 pick=local', pick)
        self.assertIn('local on', pick)
        self.assertIn('agent local :local', self.command('print-acp'))

    def test_a_reply_streams_into_the_thread(self):
        self.local(self.serve())
        self.new()
        self.prompt('hello')
        rows = self.rows()
        self.assertIn('text hello', rows)
        self.assertIn('text # Hello', rows)
        drawn = self.command('print-agent-row 2')       # one reply of both chunks, drawn as Markdown
        for block in ('heading:1 Hello', 'para This is bold and code.', 'list 2 items'):
            self.assertIn(block, drawn)
        sent = self.requests()
        self.assertEqual(len(sent), 1)
        self.assertEqual(sent[0]['path'], '/v1/chat/completions')
        self.assertIsNone(sent[0]['auth'])
        body = sent[0]['body']
        self.assertEqual(body['model'], 'tiny')
        self.assertIs(body['stream'], True)
        self.assertEqual([m['role'] for m in body['messages']], ['system', 'user'])
        self.assertIn(str(self.project), body['messages'][0]['content'])
        self.assertEqual(body['messages'][1]['content'], 'hello')
        self.assertIn('session local ', self.command('print-acp'))
        self.assertIn('local: hello', self.command('print-agents'))
        self.assertEqual(self.leftovers(), [])              # the request's files are gone

    def test_it_answers_a_request_with_no_thread(self):
        # the default agent's requests (commit drafts, inline suggestions: acp_once.s) reach it too
        self.local(self.serve(), more='[ai]\ndefault_agent = local\n')
        self.command('acp-once 0 draft this')
        deadline = time.monotonic() + 10
        while ' state=3 ' not in self.command('print-acp-once 0'):
            self.assertLess(time.monotonic(), deadline, self.command('print-acp-once 0'))
            self.command('wait 50')
        self.assertIn('text=You said: draft this (2 messages, model tiny)', self.command('print-acp-once 0'))
        self.assertEqual([m['role'] for m in self.requests()[0]['body']['messages']], ['system', 'user'])
        self.assertNotIn('draft this', self.command('print-agents'))     # no thread of it
        self.command('acp-once 0 and again')                           # a second one: a session of its own again
        deadline = time.monotonic() + 10
        while 'and again' not in self.command('print-acp-once 0'):
            self.assertLess(time.monotonic(), deadline, self.command('print-acp-once 0'))
            self.command('wait 50')
        self.assertIn('(2 messages', self.command('print-acp-once 0'))

    def test_the_thread_so_far_goes_with_each_prompt(self):
        self.local(self.serve())
        self.new()
        self.prompt('first question')
        self.prompt('second question')
        self.assertIn('You said: second question (4 messages, model tiny)', self.rows())
        body = self.requests()[1]['body']
        self.assertEqual([m['role'] for m in body['messages']], ['system', 'user', 'assistant', 'user'])
        self.assertEqual(body['messages'][1]['content'], 'first question')
        self.assertEqual(body['messages'][2]['content'], 'You said: first question (2 messages, model tiny)')
        self.assertEqual(body['messages'][3]['content'], 'second question')

    def test_it_goes_on_after_a_restart(self):
        url = self.serve()
        self.local(url)
        self.new()
        self.prompt('first question')
        self.stop()
        self.local(url)
        self.assertIn('local: first question', self.command('print-agents 1'))
        self.prompt('second question')
        self.assertIn('(4 messages, model tiny)', self.rows())
        self.assertNotIn(' error ', self.rows())

    def test_thinking_is_a_thinking_row(self):
        self.local(self.serve())
        self.new()
        self.prompt('think')
        rows = self.rows()
        self.assertIn(' thinking ', rows)
        self.assertIn('Let me think.', rows)
        self.assertIn('Thought about it.', rows)

    def test_a_server_that_does_not_stream(self):
        self.local(self.serve())
        self.new()
        self.prompt('plain')
        self.assertIn('The whole reply at once.', self.rows())

    def test_the_key_is_a_bearer_token_and_never_an_argument(self):
        self.local(self.serve(key='sk-test-123'), key='sk-test-123')
        self.new()
        self.command('agent-prompt slow')
        self.command('wait-agent working 10000')
        deadline = time.monotonic() + 10
        while not self.requests():
            self.assertLess(time.monotonic(), deadline)
            time.sleep(0.02)
        listing = subprocess.run(['ps', '-axww', '-o', 'command'], capture_output=True, text=True).stdout
        curls = [line for line in listing.splitlines() if 'curl' in line and '.local-' in line]
        self.assertTrue(curls, listing)
        self.assertNotIn('sk-test-123', '\n'.join(curls))
        self.command('agent-stop')
        self.command('wait-agent ready 10000')
        self.assertEqual(self.requests()[0]['auth'], 'Bearer sk-test-123')
        self.assertEqual(self.leftovers(), [])

    def test_a_wrong_key_shows_the_servers_words(self):
        self.local(self.serve(key='right'), key='wrong')
        self.new()
        self.command('agent-prompt hello')
        self.command('wait-agent ready 10000')
        rows = self.rows()
        self.assertIn('HTTP 401', rows)
        self.assertIn('Invalid API key', rows)

    def test_stop_ends_the_request(self):
        self.local(self.serve())
        self.new()
        self.command('agent-prompt slow')
        self.command('wait-agent working 10000')
        end = time.time() + 10                              # the reply's start is there
        while 'Working on it' not in self.rows() and time.time() < end:
            time.sleep(0.05)
        self.command('agent-stop')
        self.command('wait-agent ready 10000')
        self.assertIn('Working on it', self.rows())
        self.prompt('after the stop')                       # and the thread goes on
        self.assertIn('You said: after the stop', self.rows())

    def test_an_error_of_the_server_and_a_missing_model(self):
        url = self.serve()
        self.local(url, model='missing')
        self.new()
        self.command('agent-prompt hello')
        self.command('wait-agent ready 10000')
        rows = self.rows()
        self.assertIn('HTTP 404', rows)
        self.assertIn('HTTP 404: model "missing" not', rows)   # (the dump cuts a row's text short)
        self.stop()
        self.local(url)
        self.new()
        self.command('agent-prompt fail')
        self.command('wait-agent ready 10000')
        rows = self.rows()
        self.assertIn('HTTP 500', rows)
        self.assertIn('HTTP 500: The model is overload', rows)
        self.prompt('hello')                                # the next prompt works
        self.assertIn('text # Hello', self.rows())

    def test_no_server(self):
        self.local('http://127.0.0.1:9/v1')                 # nothing listens on the discard port
        self.new()
        self.command('agent-prompt hello')
        self.command('wait-agent ready 15000')
        rows = self.rows()
        self.assertIn('http://127.0.0.1:9/v1 did not answer', rows)

    def test_the_url_may_end_with_a_slash_or_the_endpoint(self):
        url = self.serve()
        self.local(url + '/')
        self.new()
        self.prompt('hello')
        self.stop()
        self.local(url + '/chat/completions')
        self.new()
        self.prompt('hello')
        self.assertEqual([r['path'] for r in self.requests()], ['/v1/chat/completions'] * 2)

    def test_beside_another_agent(self):
        self.local(self.serve(), more=f'acp.fake = {acp.PYTHON} {acp.FAKE}\n')
        self.assertIn('agents=2 pick=fake', self.command('print-acp-pick'))     # the config's own first
        self.command('agent-new acp:fake')
        self.prompt('hello')
        self.new()
        self.prompt('to the local one')
        self.assertIn('You said: to the local one', self.rows())
        config = self.config.read_text(encoding='utf-8')
        self.assertNotIn('acp.local', config)               # flint's own agent is never written as a command


if __name__ == '__main__':
    unittest.main()
