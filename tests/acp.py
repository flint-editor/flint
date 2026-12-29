#!/usr/bin/env python3
"""ACP agents in the agents panel, against the fake agent (tests/scripts/fake-acp.py), over the control
socket. Every flint gets its own HOME and XDG folders and a config whose [agents] section names the fake
as acp.fake; the environment has no CLAUDE* or ANTHROPIC* variable and TERM is set, so flint uses that
environment instead of asking a login shell for one."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()
FAKE = ROOT / 'tests/scripts/fake-acp.py'
PYTHON = Path(sys.executable).resolve()


@unittest.skipIf(os.name == 'nt', 'the control socket is Unix only')
class AcpCase(unittest.TestCase):
    BASE = ('[files]\nrestore_session = false\nrestore_project = false\n'
            '[updates]\ncheck = false\n[git]\nenabled = false\n'
            '[editor]\ncursor_blink = false\n[ui]\nsidebar = false\n')

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-acp-')
        self.work = Path(self.tmp.name).resolve()
        self.project = self.work / 'project'
        self.project.mkdir()
        self.file = self.project / 'a.txt'
        self.file.write_text('one\ntwo\nthree\n', encoding='utf-8')
        self.config = self.work / 'config/flint/config'
        self.config.parent.mkdir(parents=True)
        self.fake_log = self.work / 'fake-acp.log'
        base = {k: v for k, v in os.environ.items() if not k.startswith(('CLAUDE', 'ANTHROPIC'))}
        registry = self.work / 'acp-registry.json'          # no agent to download: a missing program is
        registry.write_text('{"version": "1.0.0", "agents": []}', encoding='utf-8')     # never fetched
        self.env = dict(base, HOME=str(self.work), XDG_CONFIG_HOME=str(self.work / 'config'),
                        XDG_STATE_HOME=str(self.work / 'state'), GIT_CONFIG_NOSYSTEM='1', TERM='dumb',
                        FAKE_ACP_LOG=str(self.fake_log), FLINT_ACP_REGISTRY=registry.as_uri(),
                        FLINT_ACP_MATRIX=(self.work / 'acp-matrix.json').as_uri())
        self.process = self.client = self.reader = None

    def tearDown(self):
        self.stop()
        self.tmp.cleanup()

    def start(self, agents=None, env=None):
        """flint on the project; agents: the [agents] lines (default: acp.fake, the fake agent)."""
        if agents is None:
            agents = f'acp.fake = {PYTHON} {FAKE}\n'
        self.config.write_text(self.BASE + '[agents]\n' + agents, encoding='utf-8')
        control = self.work / 'control'
        if control.exists():
            control.unlink()
        self.process = subprocess.Popen([str(EXE), str(self.project), '--headless', '1280x800',
                                         '--scale', '1', '--control', str(control)],
                                        env=dict(self.env, **(env or {})),
                                        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        self.client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.client.settimeout(30)
        deadline = time.monotonic() + 10
        while True:
            try:
                self.client.connect(str(control))
                break
            except (FileNotFoundError, ConnectionRefusedError):
                if self.process.poll() is not None or time.monotonic() > deadline:
                    self.fail('editor did not start')
                time.sleep(0.01)
        self.reader = self.client.makefile('r', encoding='utf-8')

    def agents_here(self, *names):
        """an environment whose PATH starts with a folder holding programs of those names: the well-known
        agents the picker lists are the ones found there"""
        bin = self.work / 'agentbin'
        bin.mkdir(exist_ok=True)
        for name in names:
            (bin / name).write_text('#!/bin/sh\n')
            (bin / name).chmod(0o755)
        return {'PATH': f'{bin}{os.pathsep}{self.env.get("PATH", os.environ.get("PATH", ""))}'}

    def reply(self, line):
        """Send one control command; its output and whether it answered ok (rather than error)."""
        self.client.sendall((line + '\n').encode('utf-8'))
        output = []
        while True:
            reply = self.reader.readline()
            if reply in ('ok\n', 'error\n'):
                return ''.join(output), reply == 'ok\n'
            self.assertNotEqual(reply, '', line)
            output.append(reply)

    def command(self, line):
        """Send one control command that must answer ok; its output."""
        output, ok = self.reply(line)
        self.assertTrue(ok, line + '\n' + output)
        return output

    def stop(self):
        if self.process is None:
            return
        try:
            self.client.sendall(b'quit\n')
            self.process.wait(timeout=15)
        except Exception:
            self.process.kill()
            self.process.wait()
        self.reader.close()
        self.client.close()
        self.process.stderr.close()
        self.process = None

    def new(self):
        self.command('agent-new acp')

    def prompt(self, text, state='ready'):
        """Send text as a prompt and wait until the conversation is in state."""
        self.command('agent-prompt ' + text)
        self.command(f'wait-agent {state} 10000')

    def rows(self):
        return self.command('print-agent-rows content')

    def sent(self):
        """The messages flint sent the agent, as the fake logged them."""
        out = []
        for line in self.fake_log.read_text(encoding='utf-8').splitlines():
            out.append(json.loads(line))
        return out


class ThreadTest(AcpCase):
    def test_reply_is_markdown_and_saved(self):
        self.start()
        self.assertIn('agent fake ', self.command('print-acp'))
        self.new()
        self.prompt('hello')
        rows = self.rows()
        self.assertIn('0 user', rows)
        self.assertIn('text hello', rows)
        self.assertIn('1 agent', rows)
        self.assertIn('text # Hello', rows)
        drawn = self.command('print-agent-row 2')       # the reply is drawn as its Markdown blocks
        for block in ('heading:1 Hello', 'para This is bold and code.', 'list 2 items', 'code:python 1 lines'):
            self.assertIn(block, drawn)
        first = self.sent()
        self.assertEqual([m.get('method') for m in first[:3]], ['initialize', 'session/new', 'session/prompt'])
        self.assertEqual(first[0]['params']['protocolVersion'], 1)
        self.assertEqual(first[1]['params']['cwd'], str(self.project))
        self.assertIn('session fake ', self.command('print-acp'))
        self.assertIn('fake: hello', self.command('print-agents'))

    def test_thinking_plan_and_command_rows(self):
        self.start()
        self.new()
        self.prompt('think')
        self.prompt('plan')
        self.prompt('run')
        rows = self.rows()
        self.assertIn(' thinking ', rows)
        self.assertIn(' tool ', rows)
        self.assertNotIn('state=failed', rows)

    def test_stop_cancels_the_turn(self):
        self.start()
        self.new()
        self.command('agent-prompt slow')
        self.command('wait-agent working 10000')
        self.command('agent-stop')
        self.command('wait-agent ready 10000')
        self.assertIn('session/cancel', [m.get('method') for m in self.sent()])

    def test_refusal_and_a_dead_agent(self):
        self.start()
        self.new()
        self.prompt('refuse')
        self.command('agent-prompt die')
        self.command('wait-agent failed 10000')
        self.prompt('hello')                    # the next prompt starts the agent again
        self.assertEqual([m.get('method') for m in self.sent()].count('initialize'), 2)

    def test_continues_after_a_restart(self):
        self.start()
        self.new()
        self.prompt('hello')
        self.stop()
        self.start(env={'FAKE_ACP_LOAD': '1'})
        self.assertIn('fake: hello', self.command('print-agents 1'))
        self.assertIn('text # Hello', self.rows())
        self.prompt('hello')
        methods = [m.get('method') for m in self.sent()]
        self.assertIn('session/load', methods)
        self.assertEqual(self.rows().count('text # Hello'), 2)     # the replay is not shown twice

    def test_delete_thread(self):
        self.start()
        self.new()
        self.prompt('hello')
        logs = lambda: [p for p in self.work.rglob('*.jsonl') if '.acp-' in p.name]
        self.assertEqual(len(logs()), 1)
        self.command('agent-list menu hello')
        self.command('menu-pick Delete thread')
        self.assertIn('session fake ', self.command('print-acp'))   # the dialog asks first
        self.command('dialog no')
        self.assertIn('session fake ', self.command('print-acp'))
        self.command('agent-list menu hello')
        self.command('menu-pick Delete thread')
        self.command('dialog yes')
        self.assertNotIn('session fake ', self.command('print-acp'))
        self.assertEqual(logs(), [])
        self.stop()
        self.start()
        self.assertNotIn('session fake ', self.command('print-acp'))   # gone from the list file too

    def test_no_agent_named(self):
        self.start(agents='')
        output, ok = self.reply('agent-new acp')
        self.assertFalse(ok, output)


class PermissionTest(AcpCase):
    def edit(self):
        self.command(f'agent-prompt edit {self.file} one\\nDOS\\nthree\\n')
        self.command('wait-agent waiting 10000')

    def test_allow_writes_the_file_and_shows_the_diff(self):
        self.start()
        self.new()
        self.edit()
        self.assertEqual(self.file.read_text(encoding='utf-8'), 'one\ntwo\nthree\n')
        self.command('agent-card 1')
        self.command('wait-agent ready 10000')
        self.assertEqual(self.file.read_text(encoding='utf-8'), 'one\nDOS\nthree\n')
        rows = self.rows()
        self.assertIn('state=ok flags=diff', rows)
        self.assertIn('- two', rows)
        self.assertIn('+ DOS', rows)

    def test_reject_leaves_the_file(self):
        self.start()
        self.new()
        self.edit()
        self.command('agent-card 3')
        self.command('wait-agent ready 10000')
        self.assertEqual(self.file.read_text(encoding='utf-8'), 'one\ntwo\nthree\n')
        self.assertIn('state=failed', self.rows())

    def test_stop_answers_cancelled(self):
        self.start()
        self.new()
        self.edit()
        self.command('agent-stop')
        self.command('wait-agent ready 10000')
        answers = [m for m in self.sent() if 'result' in m and 'outcome' in (m['result'] or {})]
        self.assertEqual(answers[-1]['result']['outcome'], {'outcome': 'cancelled'})




class QueueTest(AcpCase):
    """Messages sent while a turn runs wait over the box and go one a turn (agentqueue.s)."""
    def texts(self):
        return [l[7:] for l in self.rows().splitlines() if l.startswith('  text ')]

    def test_queued_messages_go_in_order_after_the_turn(self):
        self.start()
        self.new()
        self.command('agent-prompt slow')
        self.command('wait-agent working 10000')
        for text in ('one', 'two', 'three'):
            self.command('agent-prompt ' + text)
        self.command('wait 100')
        queue = self.command('print-agent-queue').splitlines()
        self.assertEqual(queue[0], 'queued 3')
        self.assertNotIn('one', self.texts())                  # over the box, not in the thread
        self.command('agent-queue 2 edit')                     # three: back in the box
        self.command('agent-queue 1 del')                      # two: gone
        self.assertEqual(self.command('print-agent-queue').splitlines()[0], 'queued 1')
        self.command('agent-stop')
        self.command('wait-agent ready 10000')
        self.command('wait 200')
        texts = self.texts()
        self.assertIn('one', texts)
        self.assertNotIn('two', texts)
        self.assertEqual(self.command('print-agent-queue').splitlines()[0], 'queued 0')

    def test_send_now_stops_the_turn_and_goes_first(self):
        self.start()
        self.new()
        self.command('agent-prompt slow')
        self.command('wait-agent working 10000')
        self.command('agent-prompt first')
        self.command('agent-prompt second')
        self.command('agent-queue 1 now')
        self.command('wait-agent ready 10000')
        self.command('wait 300')
        texts = self.texts()
        self.assertLess(texts.index('second'), texts.index('first'))


class TurnRevertTest(AcpCase):
    """Per-turn revert (acp_turns.s): a turn's files back as they were before its prompt, and Undo revert."""
    def test_revert_and_undo_one_turn(self):
        self.start()
        self.new()
        b = self.project / 'b.txt'
        self.prompt(f'write {b} new\\n')                     # row 0: makes b
        self.prompt(f'write {self.file} one\\nTWO\\nthree\\n')   # row 2
        self.prompt(f'write {self.file} one\\nTWO\\nTHREE\\n')   # row 4
        turns = self.command('print-acp-turns')
        self.assertIn('turn 0 ended 1\n  b.txt new', turns)
        self.assertIn('turn 2 ended 1\n  a.txt old', turns)
        self.command('acp-turn 2 revert')
        self.assertEqual(self.file.read_text(), 'one\ntwo\nthree\n')
        turns = self.command('print-acp-turns')
        self.assertIn('turn 2 reverted', turns)
        self.assertIn('turn 4 ended 1\n  a.txt old\n', turns)  # the revert is no turn's
        self.command('acp-turn 2 undo')
        self.assertEqual(self.file.read_text(), 'one\nTWO\nTHREE\n')
        self.command('acp-turn 0 revert')                     # the agent made it: removed
        self.assertFalse(b.exists())

    def test_tell_puts_a_note_in_the_next_message(self):
        self.start()
        self.new()
        b = self.project / 'b.txt'
        self.prompt(f'write {b} new\\n')
        self.command('acp-turn 0 tell')
        self.command('type hello')
        self.command('key Return')
        self.command('wait-agent ready 10000')
        prompt = [m for m in self.sent() if m.get('method') == 'session/prompt'][-1]['params']['prompt']
        self.assertIn('b.txt (deleted', prompt[0]['text'])
        self.assertEqual(prompt[-1]['text'], 'hello')


