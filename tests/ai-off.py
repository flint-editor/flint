#!/usr/bin/env python3
"""[ai] enabled = false: everything AI goes. No agents panel, Agents view or their buttons, no command
of theirs in the palette or on a key, no commit message draft, no inline suggestion, of the settings
only the switch itself; no agent's program starts, and the ones running end when it is turned off."""
import json
import os
import subprocess
import time
import unittest

acp = __import__('acp')
OFF = '[ai]\nenabled = false\ninline_suggestions = true\nsuggest_delay = 100\n'


class AiOff(acp.AcpCase):
    def begin(self, ai=OFF, ui='agents_panel = true\n', **env):
        self.start(agents=f'acp.fake = {acp.PYTHON} {acp.FAKE}\n{ai}[ui]\n{ui}', env=env)

    def state(self):
        line = self.command('print-panels') + ' ' + self.command('print-state')
        return dict(kv.split('=', 1) for kv in line.split() if '=' in kv)

    def started(self):
        lines = self.fake_log.read_text().splitlines() if self.fake_log.exists() else []
        return [m for m in map(json.loads, lines) if m.get('method') == 'initialize']

    def palette(self, text):
        self.command('cmd command_palette')
        self.command('type ' + text)
        out = self.command('print-palette')
        self.command('key Escape')
        return out

    def settings(self):
        self.command('cmd settings')
        return self.command('print-settings')

    def test_on_is_the_default_and_everything_is_there(self):
        self.begin(ai='')
        self.assertEqual(self.state()['agents'], '1')
        self.assertIn('Agents: New Conversation', self.palette('Agents'))
        rows = self.settings()
        for key in ('ai.enabled', 'ai.default_agent', 'ai.inline_suggestions', 'agents.notify_end', 'git.commit_ai'):
            self.assertIn(key, rows)

    def test_no_panel_view_or_command(self):
        self.begin(ui='agents_panel = true\nagents_view = true\n')
        self.assertEqual(self.state()['agents'], '0')
        for name in ('toggle_agents', 'focus_agents', 'toggle_agents_view', 'agents_open', 'agents_new_conversation'):
            self.command('cmd ' + name)
        self.command('key alt+t')
        self.command('key ctrl+alt+a')
        self.command('wait 100')
        state = self.state()
        self.assertEqual(state['agents'], '0')
        self.assertTrue(self.command('print-agview').startswith('agview off'))
        out = self.palette('Agents')
        self.assertNotIn('Agents:', out)
        self.assertNotIn('Toggle Agents', out)
        self.assertNotIn('Git: ', self.palette('Commit Message'))
        self.assertEqual(self.started(), [])

    def test_of_the_settings_only_the_switch_shows(self):
        self.begin()
        rows = self.settings()
        self.assertIn('ai.enabled', rows)
        for key in ('ai.default_agent', 'ai.inline_suggestions', 'ai.suggest', 'agents.', 'claude.', 'git.commit_ai',
                    'ui.agents_panel', 'ui.agents_width', 'ui.agents_view'):
            self.assertNotIn(key, rows, key)
        self.assertIn('editor.autocomplete', rows)          # the completion list is no AI

    def test_nothing_is_asked_and_no_program_starts(self):
        self.begin(FAKE_ACP_REPLY='!')
        self.command(f'open {self.file}')
        self.command('type a')
        self.command('wait 600')
        self.command('cmd inline_complete')
        self.command('acp-once 0 hello')
        self.assertFalse(self.reply('agent-new acp')[1])     # refused: no driver
        self.command('wait 300')
        self.assertEqual(self.command('print-present ghost').strip(), 'ghost none')
        self.assertIn('state=4', self.command('print-acp-once 0'))
        self.assertIn('AI is off in Settings.', self.command('print-acp-once 0'))
        self.assertEqual(self.started(), [])

    def test_turned_off_while_an_agent_runs_its_program_ends(self):
        self.begin(ai='')
        self.new()
        self.prompt('hello')
        self.assertEqual(len(self.started()), 1)
        text = self.config.read_text()
        self.config.write_text(text + '[ai]\nenabled = false\n')
        end = time.monotonic() + 8
        while self.state()['agents'] != '0':
            self.assertLess(time.monotonic(), end, 'the config was not read again')
            self.command('wait 100')
        self.command('wait 500')
        running = subprocess.run(['pgrep', '-f', str(self.fake_log.parent) + '|fake-acp.py'], capture_output=True, text=True)
        mine = [p for p in running.stdout.split()
                if str(self.process.pid) in subprocess.run(['ps', '-o', 'ppid=', '-p', p], capture_output=True,
                                                           text=True).stdout]
        self.assertEqual(mine, [])
        self.assertNotIn('Agents:', self.palette('Agents'))
        # and back on: the panel and the commands return
        self.config.write_text(text + '[ai]\nenabled = true\n')
        end = time.monotonic() + 8
        while self.state()['agents'] != '1':
            self.assertLess(time.monotonic(), end, 'the config was not read again')
            self.command('wait 100')
        self.assertIn('Agents: New Conversation', self.palette('Agents'))


class CommitOff(unittest.TestCase):
    def test_no_draft_button_and_nothing_is_drafted(self):
        commit = __import__('commit-ai')
        case = commit.CommitAi('test_off')
        case.setUp()
        try:
            r = case.native(['wait-git', 'cmd git_history', 'wait-git', 'cmd git_generate_message', 'wait-ai',
                             'print-scm', 'print-ai'],
                            agents=f'acp.fake = {acp.PYTHON} {acp.FAKE}\n[ai]\nenabled = false\ndefault_agent = fake\n')
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertNotIn('Describe the selected changes', r.stdout)
            self.assertNotIn('draft-note', r.stdout)
            self.assertIn('AI commit messages are off.', r.stdout)
            self.assertEqual(case.prompts(), [])
        finally:
            case.tearDown()


if __name__ == '__main__':
    unittest.main(verbosity=2)
