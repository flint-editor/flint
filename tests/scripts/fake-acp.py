#!/usr/bin/env python3
"""A fake Agent Client Protocol agent for flint's tests (tests/acp.py): JSON-RPC 2.0 on stdin and stdout, a
message a line. What a prompt's text starts with says what the turn does:

  hello             a Markdown reply in two chunks
  showcase          a long reply with every kind of Markdown block (a look at the chat)
  think             a thought, then a reply
  plan              a plan of three entries, then a reply
  run               an execute tool call with a command and its output
  edit PATH TEXT    a tool call with a diff of PATH (old text: the file's, new text: TEXT), permission asked;
                    allowed: the file is written and the call completes; rejected: the call fails
  write PATH TEXT   the file written through the client (fs/write_text_file)
  read PATH         the file read through the client (fs/read_text_file), its text the reply
  work [PATH]       three tool calls in a row (a read, an edit with its diff, a command), then a reply
  slow              nothing until session/cancel: the turn ends cancelled
  refuse            stopReason refusal
  die               the process exits in the middle of the turn
  ask               Claude's AskUserQuestion: elicitation/create (a form); the reply holds the answer
  notice            a notice update (warning)
  stream [running]  a command's output in the terminal _meta, then exit 2 (running: no end)
  shell PATH TEXT   the file written straight to disk, as a command would (no diff): an execute call
  (anything else)   the prompt's blocks echoed as the reply

  fail              the prompt is answered with an error (once: the next one works)
  config            the reply names the mode, model and thought level in effect

FAKE_ACP_LEVELS=a,b,c sets the thought levels (with FAKE_ACP_OPTIONS).
FAKE_ACP_OPTIONS=1 offers config options (mode ask/code/auto, model small/large, thought_level low/medium/
high) and takes session/set_config_option; FAKE_ACP_MODELS=1 offers "models" and takes session/set_model
instead. FAKE_ACP_HTTP=1 says it takes http MCP servers. FAKE_ACP_COMMANDS=1 offers three slash commands
(available_commands_update after session/new).
FAKE_ACP_REPLY=TEXT answers every prompt with TEXT (after FAKE_ACP_DELAY seconds); FAKE_ACP_WORD=slow (or
another word of the list above) makes every prompt that turn.
FAKE_ACP_LOG names a file every message received is appended to (a line each). FAKE_ACP_LOAD=1 offers
loadSession, FAKE_ACP_RESUME=1 sessionCapabilities.resume, FAKE_ACP_AUTH=1 answers session/new with -32000."""
import json
import os
import time
import sys

LOG = os.environ.get('FAKE_ACP_LOG')
pending = {}        # id of a request of ours -> what to do with its answer
next_id = [100]
authed = [None]
session = ['sess-1']
turn = {}           # the prompt request being served: id, and the state of a multi-step turn
config = {'mode': 'ask', 'model': 'small', 'thought_level': 'medium'}
# FAKE_ACP_LEVELS=a,b,c: the thought levels offered (ids; the label is the id capitalized), else low/medium/high
LEVELS = [(l, l.capitalize(), '') for l in os.environ.get('FAKE_ACP_LEVELS', 'low,medium,high').split(',')]
failed = [False]


def options():
    def option(ident, name, category, values):
        return {'id': ident, 'name': name, 'category': category, 'type': 'select', 'currentValue': config[ident],
                'options': [{'value': v, 'name': n, 'description': d} for v, n, d in values]}
    return [option('mode', 'Mode', 'mode', [('ask', 'Ask', 'Ask before every edit'),
                                             ('code', 'Code', 'Edit without asking'),
                                             ('auto', 'Auto', 'Decide by itself')]),
            option('model', 'Model', 'model', [('small', 'Small', 'Fast'), ('large', 'Large', 'Thorough')]),
            option('thought_level', 'Thinking', 'thought_level', LEVELS)]


def session_result(base):
    if os.environ.get('FAKE_ACP_OPTIONS'):
        base['configOptions'] = options()
    elif os.environ.get('FAKE_ACP_MODELS'):
        base['models'] = {'currentModelId': config['model'], 'availableModels': [
            {'modelId': 'small', 'name': 'Small', 'description': 'Fast'},
            {'modelId': 'large', 'name': 'Large', 'description': 'Thorough'}]}
    return base