class NotifyTest(AcpCase):
    """Banners for a finished turn and a waiting agent, the Dock badge, a banner's Allow once (agentnotify.s;
    a headless run only notes them)."""
    def start(self, agents=None, env=None):
        if agents is None:
            agents = f'acp.fake = {PYTHON} {FAKE}\n'
        return super().start(agents='notify_background_only = false\n' + agents, env=env)

    def test_finished_waiting_badge_and_allow(self):
        self.start()
        self.new()
        self.prompt(f'write {self.project / "b.txt"} new\\n')
        self.command(f'agent-prompt edit {self.file} one\\nDOS\\nthree\\n')
        self.command('wait-agent waiting 10000')
        self.command('wait 100')
        out = self.command('print-agent-notify').splitlines()
        self.assertTrue(out[0].startswith('notify 0 fake finished|'), out)
        self.assertIn('1 file changed', out[0])
        self.assertTrue(out[1].startswith('notify 1 fake is waiting for you|'), out)
        self.assertEqual(out[-1], 'badge 1')
        sid = out[1].rsplit('|', 1)[1]
        self.command(f'agent-notify-click {sid} allow')
        self.command('wait-agent ready 10000')
        self.assertEqual(self.file.read_text(), 'one\nDOS\nthree\n')
        self.command('wait 100')
        self.assertEqual(self.command('print-agent-notify').splitlines()[-1], 'badge 0')

    def test_quiet_while_in_front_by_default(self):
        AcpCase.start(self)
        self.new()
        self.prompt('hello')
        self.assertEqual(self.command('print-agent-notify'), 'badge 0\n')


class SearchTest(AcpCase):
    """The Search tab: what was said in every thread, and a result opened at its message (agsearch.s)."""
    def test_messages_found_and_opened(self):
        self.start()
        self.new()
        self.prompt('why does the snapshot miss files?')
        self.prompt('another question')
        self.prompt('skip the Snapshot when off')
        self.command('agent-search tab')
        self.command('agent-list search snapshot')
        out = self.command('print-agent-search').splitlines()
        self.assertEqual(out[0], 'search snapshot hits=4 threads=1')
        self.assertIn('hit 0 you 0 ', out[1])
        self.assertTrue(out[2].endswith('|You said: why does the snapshot miss files?'), out[2])
        self.assertIn('hit 3 agent 3 ', out[4])
        self.command('agent-search open 2')                 # your third message: the second matching one
        self.assertIn('band 3/4', self.command('print-agent-search'))
        self.command('agent-search step 1')
        self.assertIn('band 4/4', self.command('print-agent-search'))
        self.command('agent-list search x')                # one letter: nothing is searched
        self.assertIn('hits=0', self.command('print-agent-search'))


class SignInTest(AcpCase):
    """An agent that is not signed in and says how: flint's card with its methods, authenticate, then the session
    and the message that waited (agent_acp.s: ask_auth, auth_pick)."""
    def test_card_authenticate_then_the_prompt(self):
        self.start(env={'FAKE_ACP_AUTH': '1', 'FAKE_ACP_AUTH_METHODS': '1'})
        self.new()
        self.command('agent-prompt hello')
        self.command('wait 300')
        self.assertIn('options=Log in with Fake|Use an API key', self.command('print-agent-input'))
        self.command('agent-card 1')
        self.command('wait-agent ready 10000')
        methods = [m.get('method') for m in self.sent() if m.get('method')]
        self.assertEqual(methods[-3:], ['authenticate', 'session/new', 'session/prompt'])
        auth = [m for m in self.sent() if m.get('method') == 'authenticate'][0]
        self.assertEqual(auth['params'], {'methodId': 'browser'})

    def test_without_methods_the_start_fails_as_before(self):
        self.start(env={'FAKE_ACP_AUTH': '1'})
        self.new()
        self.command('agent-prompt hello')
        self.command('wait-agent failed 10000')


