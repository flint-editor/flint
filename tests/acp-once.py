#!/usr/bin/env python3
"""A request to the default agent with no thread (acp_once.s): the commit message's draft and the
editor's inline suggestions ask this way. One prompt in a session of its own, the agent's message
the answer; nothing of it is a thread; a new request or a cancel withdraws the one that runs."""
import json
import time
import unittest

acp = __import__('acp')
IDLE, DOWNLOAD, RUN, DONE, FAILED = range(5)


class Once(acp.AcpCase):
    def state(self, slot=0):
        line = self.command(f'print-acp-once {slot}').strip()
        head, _, text = line.partition(' text=')
        return dict(kv.split('=') for kv in head.split()[1:]), text

    def wait(self, slot=0, until=(DONE, FAILED), seconds=10):
        end = time.monotonic() + seconds
        while True:
            fields, text = self.state(slot)
            if int(fields['state']) in until:
                return int(fields['state']), text, fields
            self.assertLess(time.monotonic(), end, (fields, text))
            self.command('wait 50')

    def sent(self):
        return [json.loads(l) for l in self.fake_log.read_text().splitlines()] if self.fake_log.exists() else []

    def test_the_agents_message_is_the_answer_and_no_thread_is_made(self):
        self.start()
        self.command('acp-once 0 hello')
        state, text, fields = self.wait()
        self.assertEqual(state, DONE)
        self.assertIn('Hello', text)
        methods = [m.get('method') for m in self.sent()]
        self.assertEqual(methods[:3], ['initialize', 'session/new', 'session/prompt'])
        init = self.sent()[0]['params']
        self.assertEqual(init['clientCapabilities'], {})       # the agent only writes
        self.assertEqual(self.command('print-agents').count('kind=acp'), 0)
        self.command('wait 300')
        self.assertEqual(self.state()[0]['up'], '0')            # the program went with the answer

    def test_the_default_agent_is_the_one_the_setting_names(self):
        self.start(agents=f'acp.other = /nonexistent/agent\nacp.fake = {acp.PYTHON} {acp.FAKE}\n'
                          '[ai]\ndefault_agent = fake\n')
        self.command('acp-once 0 hello')
        self.assertEqual(self.wait()[0], DONE)

    def test_a_missing_program_and_no_agent_say_so(self):
        self.start(agents='acp.claude = no-such-agent-program\n')
        self.command('acp-once 0 hello')
        state, text, _ = self.wait()
        self.assertEqual((state, text), (FAILED, 'no-such-agent-program is not installed.'))
        self.stop()
        self.start(agents='')
        self.command('acp-once 0 hello')
        state, text, _ = self.wait()
        self.assertEqual((state, text), (FAILED, 'No agent is set up. Add one in the agents panel.'))

    def test_an_agent_that_is_not_signed_in(self):
        self.start(env={'FAKE_ACP_AUTH': '1'})
        self.command('acp-once 0 hello')
        state, text, _ = self.wait()
        self.assertEqual(state, FAILED)
        self.assertTrue(text.endswith(' is not signed in.'), text)

    def test_a_permission_request_is_answered_cancelled(self):
        self.start()
        self.command(f'acp-once 0 edit {self.file} changed')
        state, text, _ = self.wait()
        self.assertEqual(state, DONE)
        self.assertEqual(self.file.read_text(), 'one\ntwo\nthree\n')
        answers = [m for m in self.sent() if 'result' in m and 'outcome' in (m['result'] or {})]
        self.assertEqual(answers[0]['result'], {'outcome': {'outcome': 'cancelled'}})

    def test_a_cancel_withdraws_the_request(self):
        self.start()
        self.command('acp-once 0 slow')
        self.wait(until=(RUN,))
        self.command('wait 600')
        self.command('acp-once-cancel 0')
        self.assertEqual(self.state()[0]['state'], str(IDLE))
        self.command('wait 300')
        self.assertIn('session/cancel', [m.get('method') for m in self.sent()])

    def test_a_kept_program_serves_the_next_request_in_a_session_of_its_own(self):
        self.start()
        self.command('acp-once 1 hello')
        self.assertEqual(self.wait(1)[0], DONE)
        self.assertEqual(self.state(1)[0]['up'], '1')
        self.command('acp-once 1 slow')
        self.command('wait 400')
        self.command('acp-once 1 hello')            # the one that runs is withdrawn
        state, text, _ = self.wait(1)
        self.assertEqual(state, DONE)
        self.assertIn('Hello', text)
        methods = [m.get('method') for m in self.sent()]
        self.assertEqual(methods.count('initialize'), 1)
        self.assertEqual(methods.count('session/new'), 3)
        self.assertEqual(methods.count('session/cancel'), 1)

    def test_an_agent_that_dies_fails_the_request(self):
        self.start()
        self.command('acp-once 0 die')
        state, text, _ = self.wait()
        self.assertEqual(state, FAILED)
        self.assertTrue(text.endswith(' stopped before it answered.'), text)


if __name__ == '__main__':
    unittest.main()