def log(message):
    if LOG:
        with open(LOG, 'a', encoding='utf-8') as out:
            out.write(json.dumps(message) + '\n')


def send(message):
    message['jsonrpc'] = '2.0'
    sys.stdout.write(json.dumps(message) + '\n')
    sys.stdout.flush()


def update(body):
    send({'method': 'session/update', 'params': {'sessionId': session[0], 'update': body}})


def say(text):
    update({'sessionUpdate': 'agent_message_chunk', 'content': {'type': 'text', 'text': text}})


def ask(method, params, then):
    next_id[0] += 1
    pending[next_id[0]] = then
    send({'id': next_id[0], 'method': method, 'params': params})


def end(reason='end_turn'):
    if 'id' in turn:
        send({'id': turn.pop('id'), 'result': {'stopReason': reason}})
    turn.clear()


def prompt(params):
    text = ''.join(block.get('text', '') for block in params['prompt'] if block.get('type') == 'text')
    last = params['prompt'][-1].get('text', '')
    word, _, rest = last.partition(' ')
    if os.environ.get('FAKE_ACP_WORD'):         # every prompt does this, whatever it says
        word = os.environ['FAKE_ACP_WORD']
    if os.environ.get('FAKE_ACP_REPLY') and not os.environ.get('FAKE_ACP_WORD'):
        if os.environ.get('FAKE_ACP_DELAY'):
            time.sleep(float(os.environ['FAKE_ACP_DELAY']))
        say(os.environ['FAKE_ACP_REPLY'])
        end()
    elif word == 'hello':
        say('# Hello\n\nThis is **bold** and `code`.\n\n')
        say('- one\n- two\n\n```python\nprint("hi")\n```\n')
        end()
    elif word == 'showcase':
        say("It looks like the installer's argument parsing is the part to cover. Here is what I'd add:\n\n"
            "## Tests to add\n\n"
            "1. **Unknown flag**: `--frobnicate` should fail with a usage message\n"
            "2. **Missing value**: `--dir` with nothing after it\n"
            "3. **Repeated flag**: the last `--mode` wins\n\n"
            "| Case | Input | Expected |\n|---|---|---|\n"
            "| unknown | `--frobnicate` | error |\n| missing | `--dir` | error |\n| repeat | `--mode a --mode b` | `b` |\n\n"
            "### Example\n\n"
            "```go\nfunc TestParseArgsUnknownFlag(t *testing.T) {\n\t_, err := parseArgs([]string{\"--frobnicate\"})\n"
            "\tif err == nil {\n\t\tt.Fatal(\"want an error\")\n\t}\n}\n```\n\n"
            "> Table-driven tests keep these short: one struct per case.\n\n"
            "Want me to write them into `cmd/installer/args_test.go`?")
        end()
    elif word == 'think':
        update({'sessionUpdate': 'agent_thought_chunk', 'content': {'type': 'text', 'text': 'Let me think.'}})
        say('Thought about it.')
        end()
    elif word == 'plan':
        update({'sessionUpdate': 'plan', 'entries': [
            {'content': 'Read the code', 'priority': 'high', 'status': 'completed'},
            {'content': 'Change it', 'priority': 'medium', 'status': 'in_progress'},
            {'content': 'Test it', 'priority': 'low', 'status': 'pending'}]})
        say('Planned.')
        end()
    elif word == 'run':
        update({'sessionUpdate': 'tool_call', 'toolCallId': 'call-run', 'title': 'Run the tests', 'kind': 'execute',
                'status': 'in_progress', 'rawInput': {'command': 'make test'}})
        update({'sessionUpdate': 'tool_call_update', 'toolCallId': 'call-run', 'status': 'completed',
                'content': [{'type': 'content', 'content': {'type': 'text', 'text': 'ok: 3 passed'}}]})
        say('Tests pass.')
        end()
    elif word == 'work':
        path = rest.strip() or '/tmp/a.txt'
        update({'sessionUpdate': 'tool_call', 'toolCallId': 'w-read', 'title': 'Read ' + path, 'kind': 'read',
                'status': 'in_progress', 'locations': [{'path': path}]})
        update({'sessionUpdate': 'tool_call_update', 'toolCallId': 'w-read', 'status': 'completed',
                'content': [{'type': 'content', 'content': {'type': 'text', 'text': '```\none\ntwo\nthree\n```'}}]})
        update({'sessionUpdate': 'tool_call', 'toolCallId': 'w-edit', 'title': 'Edit `' + path + '`', 'kind': 'edit',
                'status': 'completed', 'locations': [{'path': path}],
                'content': [{'type': 'diff', 'path': path, 'oldText': 'one\ntwo\nthree\n',
                             'newText': 'one\n2\nthree\nfour\n'}]})
        update({'sessionUpdate': 'tool_call', 'toolCallId': 'w-run', 'title': '`./build.sh`', 'kind': 'execute',
                'status': 'in_progress', 'rawInput': {'command': './build.sh'}})
        update({'sessionUpdate': 'tool_call_update', 'toolCallId': 'w-run', 'status': 'completed',
                'content': [{'type': 'content', 'content': {'type': 'text', 'text': 'translated 316 files\nbuild/flint 43.1 MB · ok'}}]})
        say('Done. The list header now shows one `New` button.')
        end()
    elif word == 'edit':
        path, _, new = rest.partition(' ')
        new = new.replace('\\n', '\n')
        try:
            with open(path, encoding='utf-8') as source:
                old = source.read()
        except FileNotFoundError:
            old = None
        call = {'toolCallId': 'call-edit-' + os.path.basename(path), 'title': 'Edit ' + os.path.basename(path),
                'kind': 'edit', 'status': 'pending', 'locations': [{'path': path, 'line': 1}],
                'content': [{'type': 'diff', 'path': path, 'oldText': old, 'newText': new}]}
        update(dict(call, sessionUpdate='tool_call'))

        def decided(result):
            outcome = result.get('outcome', {})
            if outcome.get('outcome') == 'selected' and outcome.get('optionId', '').startswith('allow'):
                with open(path, 'w', encoding='utf-8') as out:
                    out.write(new)
                update({'sessionUpdate': 'tool_call_update', 'toolCallId': call['toolCallId'],
                        'status': 'completed'})
                say('Edited.')
                end()
            elif outcome.get('outcome') == 'cancelled':
                end('cancelled')
            else:
                update({'sessionUpdate': 'tool_call_update', 'toolCallId': call['toolCallId'], 'status': 'failed'})
                say('Not edited.')
                end()
        ask('session/request_permission', {'sessionId': session[0], 'toolCall': call, 'options': [
            {'optionId': 'allow-once', 'name': 'Allow', 'kind': 'allow_once'},
            {'optionId': 'allow-always', 'name': 'Always allow', 'kind': 'allow_always'},
            {'optionId': 'reject-once', 'name': 'Reject', 'kind': 'reject_once'}]}, decided)
    elif word == 'exec':
        # a command that asks first (Auto's rules: acp_auto.s)
        call = {'toolCallId': 'call-exec', 'title': rest, 'kind': 'execute', 'status': 'pending',
                'rawInput': {'command': rest}}
        update(dict(call, sessionUpdate='tool_call'))

        def ran(result):
            outcome = result.get('outcome', {})
            say('Ran.' if outcome.get('optionId', '').startswith('allow') else 'Not run.')
            end()
        ask('session/request_permission', {'sessionId': session[0], 'toolCall': call, 'options': [
            {'optionId': 'allow-once', 'name': 'Allow', 'kind': 'allow_once'},
            {'optionId': 'reject-once', 'name': 'Reject', 'kind': 'reject_once'}]}, ran)
    elif word == 'ask':
        # Claude's AskUserQuestion as claude-agent-acp sends it: elicitation/create, a form
        def answered(result):
            say('Answers: ' + json.dumps(result, sort_keys=True))
            end()
        ask('elicitation/create', {'sessionId': session[0], 'mode': 'form', 'message': 'Please answer the following questions.',
            'requestedSchema': {'type': 'object', 'properties': {
                'question_0': {'type': 'string', 'title': 'Database', 'description': 'Which database?',
                               'oneOf': [{'const': 'Postgres', 'title': 'Postgres', 'description': 'relational'},
                                         {'const': 'SQLite', 'title': 'SQLite'}]},
                'question_0_custom': {'type': 'string', 'title': 'Other'},
                'question_1': {'type': 'array', 'title': 'Extras', 'description': 'Which extras?',
                               'items': {'anyOf': [{'const': 'cache', 'title': 'cache'},
                                                   {'const': 'search', 'title': 'search'},
                                                   {'const': 'queue', 'title': 'queue'}]}},
                'question_1_custom': {'type': 'string', 'title': 'Other'},
                'confirm': {'type': 'boolean', 'title': 'Confirm'}}}}, answered)
    elif word == 'notice':
        update({'sessionUpdate': 'notice', 'severity': 'warning', 'title': 'Context compacted',
                'description': 'Older messages were summarized.'})
        say('Noted.')
        end()
    elif word == 'stream':
        # a command whose output comes as it runs, in the terminal _meta (as claude-agent-acp sends it)
        update({'sessionUpdate': 'tool_call', 'toolCallId': 'call-st', 'title': 'make test', 'kind': 'execute',
                'status': 'in_progress', 'rawInput': {'command': 'make test'},
                '_meta': {'terminal_info': {'terminal_id': 'call-st'}}})
        update({'sessionUpdate': 'tool_call_update', 'toolCallId': 'call-st',
                '_meta': {'terminal_output_delta': {'terminal_id': 'call-st', 'data': 'one\r\n'}}})
        update({'sessionUpdate': 'tool_call_update', 'toolCallId': 'call-st',
                '_meta': {'terminal_output_delta': {'terminal_id': 'call-st', 'data': '\x1b[31mtwo\x1b[0m\n'}}})
        if rest != 'running':
            update({'sessionUpdate': 'tool_call_update', 'toolCallId': 'call-st', 'status': 'failed',
                    'content': [{'type': 'terminal', 'terminalId': 'call-st'}],
                    '_meta': {'terminal_exit': {'terminal_id': 'call-st', 'exit_code': 2, 'signal': None}}})
        say('Done.')
        end()
    elif word == 'shell':
        # a command that writes the file itself (as cat > PATH would): no diff, no fs/write_text_file
        path, _, new = rest.partition(' ')
        time.sleep(0.5)                 # (a real agent thinks first: flint's snapshot comes before)
        with open(path, 'w') as f:
            f.write(new.replace('\\n', '\n'))
        update({'sessionUpdate': 'tool_call', 'toolCallId': 'call-sh', 'title': 'cat > ' + path,
                'kind': 'execute', 'status': 'completed', 'rawInput': {'command': 'cat > ' + path}})
        say('Done.')
        end()
    elif word == 'write':
        path, _, new = rest.partition(' ')

        def written(result):
            say('Written.' if result is not None else 'Not written.')
            end()
        ask('fs/write_text_file', {'sessionId': session[0], 'path': path, 'content': new.replace('\\n', '\n')},
            written)
    elif word == 'read':
        def got(result):
            say('It says: ' + (result or {}).get('content', '(error)'))
            end()
        params = {'sessionId': session[0], 'path': rest}
        if ':' in rest:
            path, line, limit = rest.split(':')
            params = {'sessionId': session[0], 'path': path, 'line': int(line), 'limit': int(limit)}
        ask('fs/read_text_file', params, got)
    elif word == 'slow':
        say('Working on it')
        turn['slow'] = True
    elif word == 'refuse':
        end('refusal')
    elif word == 'fail' and not failed[0]:
        failed[0] = True
        send({'id': turn.pop('id'), 'error': {'code': -32603, 'message': 'The model is overloaded'}})
        turn.clear()
    elif word == 'config':
        say('mode=%(mode)s model=%(model)s thought_level=%(thought_level)s' % config)
        end()
    elif word == 'die':
        say('About to go')
        sys.stderr.write('fake-acp: fatal: out of luck\n')
        sys.stderr.flush()
        os._exit(3)
    else:
        say('You said: ' + text)
        end()


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        message = json.loads(line)
        log(message)
        method = message.get('method')
        if method is None:                      # an answer to a request of ours
            then = pending.pop(message.get('id'), None)
            if then:
                then(message.get('result'))
            continue
        ident = message.get('id')
        params = message.get('params', {})
        if method == 'initialize':
            caps = {'promptCapabilities': {'image': True, 'embeddedContext': True}}
            if os.environ.get('FAKE_ACP_LOAD'):
                caps['loadSession'] = True
            if os.environ.get('FAKE_ACP_RESUME'):
                caps['sessionCapabilities'] = {'resume': {}}
            if os.environ.get('FAKE_ACP_HTTP'):
                caps['mcpCapabilities'] = {'http': True}
            if os.environ.get('FAKE_ACP_LIST'):
                caps.setdefault('sessionCapabilities', {})['list'] = {}
            methods = []
            if os.environ.get('FAKE_ACP_AUTH_METHODS'):
                methods = [{'id': 'browser', 'name': 'Log in with Fake', 'description': 'Opens a browser'},
                           {'id': 'key', 'name': 'Use an API key'}]
            send({'id': ident, 'result': {'protocolVersion': 1, 'agentCapabilities': caps, 'authMethods': methods}})
        elif method == 'authenticate':
            authed[0] = params.get('methodId')
            send({'id': ident, 'result': {}})
        elif method == 'session/list':
            send({'id': ident, 'result': {'sessions': [
                {'sessionId': 'outside-1', 'cwd': params.get('cwd', '/'), 'title': 'Fix flaky test',
                 'updatedAt': '2026-12-21T09:12:00Z'},
                {'sessionId': session[0], 'cwd': params.get('cwd', '/'), 'title': 'This one'}]}})
        elif method == 'session/new':
            if os.environ.get('FAKE_ACP_AUTH') and not authed[0]:
                send({'id': ident, 'error': {'code': -32000, 'message': 'Authentication required'}})
                continue
            send({'id': ident, 'result': session_result({'sessionId': session[0], 'modes': {
                'currentModeId': 'ask', 'availableModes': [
                    {'id': 'ask', 'name': 'Ask', 'description': 'Ask before every edit'},
                    {'id': 'code', 'name': 'Code', 'description': 'Edit without asking'},
                    {'id': 'auto', 'name': 'Auto', 'description': 'Decide by itself'}]}})})
            if os.environ.get('FAKE_ACP_COMMANDS'):
                update({'sessionUpdate': 'available_commands_update', 'availableCommands': [
                    {'name': 'review', 'description': 'Review the working tree'},
                    {'name': 'resume', 'description': 'Continue a previous thread'},
                    {'name': 'release-notes', 'description': 'Skill \u00b7 project'}]})
        elif method in ('session/load', 'session/resume'):
            if os.environ.get('FAKE_ACP_FORGOT'):
                send({'id': ident, 'error': {'code': -32002, 'message': 'No such session'}})
                continue
            session[0] = params['sessionId']
            if method == 'session/load':        # the history again: flint must not show it twice
                update({'sessionUpdate': 'user_message_chunk', 'content': {'type': 'text', 'text': 'old prompt'}})
                update({'sessionUpdate': 'agent_message_chunk', 'content': {'type': 'text', 'text': 'old reply'}})
            send({'id': ident, 'result': session_result({})})
        elif method == 'session/set_mode':
            config['mode'] = params['modeId']
            send({'id': ident, 'result': {}})
            update({'sessionUpdate': 'current_mode_update', 'currentModeId': params['modeId']})
        elif method == 'session/set_config_option' and os.environ.get('FAKE_ACP_OPTIONS'):
            config[params['configId']] = params['value']
            send({'id': ident, 'result': {'configOptions': options()}})
        elif method == 'session/set_model' and os.environ.get('FAKE_ACP_MODELS'):
            config['model'] = params['modelId']
            send({'id': ident, 'result': {}})
        elif method == 'session/prompt':
            turn.clear()
            turn['id'] = ident
            prompt(params)
        elif method == 'session/cancel':
            if turn.get('slow'):
                end('cancelled')
        elif ident is not None:
            send({'id': ident, 'error': {'code': -32601, 'message': 'Method not found'}})


if __name__ == '__main__':
    main()