class AgentSessionsTest(AcpCase):
    """New's "Resume an agent's session…": session/list of the running agent, a menu of the sessions flint does
    not show yet, one opened with load (acp_list.s)."""
    def test_listed_and_opened(self):
        self.start(env={'FAKE_ACP_LIST': '1', 'FAKE_ACP_LOAD': '1'})
        self.new()
        self.prompt('hello')
        self.command('acp-list menu')
        self.command('wait 200')
        self.assertEqual(self.command('print-menu').split(), ['Fix', 'flaky', 'test'])   # not "This one": it is here
        out = self.command('print-acp-list').splitlines()
        self.assertIn('s 0 fake outside-1 new Fix flaky test', out)
        self.assertIn('s 1 fake sess-1 in This one', out)
        self.command('key Escape')
        self.command('acp-list open 0')
        self.command('wait-agent ready 10000')
        self.assertIn('old reply', self.rows())
        self.assertIn('s 0 fake outside-1 in Fix flaky test', self.command('print-acp-list'))

class AutoTest(AcpCase):
    """Auto (acp_auto.s): flint answers permission requests itself, except what its rules hold back."""
    def test_allowed_and_held(self):
        self.start()
        self.new()
        self.prompt('hello')
        self.command('agent-auto on')
        self.assertEqual(self.command('print-agent-auto'), 'auto on\n')
        self.command(f'agent-prompt edit {self.file} one\\nAUTO\\nthree\\n')
        self.command('wait-agent ready 10000')                     # no card: allowed
        self.assertEqual(self.file.read_text(), 'one\nAUTO\nthree\n')
        answers = [m for m in self.sent() if 'result' in m and 'outcome' in (m['result'] or {})]
        self.assertEqual(answers[-1]['result']['outcome'], {'outcome': 'selected', 'optionId': 'allow-once'})
        outside = self.work / 'outside.txt'
        outside.write_text('x\n', encoding='utf-8')
        self.command(f'agent-prompt edit {outside} y\\n')
        self.command('wait-agent waiting 10000')                   # a file outside the project: asked
        self.command('agent-card 3')
        self.command('wait-agent ready 10000')
        self.command('agent-prompt exec git push origin main')
        self.command('wait-agent waiting 10000')                   # a rule's command: asked
        self.assertIn('Auto stopped here: a rule says ask (git push).', self.rows())
        self.command('agent-card 2')
        self.command('wait-agent ready 10000')
        self.command('agent-prompt exec make test')
        self.command('wait-agent ready 10000')
        self.assertIn('Ran.', self.rows())
        self.command('agent-auto off')
        self.command('agent-prompt exec make test')
        self.command('wait-agent waiting 10000')


class DiffCommentTest(AcpCase):
    """Comments for the agent on its own changes: the Agent changes tab's caret line (Alt+C) and the Agents view's
    diff line (a click), each a chip sent with the next message (agentcomment.s, agview.s)."""
    def sent_text(self):
        return [m for m in self.sent() if m.get('method') == 'session/prompt'][-1]['params']['prompt'][0]['text']

    def test_agent_changes_tab_line(self):
        self.start()
        self.new()
        self.prompt(f'write {self.file} one\\nTWO\\nthree\\nfour\\n')
        self.command('agent-changes')
        for _ in range(3):                                   # the header, one, two (removed): on TWO
            self.command('key Down')
        self.command('cmd agents_comment')
        self.assertIn('prompt=Comment for the agent on a.txt, line 2', self.command('print-palette'))
        self.command('type no caps')
        self.command('key Return')
        self.command('agent-prompt go')
        self.command('wait-agent ready 10000')
        text = self.sent_text()
        self.assertIn('a.txt, line 2:\nno caps', text)
        self.assertIn('```\nTWO\n```', text)

    def test_agents_view_diff_line_and_send(self):
        self.start()
        self.new()
        self.prompt(f'write {self.file} one\\nTWO\\nthree\\nfour\\n')
        self.command('agview on')
        self.command('wait 200')
        self.command('move 1000 208')                        # +TWO in the changes pane (1280x800)
        self.command('click 1000 208')
        self.assertIn('line 2', self.command('print-palette'))
        self.command('type keep it lowercase')
        self.command('key Return')
        self.command('wait 100')
        self.command('click 1090 706')                       # Send 1 comment to the agent
        self.command('wait-agent ready 10000')
        prompt = [m for m in self.sent() if m.get('method') == 'session/prompt'][-1]['params']['prompt']
        self.assertEqual(len(prompt), 1)                     # the comment alone: no empty text after it
        self.assertIn('keep it lowercase', prompt[0]['text'])


class EmptyListTest(AcpCase):
    def test_new_thread_opens_the_picker(self):
        self.start(env=self.agents_here('codex'))            # one agent: still the picker (which one, or add one)
        self.command('wait 200')
        self.command('click 1089 462')                       # + New thread, under "No threads yet"
        menu = self.command('print-menu')
        self.assertIn('fake', menu)
        self.assertIn('Codex', menu)

class AgentsViewTest(AcpCase):
    """The Agents view (agview.s): the list on the left, the hosting conversation tab in the centre, the
    agent's changes on the right; Reject all; a file opened from it is a tab in the view."""
    def state(self):
        return dict(kv.split('=') for kv in self.command('print-agview').split()[2:])

    def test_hosts_a_draft_lists_changes_and_rejects(self):
        self.start()
        self.assertIn('agview off', self.command('print-agview'))
        self.command('agview on')
        self.command('wait 100')
        st = self.state()
        self.assertEqual((st['agenttab'], st['hosting'], st['side']), ('1', '1', '1'))
        b = self.project / 'b.txt'
        self.prompt(f'write {b} new\\n')
        self.command('wait 100')
        self.assertEqual(self.state()['changes'], '1')
        self.assertEqual(self.state()['hosting'], '1')      # the list stays beside the thread
        self.command('click 1000 745')                      # Reject all (1280x800: the footer's left button)
        self.command('wait 100')
        self.assertEqual(self.state()['changes'], '0')
        self.assertFalse(b.exists())
        self.command('agview off')
        self.command('wait 100')
        self.assertIn('agview off', self.command('print-agview'))

    def test_its_own_tab_goes_when_it_ends(self):
        self.start()
        self.command(f'open {self.file}')
        self.command('agview on')
        self.command('wait 100')
        self.assertEqual(self.command('print-tabs').strip(), 'tabs=a.txt | *New thread')
        self.command('agview off')
        self.command('wait 100')
        self.assertEqual(self.command('print-tabs').strip(), 'tabs=*a.txt')

    def test_narrow_list_tabs_are_a_dropdown(self):
        self.start()
        self.command('agview on')
        self.command('wait 200')
        self.command('click 52 111')                         # the 300 px list: "Threads" and a chevron
        self.assertEqual(self.command('print-menu').split('\n')[:4], ['Threads', 'Search', 'MCP servers', 'Skills'])

    def test_a_file_opened_is_a_tab_in_the_view(self):
        self.BASE = self.BASE.replace('[ui]\n', '[ui]\nagents_view = true\n')
        self.start()
        self.command('wait 100')
        self.assertIn('agview on', self.command('print-agview'))
        self.command(f'open {self.file}')
        self.command('wait 100')
        self.assertIn('agview on', self.command('print-agview'))    # the view stays: the file is its tab
        tabs = self.command('print-tabs')
        self.assertIn('*a.txt', tabs)
        self.assertIn('New thread', tabs)                           # the thread's tab beside it
        if os.environ.get('SHOTS'):
            self.command(f"shot {os.environ['SHOTS']}/filetab.ppm")
        self.command('cmd close_tab')
        self.command('wait 100')
        self.assertIn('agview on', self.command('print-agview'))    # closed: the thread again
        self.assertEqual(self.state()['agenttab'], '1')

    def test_show_log_is_a_tab_in_the_view(self):
        self.BASE = self.BASE.replace('[ui]\n', '[ui]\nagents_view = true\n')
        self.start()
        self.command('wait 100')
        self.command('cmd agents_show_logs')
        self.command('wait 100')
        self.assertIn('agview on', self.command('print-agview'))    # the view stays: the log is its tab
        tabs = self.command('print-tabs').strip()
        self.assertIn('New thread', tabs)
        self.assertRegex(tabs, r'\*[^|]*[Ll]og')                    # in front, the thread's tab beside it
        self.command('cmd close_tab')
        self.command('wait 100')
        self.assertIn('agview on', self.command('print-agview'))    # closed: the thread again
        self.assertEqual(self.state()['agenttab'], '1')
        self.assertIn('*New thread', self.command('print-tabs'))

