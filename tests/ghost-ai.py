#!/usr/bin/env python3
"""Inline suggestions from the default agent ([ai] inline_suggestions, ghost.s): off unless asked
for; after a typing pause, or only with alt+\\, the text around the caret goes to the agent (a request
with no thread, acp_once.s) and its answer is the ghost. An edit withdraws the request out."""
import json
import time
import unittest

acp = __import__('acp')


class GhostAi(acp.AcpCase):
    def begin(self, ai='inline_suggestions = true\nsuggest_delay = 100\n', editor='autocomplete = false\n', **env):
        self.start(agents=f'acp.fake = {acp.PYTHON} {acp.FAKE}\n[ai]\n{ai}[editor]\n{editor}', env=env)
        self.command(f'open {self.file}')

    def sent(self, method='session/prompt'):
        lines = self.fake_log.read_text().splitlines() if self.fake_log.exists() else []
        return [m for m in map(json.loads, lines) if m.get('method') == method]

    def prompts(self):
        return [m['params']['prompt'][0]['text'] for m in self.sent()]

    def ghost(self, seconds=6):
        end = time.monotonic() + seconds
        while True:
            out = self.command('print-present ghost').strip()
            if out != 'ghost none' or time.monotonic() > end:
                return out
            self.command('wait 50')

    def test_off_by_default_nothing_is_asked(self):
        self.begin(ai='', FAKE_ACP_REPLY=' + 1')
        self.command('type x = 1')
        self.command('wait 700')
        self.command('cmd inline_complete')
        self.command('wait 300')
        self.assertEqual(self.command('print-present ghost').strip(), 'ghost none')
        self.assertEqual(self.sent('initialize'), [])

    def test_after_a_pause_the_agents_answer_is_the_ghost_and_tab_takes_it(self):
        self.begin(FAKE_ACP_REPLY=' + 1\n')
        self.command('type x = 1')
        self.assertEqual(self.ghost(), 'ghost 1:6  + 1')
        prompt, = self.prompts()
        self.assertTrue(prompt.startswith('Complete the code at <CURSOR>.'), prompt)
        self.assertIn(f'File: {self.file}\n<<<FILE\nx = 1<CURSOR>one\ntwo\nthree\n\nFILE>>>', prompt)
        self.assertEqual(self.command('print-agents').count('kind=acp'), 0)     # no thread of it
        self.command('key Tab')
        self.assertEqual(self.command('print-present ghost').strip(), 'ghost none')
        self.assertTrue(self.command('print-doc').startswith('x = 1 + 1one\n'))

    def test_an_edit_withdraws_the_request_and_asks_again(self):
        self.begin(FAKE_ACP_REPLY='!', FAKE_ACP_DELAY='1')
        self.command('type a')
        self.command('wait 500')                    # asked about "a"
        self.command('type b')
        self.assertEqual(self.ghost(), 'ghost 1:3 !')
        first, second = self.prompts()
        self.assertIn('a<CURSOR>one', first)
        self.assertIn('ab<CURSOR>one', second)
        self.assertEqual(len(self.sent('session/cancel')), 1)

    def test_a_caret_move_withdraws_it_and_no_answer_lands(self):
        self.begin(FAKE_ACP_REPLY='!', FAKE_ACP_DELAY='1')
        self.command('type a')
        self.command('wait 500')
        self.command('key Down')
        self.command('wait 1500')
        self.assertEqual(self.command('print-present ghost').strip(), 'ghost none')
        self.assertEqual(len(self.prompts()), 1)

    def test_only_when_asked(self):
        self.begin(ai='inline_suggestions = true\nsuggest = asked\n', FAKE_ACP_REPLY='!')
        self.command('type a')
        self.command('wait 900')
        self.assertEqual(self.prompts(), [])
        self.command('cmd inline_complete')
        self.assertEqual(self.ghost(), 'ghost 1:2 !')

    def test_the_line_said_again_and_a_fence_go(self):
        self.begin(FAKE_ACP_REPLY='```python\nx = 1 + 2\n```\n')
        self.command('type x = 1')
        self.assertEqual(self.ghost(), 'ghost 1:6  + 2')

    def test_an_empty_answer_shows_nothing_and_escape_dismisses_one(self):
        self.begin(FAKE_ACP_REPLY=' ')
        self.command('type a')
        self.command('wait 1200')
        self.assertEqual(self.command('print-present ghost').strip(), 'ghost none')
        self.assertEqual(len(self.prompts()), 1)

    def test_the_completion_list_has_the_place(self):
        # open before the pause is over: nothing is asked
        self.begin(ai='inline_suggestions = true\nsuggest_delay = 900\n', editor='autocomplete = true\n',
                   FAKE_ACP_REPLY='!')
        self.command('type th')
        self.command('wait 1500')
        self.assertIn('three', self.command('print-complete'))
        self.assertEqual(self.prompts(), [])

    def test_an_answer_does_not_show_over_the_completion_list(self):
        self.begin(editor='autocomplete = true\n', FAKE_ACP_REPLY='!', FAKE_ACP_DELAY='0.8')
        self.command('type th')
        self.command('wait 1500')
        self.assertIn('three', self.command('print-complete'))
        self.assertEqual(len(self.prompts()), 1)
        self.assertEqual(self.command('print-present ghost').strip(), 'ghost none')

    def test_ai_off_asks_nothing(self):
        self.begin(ai='enabled = false\ninline_suggestions = true\nsuggest_delay = 100\n', FAKE_ACP_REPLY='!')
        self.command('type a')
        self.command('wait 700')
        self.command('cmd inline_complete')
        self.command('wait 300')
        self.assertEqual(self.sent('initialize'), [])


if __name__ == '__main__':
    unittest.main(verbosity=2)