class ChangesTest(AcpCase):
    def test_every_changed_file_in_one_diff(self):
        self.start()
        self.new()
        _, ok = self.reply('agent-changes')
        self.assertFalse(ok)                    # nothing changed yet
        self.command(f'agent-prompt edit {self.file} one\\nDOS\\nthree\\n')
        self.command('wait-agent waiting 10000')
        self.command('agent-card 1')
        self.command('wait-agent ready 10000')
        self.prompt(f'write {self.project / "b.txt"} new\\n')
        changes = self.command('print-acp-changes')
        self.assertIn(f'{self.file} changed 14 +1 -1', changes)    # one line changed, its diff sent twice
        self.assertIn('-two', changes)
        self.assertIn('+DOS', changes)
        self.assertIn('b.txt', changes)
        self.assertIn('+new', changes)
        self.command('agent-changes')
        self.assertIn('Agent changes', self.command('print-tabs'))

    def bar_rows(self):
        """The files-changed bar above the box, as drawn last: its header's place and its file rows'."""
        self.command('wait 100')
        lines = self.command('print-agent-bands').splitlines()
        head = [l for l in lines if l.startswith('chg ')]
        rows = [tuple(map(int, l.split()[2].split(','))) for l in lines if l.startswith('chgrow ')]
        return head, rows

    def test_bar_lists_the_files_and_folds(self):
        self.start()
        self.new()
        self.prompt(f'write {self.project / "sub/b.txt"} new\\nmore\\n')
        self.assertIn('b.txt new 0 +2 -0', self.command('print-acp-changes'))   # counted at the turn's end
        head, rows = self.bar_rows()
        self.assertEqual((head[0].split()[1], rows), ('open=0', []))   # one line at first
        x, y = map(int, head[0].split('at=')[1].split()[0].split(','))
        self.command(f'click {x + 20} {y + 8}')            # the header: the list opens
        head, rows = self.bar_rows()
        self.assertEqual(head[0].split()[1], 'open=1')
        self.assertEqual(len(rows), 1)
        x, y = map(int, head[0].split('at=')[1].split()[0].split(','))
        self.command(f'click {x + 20} {y + 8}')            # and shuts
        head, rows = self.bar_rows()
        self.assertEqual((head[0].split()[1], rows), ('open=0', []))
        x, y = map(int, head[0].split('at=')[1].split()[0].split(','))
        self.command(f'click {x + 20} {y + 8}')
        _, rows = self.bar_rows()
        self.command(f'click {rows[0][0] + 30} {rows[0][1] + 6}')   # without git: the Agent changes tab
        self.command('wait 100')
        self.assertIn('Agent changes', self.command('print-tabs'))


    def test_bar_hides_while_a_turn_runs_and_review_opens_agent_changes(self):
        self.start()
        self.new()
        self.prompt(f'write {self.project / "b.txt"} new\\n')
        head, _ = self.bar_rows()
        self.assertIn('shown=1', head[0])
        self.command('agent-prompt slow')                  # a new prompt: the bar goes
        self.command('wait-agent working 10000')
        head, _ = self.bar_rows()
        self.assertEqual(head, [])
        self.command('agent-stop')                          # the turn ends: it is back
        self.command('wait-agent ready 10000')
        head, _ = self.bar_rows()
        self.assertIn('shown=1', head[0])
        y = int(head[0].split('at=')[1].split()[0].split(',')[1])
        rx = int(head[0].split('review=')[1].split()[0])
        self.command(f'click {rx + 10} {y + 12}')          # Review: the Agent changes tab
        self.command('wait 100')
        self.assertIn('Agent changes', self.command('print-tabs'))
        self.assertNotIn('*Changes', self.command('print-tabs'))


    def test_agent_changes_tab_layouts_keep_and_reject(self):
        self.BASE = self.BASE.replace('[git]\nenabled = false\n', '[git]\nenabled = false\ndiff_layout = split\n')
        self.start()
        self.new()
        b, c = self.project / 'b.txt', self.project / 'c.txt'
        b.write_text('bee\n', encoding='utf-8')
        self.prompt(f'write {self.file} one\\nTWO\\nthree\\n')
        self.prompt(f'write {b} BEE\\n')
        self.prompt(f'write {c} new\\n')
        self.command('agent-changes')
        self.assertIn('open=1 line=0', self.command('print-agent-changes-tab'))
        self.command('wait 100')
        split = self.command('print-diff-split')                         # side by side, as git's diffs
        self.assertNotEqual(split, 'unified\n')
        self.assertIn('TWO', split)
        self.command('agent-changes-act 2')                               # next file: b.txt at the top
        self.assertNotIn('line=0', self.command('print-agent-changes-tab'))
        self.command('agent-changes-act 5')                               # reject b.txt
        self.assertEqual(b.read_text(encoding='utf-8'), 'bee\n')
        changes = self.command('print-acp-changes')
        self.assertNotIn('b.txt', changes)
        self.assertIn('a.txt', changes)
        self.command('agent-changes-act 1')                               # back to a.txt
        self.command('agent-changes-act 4')                               # keep it
        self.assertEqual(self.file.read_text(encoding='utf-8'), 'one\nTWO\nthree\n')
        self.assertNotIn('a.txt', self.command('print-acp-changes'))
        self.command('agent-changes-act 7')                               # reject all: c.txt (new) goes
        self.assertFalse(c.exists())
        self.assertIn('open=1', self.command('print-agent-changes-tab'))  # nothing left, but Undo reject can be done

    def test_undo_reject_and_one_file_view(self):
        self.start()
        self.new()
        b, c = self.project / 'b.txt', self.project / 'c.txt'
        b.write_text('bee\n', encoding='utf-8')
        self.prompt(f'write {self.file} one\\nTWO\\nthree\\n')
        self.prompt(f'write {b} BEE\\n')
        self.prompt(f'write {c} new\\n')
        self.command('agent-changes')
        self.command('agent-changes-act 7')                               # reject all
        self.assertEqual(b.read_text(encoding='utf-8'), 'bee\n')
        self.assertFalse(c.exists())
        tab = self.command('print-agent-changes-tab')
        self.assertIn('open=1', tab)                                      # stays: Undo reject can be done
        self.assertIn('undo=3', tab)
        b.write_text('mine\n', encoding='utf-8')                         # changed since: left alone
        self.command('agent-changes-act 8')                               # undo reject
        self.assertEqual(self.file.read_text(encoding='utf-8'), 'one\nTWO\nthree\n')
        self.assertEqual(c.read_text(encoding='utf-8'), 'new\n')
        self.assertEqual(b.read_text(encoding='utf-8'), 'mine\n')
        changes = self.command('print-acp-changes')
        self.assertIn('a.txt changed', changes)
        self.assertIn('c.txt new', changes)
        self.assertNotIn('b.txt', changes)
        self.assertIn('undo=0', self.command('print-agent-changes-tab'))
        self.command('agent-changes-act 10')                              # one file: a.txt alone
        self.assertIn('one=1 file=0', self.command('print-agent-changes-tab'))
        doc = self.command('print-doc')
        self.assertIn('a.txt', doc)
        self.assertNotIn('c.txt', doc)
        self.command('agent-changes-act 2')                               # the next file: c.txt
        self.assertIn('file=1', self.command('print-agent-changes-tab'))
        self.assertIn('c.txt', self.command('print-doc'))
        self.command('agent-changes-act 5')                               # reject it (that file only)
        self.assertFalse(c.exists())
        self.assertIn('file=0', self.command('print-agent-changes-tab'))   # what is left: a.txt
        self.command('agent-changes-act 4')                               # accept it
        self.assertEqual(self.command('print-acp-changes').strip(), '')
        self.command('agent-changes-act 9')                               # back to all files

class GitChangesTest(AcpCase):
    BASE = AcpCase.BASE.replace('[git]\nenabled = false\n', '')

    def test_a_file_row_opens_git_changes_at_it(self):
        env = dict(self.env, GIT_AUTHOR_NAME='t', GIT_AUTHOR_EMAIL='t@t', GIT_COMMITTER_NAME='t',
                   GIT_COMMITTER_EMAIL='t@t')
        for args in (['init', '-q'], ['add', '.'], ['commit', '-qm', 'one']):
            subprocess.run(['git', '-C', str(self.project)] + args, env=env, check=True)
        (self.project / 'c.txt').write_text('c\n', encoding='utf-8')
        subprocess.run(['git', '-C', str(self.project), 'add', 'c.txt'], env=env, check=True)
        subprocess.run(['git', '-C', str(self.project), 'commit', '-qm', 'two'], env=env, check=True)
        self.start()
        self.new()
        self.command(f'agent-prompt edit {self.file} one\\nDOS\\nthree\\n')
        self.command('wait-agent waiting 10000')
        self.command('agent-card 1')
        self.command('wait-agent ready 10000')
        self.prompt(f'write {self.project / "c.txt"} c\\nd\\n')
        head, _ = ChangesTest.bar_rows(self)
        x, y = map(int, head[0].split('at=')[1].split()[0].split(','))
        self.command(f'click {x + 20} {y + 8}')            # the list opens
        _, rows = ChangesTest.bar_rows(self)
        self.assertEqual(len(rows), 2)
        self.command(f'click {rows[1][0] + 30} {rows[1][1] + 6}')
        self.command('wait 500')
        self.assertIn('*Changes', self.command('print-tabs'))
        changes = self.command('print-changes')
        self.assertIn('mode=all', changes)
        self.assertIn('sel=c.txt', changes)


class CommentTest(AcpCase):
    def test_comment_goes_with_the_next_prompt(self):
        self.start()
        self.new()
        self.command(f'open {self.file}')
        self.command('key Down')
        self.command('cmd agents_comment')
        self.assertIn('line 2', self.command('print-palette'))
        self.command('type why two?')
        self.command('key Return')
        self.assertIn('comment', self.command('print-agent-attachments'))
        self.prompt('hello')
        prompt = [m for m in self.sent() if m.get('method') == 'session/prompt'][-1]['params']['prompt']
        texts = [b['text'] for b in prompt if b['type'] == 'text']
        self.assertTrue(any('a.txt' in t and 'line 2' in t and 'why two?' in t and 'two' in t for t in texts), texts)
        self.assertEqual(texts[-1], 'hello')


class OptionsTest(AcpCase):
    def test_model_effort_and_mode_as_config_options(self):
        self.start(env={'FAKE_ACP_OPTIONS': '1'})
        self.new()
        self.prompt('config')
        self.assertIn('text mode=ask model=small thought_level=medium', self.rows())
        live = self.command('print-agent-live')
        self.assertIn('model=small effort=medium', live)
        self.command('agent-menu')
        menu = self.command('print-agent-menu')
        for row in ('Project context', 'row 4 Model\t', 'row 5 Mode\t', 'row 6 Effort\t', 'MCP servers',
                    'levels low:Low,medium:Medium,high:High', 'Small \u203a', '\u21e7Tab', 'Toggle threads',
                    'Reload agent', 'Agent settings'):
            self.assertIn(row, menu)
        self.command('key Escape')
        self.command('agent-model large')
        self.command('agent-effort high')
        self.command('agent-mode auto')
        self.prompt('config')
        self.assertIn('text mode=auto model=large thought_level=high', self.rows())
        self.assertIn('mode=auto', self.command('print-agent-live'))
        self.assertIn('model=large effort=high', self.command('print-agent-live'))
        sets = [m['params'] for m in self.sent() if m.get('method') == 'session/set_config_option']
        self.assertEqual([(p['configId'], p['value']) for p in sets],
                         [('model', 'large'), ('thought_level', 'high'), ('mode', 'auto')])
        self.new()                              # the project's choice: a new conversation is asked for it
        self.prompt('config')
        self.assertIn('model=large thought_level=high', self.rows())

    def test_models_without_config_options(self):
        self.start(env={'FAKE_ACP_MODELS': '1'})
        self.new()
        self.prompt('config')
        self.assertIn('model=small', self.command('print-agent-live'))
        self.command('agent-model large')
        self.prompt('config')
        self.assertIn('model=large', self.rows())
        self.assertEqual([m['params']['modelId'] for m in self.sent() if m.get('method') == 'session/set_model'],
                         ['large'])
        _, ok = self.reply('agent-model huge')  # not one the agent offers
        self.assertFalse(ok)

    def test_project_context_off(self):
        self.start()
        self.new()
        self.command('agent-menu')
        self.assertIn('Project context\tOff: a conversation that is not about the open folder\t-\ton,switch',
                      self.command('print-agent-menu'))
        self.command('agent-menu-pick 3')
        self.command(f'open {self.file}')
        self.prompt(f'read {self.file}')
        self.assertIn('It says: (error)', self.rows())      # no file of the project is read for it
        new = [m for m in self.sent() if m.get('method') == 'session/new'][0]['params']
        self.assertNotEqual(new['cwd'], str(self.project))
        self.assertEqual(os.listdir(new['cwd']), [])
        prompt = [m for m in self.sent() if m.get('method') == 'session/prompt'][0]['params']['prompt']
        self.assertEqual([b['type'] for b in prompt], ['text'])     # nothing of the editor goes with it
        self.command('agent-menu')
        self.assertIn('Project context\tOff: a conversation that is not about the open folder\t-\tswitch',
                      self.command('print-agent-menu'))


class McpTest(AcpCase):
    def servers(self, method='session/new', which=-1):
        servers = [m for m in self.sent() if m.get('method') == method][which]['params']['mcpServers']
        return [s for s in servers if s.get('name') != 'flint']    # the editor's own (EditorMcpTest)

    def test_servers_global_and_per_conversation(self):
        self.start(agents=f'acp.fake = {PYTHON} {FAKE}\nmcp.files = npx -y fs-server /tmp\n'
                          'mcp.quiet = quiet-server\nmcp.quiet.disabled = true\n',
                   env={'FAKE_ACP_HTTP': '1'})
        self.assertEqual(self.command('print-acp-mcp').splitlines(),
                         ['files on default=on here== npx -y fs-server /tmp',
                          'quiet off default=off here== quiet-server'])
        self.command('acp-mcp add web = https://example.com/mcp')
        self.assertIn('mcp.web = https://example.com/mcp', self.config.read_text(encoding='utf-8'))
        self.new()
        self.command('acp-mcp thread quiet on')         # before anything is typed: this conversation only
        self.command('acp-mcp thread files off')
        self.prompt('hello')
        self.assertEqual(self.servers(), [
            {'name': 'quiet', 'command': 'quiet-server', 'args': [], 'env': []},
            {'type': 'http', 'name': 'web', 'url': 'https://example.com/mcp', 'headers': []}])
        self.assertIn('files off default=on here=-', self.command('print-acp-mcp'))
        self.new()                                      # another conversation: the defaults
        self.prompt('hello')
        self.assertEqual([s['name'] for s in self.servers()], ['files', 'web'])
        self.assertEqual(self.servers()[0], {'name': 'files', 'command': 'npx',
                                             'args': ['-y', 'fs-server', '/tmp'], 'env': []})
        self.command('acp-mcp global files off')        # for every conversation; the agent starts again
        self.assertIn('mcp.files.disabled = true', self.config.read_text(encoding='utf-8'))
        self.assertIn('MCP servers changed', self.rows())
        time.sleep(0.5)
        self.prompt('hello')
        self.assertEqual([s['name'] for s in self.servers()], ['web'])
        self.command('acp-mcp delete web')
        self.assertNotIn('mcp.web', self.config.read_text(encoding='utf-8'))
        self.assertEqual(len(self.command('print-acp-mcp').splitlines()), 2)

    def test_http_server_only_for_an_agent_that_takes_it(self):
        self.start(agents=f'acp.fake = {PYTHON} {FAKE}\nmcp.web = https://example.com/mcp\n')
        self.new()
        self.prompt('hello')
        self.assertEqual(self.servers(), [])

    def test_add_dialog_stdio_and_url_with_env(self):
        self.start(env={'FAKE_ACP_HTTP': '1'})
        self.command('acp-mcp dialog')                  # stdio: a command, its arguments, its variables
        dialog = self.command('print-agent-dialog')
        self.assertIn('tabs[2] stdio|URL shown=0', dialog)
        self.assertNotIn('Turn on for', dialog)
        self.command('type files')
        self.command('key Tab')
        self.command('key Tab')
        self.command('type https://x.example/mcp')      # a URL under stdio is refused
        self.command('agent-dialog-press 2')
        self.assertIn('That is a URL: pick URL above.', self.command('print-agent-dialog'))
        self.command('acp-mcp dialog')
        self.command('type files')
        self.command('key Tab')
        self.command('key Tab')
        self.command('type npx -y fs-server /tmp')
        self.command('key Tab')
        self.command('type TOKEN=abc')
        self.command('key Return')
        self.command('type MODE = two words')
        self.command('agent-dialog-press 2')
        config = self.config.read_text(encoding='utf-8')
        self.assertIn('mcp.files = npx -y fs-server /tmp\n', config)
        self.assertIn('mcp.files.env.TOKEN = abc\nmcp.files.env.MODE = two words\n', config)
        self.assertIn('files on default=on here== npx -y fs-server /tmp env=TOKEN,MODE',
                      self.command('print-acp-mcp'))
        self.command('acp-mcp dialog')                  # URL: its variables go as headers
        self.command('type linear')
        self.command('agent-dialog-pick 2')
        self.command('key Right')
        self.assertIn('shown=1', self.command('print-agent-dialog'))
        self.command('key Tab')
        self.command('type https://mcp.linear.app/sse')
        self.command('key Tab')
        self.command('type Authorization=Bearer t')
        self.command('agent-dialog-press 2')
        self.assertIn('mcp.linear.env.Authorization = Bearer t\n', self.config.read_text(encoding='utf-8'))
        self.new()
        self.prompt('hello')
        servers = {s['name']: s for s in self.servers()}
        self.assertEqual(servers['files']['command'], 'npx')
        self.assertEqual(servers['files']['args'], ['-y', 'fs-server', '/tmp'])
        self.assertEqual(servers['files']['env'], [{'name': 'TOKEN', 'value': 'abc'},
                                                   {'name': 'MODE', 'value': 'two words'}])
        self.assertEqual(servers['linear']['url'], 'https://mcp.linear.app/sse')
        self.assertEqual(servers['linear']['headers'], [{'name': 'Authorization', 'value': 'Bearer t'}])
        self.stop()                                     # read from the config
        self.start(agents=f'acp.fake = {PYTHON} {FAKE}\nmcp.files = fs\nmcp.files.env.A = 1\nmcp.files.env.B = x y\n')
        self.assertEqual(self.command('print-acp-mcp'), 'files on default=on here== fs env=A,B\n')
        self.assertIn('mcp.files.env.B = x y', self.config.read_text(encoding='utf-8'))

    def test_menu_lists_the_servers(self):
        self.start(agents=f'acp.fake = {PYTHON} {FAKE}\nmcp.files = fs-server\n')
        self.new()
        shot = self.work / 'shot.ppm'                   # (a frame: the menu opens after one)
        self.command('acp-mcp menu')
        self.command(f'shot {shot}')
        self.assertEqual(self.command('print-menu').splitlines(), [
            'MCP servers', 'files',                     # (in a thread: its own switches, no scope segment)
            'The agent restarts with a change at your next message.', 'Add server'])
        self.command('menu-pick files')                 # its switch, for this thread; the menu stays
        self.assertIn('files off default=on here=-', self.command('print-acp-mcp'))
        self.command(f'shot {shot}')
        self.assertIn('files', self.command('print-menu'))
        self.command('acp-mcp scope all')               # every thread (the list's MCP servers tab sets these)
        self.command(f'shot {shot}')
        self.command('menu-pick files')                 # off for every thread now
        self.assertIn('mcp.files.disabled = true', self.config.read_text(encoding='utf-8'))
        self.command('key Escape')
        self.prompt('hello')
        self.assertEqual(self.servers(), [])


class PickerTest(AcpCase):
    def menu(self):
        shot = self.work / 'shot.ppm'                   # (a frame: the menu opens after one)
        self.command(f'shot {shot}')
        return self.command('print-menu').splitlines()

    def test_no_agent_offers_the_well_known_ones_found_here(self):
        """only the well-known agents whose program is on the PATH are listed: goose by its command's first
        word, Gemini CLI (an npx adapter) by the CLI it drives; the rest are under More agents"""
        bin = self.work / 'agentbin'
        bin.mkdir()
        for name in ('goose', 'gemini'):
            (bin / name).write_text('#!/bin/sh\n')
            (bin / name).chmod(0o755)
        self.start(agents='', env={'PATH': f'{bin}{os.pathsep}/usr/bin:/bin'})
        self.assertEqual(self.command('print-acp-pick').splitlines()[0], 'agents=0 pick=-')
        self.command('acp-pick menu')
        menu = self.menu()
        self.assertEqual(menu, ['START A THREAD WITH', 'Terminal', '-',     # (a terminal thread needs no agent)
                                'ADD AN AGENT', 'Gemini CLI', 'Goose', 'Local model\u2026', 'More agents\u2026',
                                'Custom command\u2026', '-', 'Agent settings'])
        self.command('key Escape')

    def test_no_agent_here_offers_more_agents_alone(self):
        self.start(agents='', env={'PATH': '/usr/bin:/bin'})
        self.command('acp-pick menu')
        self.assertEqual(self.menu(), ['START A THREAD WITH', 'Terminal', '-', 'Local model\u2026',
                                       'More agents\u2026', 'Custom command\u2026', '-', 'Agent settings'])
        self.command('key Escape')
        self.command('key Escape')
        self.command('acp-pick preset opencode')        # into the config, picked, a thread of it opens
        self.assertIn('acp.opencode = opencode acp', self.config.read_text(encoding='utf-8'))
        pick = self.command('print-acp-pick')
        self.assertIn('agents=1 pick=opencode', pick)
        self.assertIn('preset opencode on', pick)
        time.sleep(1.5)                                  # it started at once; no opencode here, none in the
                                                         #   registry (asked first): the card says why
        card = self.command('print-agent-input')
        self.assertIn('card=opencode could not start', card)
        self.assertIn('options=Retry|Open settings file', card)
        _, ok = self.reply('acp-pick preset nonesuch')
        self.assertFalse(ok)

    def test_cursor_and_devin_presets(self):
        self.start(agents='')
        self.command('acp-pick preset devin')           # Devin and Cursor run their own ACP servers
        self.assertIn('acp.devin = devin acp', self.config.read_text(encoding='utf-8'))
        self.assertIn('pick=devin', self.command('print-acp-pick'))
        self.command('acp-pick preset cursor')
        self.assertIn('acp.cursor = cursor-agent acp', self.config.read_text(encoding='utf-8'))
        pick = self.command('print-acp-pick')
        self.assertIn('agents=2 pick=cursor', pick)
        self.assertIn('preset cursor on', pick)
        self.assertIn('preset devin on', pick)

    def test_registry_presets_and_their_commands(self):
        # the ACP registry's launch commands (agentclientprotocol/registry), npx ones without a pinned version
        self.start(agents='')
        want = {'codex': 'npx -y @agentclientprotocol/codex-acp', 'gemini': 'npx -y @google/gemini-cli --acp',
                'copilot': 'npx -y @github/copilot --acp', 'cline': 'npx -y cline --acp',
                'qwen': 'npx -y @qwen-code/qwen-code --acp', 'grok': 'npx -y @xai-official/grok agent stdio',
                'kimi': 'npx -y @moonshot-ai/kimi-code acp', 'goose': 'goose acp', 'kiro': 'kiro-cli acp',
                'junie': 'junie --acp=true', 'mistral': 'vibe-acp',
                'antigravity': 'antigravity acp --process-per-session'}
        for name, cmd in want.items():
            self.command(f'acp-pick preset {name}')
            self.assertIn(f'acp.{name} = {cmd}', self.config.read_text(encoding='utf-8'))
        self.assertIn(f'agents={len(want)} ', self.command('print-acp-pick'))

    def test_every_preset_has_its_own_mark(self):
        # no well-known agent falls back to the spark (icon 9); only Codex wears the OpenAI knot
        self.start(agents='')
        marks = dict(l.split()[1:] for l in self.command('print-acp-pick').splitlines() if l.startswith('mark '))
        self.assertEqual(len(marks), 16, marks)
        self.assertNotIn('9', marks.values(), marks)
        self.assertEqual(len(set(marks.values())), 16, marks)

    def test_several_agents_pick_which_one(self):
        self.start(agents=f'acp.fake = {PYTHON} {FAKE}\nacp.other = {PYTHON} {FAKE}\n', env=self.agents_here('claude'))
        self.command('acp-pick new')                    # "+" with two agents: the picker, nothing started
        menu = self.menu()
        self.assertEqual(menu[:3], ['START A THREAD WITH', 'fake', 'other'])
        self.assertIn('Claude Agent', menu)
        self.command('key Escape')
        self.command('acp-pick agent other')            # its row, as a click takes it
        self.assertIn('pick=other', self.command('print-acp-pick'))
        self.prompt('hello')
        self.assertIn('other', self.command('print-acp'))

    def test_custom_command(self):
        self.start(agents='')
        self.command(f'acp-pick custom mine = {PYTHON} {FAKE}')
        self.assertIn(f'acp.mine = {PYTHON} {FAKE}', self.config.read_text(encoding='utf-8'))
        self.command('wait-agent ready 10000')          # picked, and a thread of it started
        self.assertIn('pick=mine', self.command('print-acp-pick'))
        _, ok = self.reply('acp-pick custom nocommand')
        self.assertFalse(ok)

    def test_add_agent_dialog(self):
        self.start(agents='')
        self.command('acp-pick menu')
        shot = self.work / 'shot.ppm'
        self.command(f'shot {shot}')
        self.command('menu-pick Custom command\u2026')
        self.command('agent-dialog-press 2')            # nothing typed: it says what is missing
        self.assertIn('Give both a name and a command.', self.command('print-agent-dialog'))
        self.command('type mine')
        self.command('key Tab')
        self.command(f'type {PYTHON} {FAKE}')
        self.command('agent-dialog-press 2')            # Add and start
        self.assertIn(f'acp.mine = {PYTHON} {FAKE}', self.config.read_text(encoding='utf-8'))
        self.command('wait-agent ready 10000')
        self.assertIn('pick=mine', self.command('print-acp-pick'))

    def test_one_agent_starts_at_once(self):
        self.start()
        self.command('acp-pick new')                    # the thread and its program, before anything is typed
        self.command('wait-agent ready 10000')
        self.assertEqual([m['method'] for m in self.sent()][:2], ['initialize', 'session/new'])
        self.assertIn('new=-', self.command('print-agent-input'))



class AgentsViewLayoutTest(AcpCase):
    """The Agents view's thread has the whole width while the list is hidden; its right pane has a Files tab;
    the Skills page wraps what a skill is for."""
    def state(self):
        return dict(kv.split('=') for kv in self.command('print-agview').split()[2:])

    def shot(self, name):
        d = os.environ.get('SHOTS')
        if d:
            self.command(f'shot {d}/{name}.ppm')

    def test_the_thread_widens_without_the_list_and_the_pane_shows_files(self):
        (self.project / 'src').mkdir()
        (self.project / 'src/main.py').write_text('print(1)\n', encoding='utf-8')
        d = self.work / '.claude/skills/pre-push-report'
        d.mkdir(parents=True)
        (d / 'SKILL.md').write_text('---\nname: pre-push-report\ndescription: Test-coverage check, risk assessment and a '
                                    'summary of what changed, written before a push so a reviewer knows where to look\n---\n',
                                    encoding='utf-8')
        self.start()
        self.command('agview on')
        self.command('wait 150')
        st = self.state()
        self.assertEqual((st['side'], st['files']), ('1', '0'))
        with_list = int(st['thread'])
        self.command('agview skills')
        self.command('wait 150')
        self.shot('skills')
        self.command('agview threads')
        self.command('agview files')
        self.command('wait 150')
        self.assertEqual(self.state()['files'], '1')
        self.shot('files')
        for _ in range(2):          # the list hidden (the first toggle turns the setting on where it was off)
            if self.state()['side'] == '1':
                self.command('cmd toggle_sidebar')
                self.command('wait 150')
        st = self.state()
        self.assertEqual(st['side'], '0')
        self.shot('nolist')
        # 1280 wide, the pane 380: without the list the thread is a column in the middle of the 900 left, the
        # 800 px one or three quarters of the room where that is wider
        self.assertGreater(int(st['thread']), with_list)
        self.assertEqual(int(st['thread']), 800)
        self.command('cmd toggle_agents')       # the pane hidden too: three quarters of the window
        self.command('wait 150')
        if self.state()['thread'] == '800':
            self.command('cmd toggle_agents')
            self.command('wait 150')
        self.shot('wide')
        self.assertEqual(int(self.state()['thread']), 960)
        self.command('agview changes')
        self.assertEqual(self.state()['files'], '0')


class SkillsTest(AcpCase):
    def skills(self):
        for base, name in ((self.work, 'alpha'), (self.project, 'beta'), (self.work, 'gamma')):
            d = base / '.claude/skills' / name
            d.mkdir(parents=True)
            (d / 'SKILL.md').write_text('---\nname: %s\n---\n' % name, encoding='utf-8')
        (self.work / '.claude/skills/notes').mkdir()   # no SKILL.md: not a skill

    def prompts(self):
        return [m['params']['prompt'] for m in self.sent() if m.get('method') == 'session/prompt']

    def test_found_global_and_per_thread(self):
        self.skills()
        self.start(agents=f'acp.fake = {PYTHON} {FAKE}\nskill.gamma.disabled = true\n')
        self.new()
        self.assertEqual(sorted(self.command('print-acp-skills').splitlines()), [
            'alpha on default=on here== personal', 'beta on default=on here== project',
            'gamma off default=off here== personal'])
        self.command('acp-skills thread alpha off')     # this thread only
        self.command('acp-skills thread gamma on')
        self.prompt('hello')
        note = self.prompts()[-1][0]
        self.assertEqual(note['text'], '(flint) These skills are turned off in this conversation; do not use them: alpha.')
        self.assertIn('alpha off default=on here=-', self.command('print-acp-skills'))
        self.new()                                      # another thread: the defaults
        self.prompt('hello')
        self.assertIn('gamma.', self.prompts()[-1][0]['text'])
        self.assertNotIn('alpha', self.prompts()[-1][0]['text'])
        self.command('acp-skills global beta off')      # every thread, kept in the config
        self.assertIn('skill.beta.disabled = true', self.config.read_text(encoding='utf-8'))
        self.command('acp-skills global gamma on')
        self.assertNotIn('skill.gamma', self.config.read_text(encoding='utf-8'))
        self.prompt('hello')
        self.assertEqual(self.prompts()[-1][0]['text'],
                         '(flint) These skills are turned off in this conversation; do not use them: beta.')
        _, ok = self.reply('acp-skills thread nonesuch off')
        self.assertFalse(ok)

    def test_all_on_sends_no_note(self):
        self.skills()
        self.start()
        self.new()
        self.prompt('hello')
        self.assertEqual([p['type'] for p in self.prompts()[-1]], ['text'])

    def test_menu(self):
        self.skills()
        self.start(agents=f'acp.fake = {PYTHON} {FAKE}\nskill.gamma.disabled = true\n')
        self.new()
        shot = self.work / 'shot.ppm'
        self.command('acp-skills menu')
        self.command(f'shot {shot}')
        menu = self.command('print-menu').splitlines()
        self.assertEqual(menu[0], 'Skills')
        for row in ('PERSONAL \u00b7 ~/.claude/skills', 'alpha', 'gamma', 'PROJECT \u00b7 .claude/skills', 'beta'):
            self.assertIn(row, menu)
        self.assertNotIn('This thread\tAll threads', menu)     # in a thread: its own switches only
        self.command('menu-pick alpha')                 # off in this thread; the menu stays
        self.assertIn('alpha off default=on here=-', self.command('print-acp-skills'))
        self.command('acp-skills scope all')
        self.command(f'shot {shot}')
        self.command('menu-pick gamma')                 # on for every thread
        self.assertNotIn('skill.gamma', self.config.read_text(encoding='utf-8'))
        self.command('key Escape')
        self.command('agent-menu')
        self.assertIn('Skills\t', self.command('print-agent-menu'))

class ErrorTest(AcpCase):
    def test_failed_turn_shows_retry(self):
        self.start()
        self.new()
        self.prompt('fail once')
        error = self.command('print-agent-error')       # the error block: its words, Retry first
        self.assertIn('The model is overloaded', error)
        self.assertIn('button ', error)
        self.assertIn('1 error', self.rows())
        self.command('agent-error-click 0')             # Retry: the same prompt again
        self.command('wait-agent ready 10000')
        self.assertEqual(self.command('print-agent-error'), 'none\n')
        prompts = [m['params']['prompt'][-1]['text'] for m in self.sent() if m.get('method') == 'session/prompt']
        self.assertEqual(prompts, ['fail once', 'fail once'])
        self.assertIn('text You said: fail once', self.rows())


    def test_retry_after_the_agent_ended_clears_its_error_row(self):
        self.start()
        self.new()
        self.prompt('hello')
        self.command('agent-prompt die')
        self.command('wait-agent failed 10000')
        self.assertIn(' ended.', self.command('print-agent-error'))
        self.assertIn(' error ', self.rows())
        self.command('agent-error-click 0')             # Retry: the agent starts again
        self.command('wait-agent ready 10000')
        self.assertEqual(self.command('print-agent-error'), 'none\n')
        self.assertNotIn(' error ', self.rows())        # the card's words are not left behind as a row
        self.stop()
        self.start()                                    # read again from its transcript: still gone
        self.command("print-agents 1")
        self.assertIn('text # Hello', self.rows())
        self.assertNotIn(' error ', self.rows())

    def test_retried_turn_error_is_gone_when_read_again(self):
        self.start()
        self.new()
        self.prompt('fail once')
        self.command('agent-error-click 0')
        self.command('wait-agent ready 10000')
        self.stop()
        self.start()
        self.command('print-agents 1')
        self.assertIn('text You said: fail once', self.rows())
        self.assertNotIn(' error ', self.rows())


class ShellChangesTest(AcpCase):
    def git(self, *args):
        subprocess.run(['git', '-c', 'user.name=t', '-c', 'user.email=t@t', *args], cwd=self.project,
                       check=True, capture_output=True, env=self.env)

    def changes(self, n):
        """print-acp-changes once it lists n files (git answers in the background)."""
        deadline = time.monotonic() + 10
        while True:
            out = self.command('print-acp-changes')
            files = [l for l in out.splitlines() if l.startswith(str(self.project))]
            if len(files) >= n or time.monotonic() > deadline:
                return out
            time.sleep(0.1)

    def test_files_its_commands_change_join_with_their_text_before(self):
        mine = self.project / 'mine.txt'
        clean = self.project / 'clean.txt'
        clean.write_text('head\n', encoding='utf-8')
        mine.write_text('m\n', encoding='utf-8')
        self.git('init', '-q')
        self.git('add', '.')
        self.git('commit', '-qm', 'base')
        self.file.write_text('one\ntwo\nthree\nUSER\n', encoding='utf-8')     # the user's, before the session
        mine.write_text('m\nmine\n', encoding='utf-8')                           # the user's, never touched by it
        self.BASE = self.BASE.replace('[git]\nenabled = false', '[git]\nenabled = true')
        self.start()
        self.new()
        self.prompt(f'shell {self.file} one\\ntwo\\nthree\\nUSER\\nAGENT\\n')
        self.prompt(f'shell {clean} head\\nmore\\n')
        self.prompt(f'shell {self.project / "new.txt"} fresh\\n')
        out = self.changes(3)
        lines = out.splitlines()
        self.assertIn(f'{self.file} changed 19 +1 -0', lines)               # its text before: the user's
        self.assertIn(f'{clean} changed 5 +1 -0', lines)                    # clean then: HEAD's
        self.assertIn(f'{self.project / "new.txt"} new 0 +1 -0', lines)
        self.assertNotIn(str(mine), out)                                    # the user's own change: not its
        self.assertIn('+AGENT', out)
        self.assertNotIn('+USER', out)

    def test_nothing_without_git(self):
        self.start()                                                        # [git] enabled = false
        self.new()
        self.prompt(f'shell {self.file} changed\\n')
        time.sleep(0.5)
        self.assertEqual(self.command('print-acp-changes').strip(), '')


class EditorMcpTest(AcpCase):
    """The editor's MCP server (edmcp.s), offered in session/new to an agent that takes http servers."""

    def server(self):
        new = [m for m in self.sent() if m.get('method') == 'session/new'][-1]['params']
        flint = [s for s in new['mcpServers'] if s.get('name') == 'flint']
        self.assertEqual(len(flint), 1, new['mcpServers'])
        return flint[0]

    def post(self, server, msg, auth=True):
        import urllib.request, urllib.error
        headers = {'Content-Type': 'application/json', 'Accept': 'application/json, text/event-stream'}
        if auth:
            headers.update({h['name']: h['value'] for h in server['headers']})
        req = urllib.request.Request(server['url'], data=json.dumps(msg).encode(), headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                body = r.read()
                return r.status, (json.loads(body) if body else None)
        except urllib.error.HTTPError as e:
            return e.code, None

    def call(self, server, name, args=None, i=[10]):
        i[0] += 1
        status, body = self.post(server, {'jsonrpc': '2.0', 'id': i[0], 'method': 'tools/call',
                                          'params': {'name': name, 'arguments': args or {}}})
        self.assertEqual(status, 200)
        return body['result']

    def test_offered_and_answers(self):
        self.start(env={'FAKE_ACP_HTTP': '1'})
        self.new()
        self.prompt('hello')
        server = self.server()
        self.assertEqual(server['type'], 'http')
        self.assertTrue(server['url'].startswith('http://127.0.0.1:'))
        self.assertEqual(self.post(server, {'jsonrpc': '2.0', 'id': 1, 'method': 'initialize',
                                            'params': {}}, auth=False)[0], 401)
        status, init = self.post(server, {'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': {
            'protocolVersion': '2025-06-18', 'capabilities': {}, 'clientInfo': {'name': 't', 'version': '1'}}})
        self.assertEqual(status, 200)
        self.assertEqual(init['result']['serverInfo']['name'], 'flint')
        self.assertEqual(self.post(server, {'jsonrpc': '2.0', 'method': 'notifications/initialized'})[0], 202)
        status, listed = self.post(server, {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'})
        names = [t['name'] for t in listed['result']['tools']]
        self.assertEqual(sorted(names), sorted([
            'getDiagnostics', 'getCurrentSelection', 'searchSymbols', 'goToDefinition', 'goToTypeDefinition',
            'findImplementations', 'findReferences', 'hover', 'documentSymbols']))   # results only, no tabs
        self.command(f'open {self.file}')
        self.command('key Down')
        sel = json.loads(self.call(server, 'getCurrentSelection')['content'][0]['text'])
        self.assertEqual(sel['filePath'], str(self.file))
        self.assertEqual(sel['selection']['start']['line'], 1)
        tabs = self.command('print-tabs')
        self.call(server, 'goToDefinition', {'filePath': str(self.project / 'b.txt'), 'line': 1, 'character': 1})
        self.assertEqual(self.command('print-tabs'), tabs)
        self.call(server, 'getDiagnostics')

    def test_not_offered_without_http(self):
        self.start()
        self.new()
        self.prompt('hello')
        new = [m for m in self.sent() if m.get('method') == 'session/new'][-1]['params']
        self.assertEqual([s for s in new['mcpServers'] if s.get('name') == 'flint'], [])


class TerminalOutputTest(AcpCase):
    def test_output_streams_into_the_run_row(self):
        self.start()
        self.new()
        self.prompt('stream')
        caps = [m for m in self.sent() if m.get('method') == 'initialize'][0]['params']['clientCapabilities']
        self.assertEqual(caps['_meta'], {'terminal_output': True, 'terminal_output_delta': True})
        rows = self.rows()
        self.assertIn('out 2/8 one', rows)                  # "one\ntwo\n": deltas joined, escapes and CRs gone
        self.assertNotIn('\x1b', rows)
        self.assertIn('tail exit 2', rows)


class ElicitationTest(AcpCase):
    def test_questions_card_answers_the_agent(self):
        self.start()
        self.new()
        self.command('agent-timing card=0 advance=0')
        self.command('agent-prompt ask')
        self.command('wait-agent waiting 10000')
        caps = [m for m in self.sent() if m.get('method') == 'initialize'][0]['params']['clientCapabilities']
        self.assertEqual(caps['elicitation'], {'form': {}})
        self.assertEqual(caps['session'], {'notices': {}})
        card = self.command('print-agent-card')
        self.assertIn('Database', card)
        self.assertIn('Postgres', card)
        self.command('agent-card 1')                        # Postgres: on to Extras
        self.command('wait 50')
        self.command('agent-card 1')                        # cache
        self.command('agent-card 3')                        # queue
        self.command('agent-card submit')                   # not every question answered yet: stays
        self.assertIn('submit enabled=0', self.command('print-agent-card'))
        self.command('key Right')                           # on to Confirm
        self.command('agent-card 1')                        # Confirm: Yes
        self.command('wait 50')
        self.command('agent-card submit')
        self.command('wait-agent ready 10000')
        answer = [m for m in self.sent() if 'result' in m and 'action' in (m['result'] or {})][-1]['result']
        self.assertEqual(answer, {'action': 'accept', 'content': {
            'question_0': 'Postgres', 'question_1': ['cache', 'queue'], 'confirm': True}})

    def test_closing_the_card_declines(self):
        self.start()
        self.new()
        self.command('agent-timing card=0')
        self.command('agent-prompt ask')
        self.command('wait-agent waiting 10000')
        self.command('agent-card close')
        self.command('wait-agent ready 10000')
        self.assertIn('Answers: {"action": "decline"}', self.rows())

    def test_notice_is_a_row(self):
        self.start()
        self.new()
        self.prompt('notice')
        self.assertIn('Context compacted: Older messages were summarized.', self.rows())

class LinkedConfigTest(AcpCase):
    def test_an_edit_to_the_file_a_linked_config_names_is_read_and_kept(self):
        # the config is a link to a file elsewhere (a settings repository): the link's own time never moves,
        # so flint must look at the file's, or its next save writes the old values over the edit
        self.start()
        self.stop()
        real = self.work / 'settings/config'
        real.parent.mkdir()
        real.write_text(self.config.read_text(encoding='utf-8'), encoding='utf-8')
        self.config.unlink()
        self.config.symlink_to(real)
        self.start()                            # writes the same text through the link
        time.sleep(1.2)                         # a later time than the one flint read
        real.write_text(real.read_text(encoding='utf-8').replace('acp.fake = ', 'acp.renamed = '),
                        encoding='utf-8')
        time.sleep(3)                           # the poll (2 s) reads it again
        self.command('acp-mcp add web = https://example.com/mcp')    # a save
        text = real.read_text(encoding='utf-8')
        self.assertTrue(self.config.is_symlink())
        self.assertIn('acp.renamed = ', text)
        self.assertNotIn('acp.fake = ', text)
        self.assertIn('mcp.web = https://example.com/mcp', text)


class FontTest(AcpCase):
    def test_font_settings(self):
        self.start()
        self.assertIn('size=14', self.command('print-agents-metrics'))
        self.stop()
        self.start(agents=f'acp.fake = {PYTHON} {FAKE}\nfont_size = 17\nfont = /no/such/font.ttf\n')
        self.assertIn('size=17', self.command('print-agents-metrics'))
        self.new()
        self.prompt('hello')                            # a font that does not load: the interface's
        self.assertIn('text # Hello', self.rows())


if __name__ == '__main__':
    unittest.main()
