#!/usr/bin/env python3
"""Terminal threads in the agents panel (src/app/acp_term.s, termview.s term_agent_*): the picker's Terminal
makes a thread that is a shell, listed among the threads; [agents] terminal_command is typed into it; a shell
that exits takes its thread, a deleted thread ends its shell; the bottom panel's terminals are not touched.
Over the control socket, as tests/acp.py (whose harness this uses)."""
import re
import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import acp  # noqa: E402  (the harness: AcpCase)


class TerminalCase(acp.AcpCase):
    BASE = acp.AcpCase.BASE + '[terminal]\nshell = /bin/sh\n'

    def tearDown(self):
        self.stop()
        deadline = time.monotonic() + 10            # a shell that is leaving may still write its history
        while True:                                 #   file into the home folder (the test's own)
            try:
                self.tmp.cleanup()
                return
            except OSError:
                if time.monotonic() > deadline:
                    raise
                time.sleep(0.1)

    def term(self):
        return self.command('print-acp-term')

    def wait_screen(self, text, seconds=10):
        """the open terminal thread's screen once it holds text"""
        deadline = time.monotonic() + seconds
        while True:
            self.command('wait 50')
            out = self.term()
            if text in out:
                return out
            if time.monotonic() > deadline:
                self.fail(f'{text!r} never showed in:\n{out}')
            time.sleep(0.05)

    def wait_gone(self, seconds=10):
        deadline = time.monotonic() + seconds
        while 'shells=0' not in self.term():
            if time.monotonic() > deadline:
                self.fail('the shell stayed:\n' + self.term())
            self.command('wait 50')
            time.sleep(0.05)


class TerminalThreadTest(TerminalCase):
    def test_picker_offers_a_terminal_and_it_runs_a_shell(self):
        self.start()
        self.assertIn('terminal -', self.command('print-acp-pick'))
        self.command('acp-pick terminal')
        self.command('wait 50')
        out = self.term()
        self.assertIn('shells=1 started=1 focus=1', out)
        self.assertIn('thread terminal', out)
        self.assertIn('session terminal ', self.command('print-acp'))      # listed among the threads
        self.assertIn('terminal: Terminal', self.command('print-agents'))
        self.command('acp-term-type echo flint-$((40 + 2))')
        self.wait_screen('flint-42')
        self.command('acp-term-type basename "$PWD"-here')      # in the project's folder
        self.wait_screen('project-here')

    def test_keys_go_to_the_shell(self):
        self.start()
        self.command('acp-pick terminal')
        self.command('wait 50')
        self.command('type echo typed-$((1 + 1))')
        self.command('key Return')
        self.wait_screen('typed-2')

    def test_the_command_is_typed_into_the_shell(self):
        self.start(agents=f'acp.fake = {acp.PYTHON} {acp.FAKE}\nterminal_command = echo agent-cli-$((2 * 3))\n')
        self.assertIn('terminal echo agent-cli', self.command('print-acp-pick'))
        self.command('acp-pick terminal')
        self.wait_screen('agent-cli-6')
        self.assertIn('terminal: echo agent-cli', self.command('print-agents'))

    def test_no_agent_is_needed(self):
        self.start(agents='')
        self.command('acp-pick terminal')
        self.command('wait 50')
        self.assertIn('shells=1', self.term())

    def test_exit_takes_the_thread_and_delete_ends_the_shell(self):
        self.start()
        self.command('acp-pick terminal')
        self.command('wait 50')
        self.command('acp-term-type exit')
        self.wait_gone()
        self.assertNotIn('session terminal', self.command('print-acp'))
        self.command('acp-pick terminal')
        self.command('wait 50')
        self.assertIn('shells=1', self.term())
        self.command('agent-list menu Terminal')
        self.command('menu-pick Delete thread')
        self.command('dialog yes')
        self.wait_gone()
        self.assertNotIn('session terminal', self.command('print-acp'))

    def test_beside_the_panel_terminal_and_an_agent_thread(self):
        self.start()
        self.command('cmd toggle_terminal')
        self.command('wait 50')
        self.command('acp-pick terminal')
        self.command('wait 50')
        self.command('acp-term-type echo thread-$((5 + 5))')
        self.wait_screen('thread-10')
        self.assertNotIn('thread-10', self.command('print-term'))   # the bottom panel's shell is another
        self.new()                                                  # an agent's thread beside it
        self.prompt('hello')
        self.assertIn('thread other', self.term())
        self.assertIn('shells=1', self.term())                      # the shell stays while another thread shows
        self.assertIn('focus=0', self.term())

    def test_a_thread_kept_from_before_gets_a_new_shell(self):
        self.start()
        self.command('acp-pick terminal')
        self.command('wait 50')
        self.stop()
        self.start()
        self.assertIn('session terminal ', self.command('print-acp'))
        self.assertIn('shells=0', self.term())
        self.command('print-agents 1')                 # (opens the first thread)
        self.command('wait 50')
        self.assertIn('shells=1', self.term())


class TerminalSettingsTest(TerminalCase):
    """a terminal thread is a terminal: [terminal]'s settings are its own"""

    def shape(self):
        """(cell width, cell height, columns, rows) of the open terminal thread"""
        self.command('wait 50')
        first = self.term().splitlines()[0]
        cell = re.search(r'cell=(\d+)x(\d+)', first)
        grid = re.search(r'grid=(\d+)x(\d+)', first)
        return tuple(int(n) for n in cell.groups() + grid.groups())

    def test_font_size_and_line_height(self):
        self.BASE = acp.AcpCase.BASE + '[terminal]\nshell = /bin/sh\nfont_size = 10\n'
        self.start()
        self.command('acp-pick terminal')
        small = self.shape()
        self.command('cmd toggle_terminal')             # the bottom panel's terminal has the same cell
        self.command('wait 50')
        self.assertEqual(self.shape()[:2], small[:2])
        self.stop()
        self.BASE = acp.AcpCase.BASE + '[terminal]\nshell = /bin/sh\nfont_size = 20\n'
        self.start()
        self.command('print-agents 1')                  # the thread kept, opened again
        large = self.shape()
        self.assertGreater(large[0], small[0])          # a wider, taller cell: fewer columns and rows
        self.assertGreater(large[1], small[1])
        self.assertLess(large[2], small[2])
        self.assertLess(large[3], small[3])
        self.stop()
        self.BASE = acp.AcpCase.BASE + '[terminal]\nshell = /bin/sh\nfont_size = 20\nline_height = 2.0\n'
        self.start()
        self.command('print-agents 1')
        spaced = self.shape()
        self.assertEqual(spaced[0], large[0])
        self.assertGreater(spaced[1], large[1])
        self.assertLess(spaced[3], large[3])

    def test_the_shell_is_the_terminals(self):
        shell = self.work / 'myshell'
        shell.write_text('#!/bin/sh\necho my-own-shell-$((3 + 4))\nexec /bin/sh\n')
        shell.chmod(0o755)
        self.BASE = acp.AcpCase.BASE + f'[terminal]\nshell = {shell}\n'
        self.start()
        self.command('acp-pick terminal')
        self.wait_screen('my-own-shell-7')


class TerminalContextTest(TerminalCase):
    """the editor's context goes to a terminal thread as it goes to an agent's box: a mention at its prompt"""

    def open_selected(self):
        self.command(f'open {self.file}')
        self.command('key Down')
        self.command('key shift+Down')
        self.command('key shift+Down')                  # lines 2 to 4: the line the selection ends on counts

    def test_a_mention_of_the_selection_is_typed_at_the_prompt(self):
        self.start(agents='terminal_command = echo up-$((1 + 1)); cat\n')   # (cat shows what was typed and what was entered)
        self.command('acp-pick terminal')
        self.wait_screen('up-2')
        self.open_selected()
        self.command('cmd agents_insert_mention')
        out = self.wait_screen('@a.txt#L2-4')
        self.assertEqual(out.count('@a.txt#L2-4'), 1)   # typed, not entered: cat has not echoed the line
        self.assertIn('focus=1', out)                   # and the keys are the terminal's
        self.command('type explain')
        self.command('key Return')
        out = self.wait_screen('@a.txt#L2-4 explain\n@a.txt#L2-4 explain')

    def test_focus_from_the_editor_takes_the_selection(self):
        self.start(agents='terminal_command = echo up-$((1 + 1)); cat\n')
        self.command('acp-pick terminal')
        self.wait_screen('up-2')
        self.open_selected()
        self.assertIn('focus=0', self.term())
        self.command('cmd agents_focus_input')
        out = self.wait_screen('@a.txt#L2-4')
        self.assertIn('focus=1', out)
        self.command('cmd agents_focus_input')          # and back to the editor
        self.assertIn('focus=0', self.term())

    def test_the_file_without_a_selection(self):
        self.start(agents='terminal_command = echo up-$((1 + 1)); cat\n')
        self.command('acp-pick terminal')
        self.wait_screen('up-2')
        self.command(f'open {self.file}')
        self.command('cmd agents_insert_mention')
        out = self.wait_screen('@a.txt')
        self.assertNotIn('#L', out)
        self.command('type next')                       # a blank after it: what is typed next is a word apart
        self.wait_screen('@a.txt next')

    def test_add_to_chat(self):
        self.start(agents='terminal_command = echo up-$((1 + 1)); cat\n')
        self.command('acp-pick terminal')
        self.wait_screen('up-2')
        self.command(f'open {self.file}')
        self.command('cmd agents_add_to_chat')
        self.wait_screen('@a.txt')

    def test_an_agents_thread_still_gets_it_in_its_box(self):
        self.start()
        self.command('acp-pick terminal')
        self.command('wait 50')
        self.new()                                      # an agent's thread shows now
        self.open_selected()
        self.command('cmd agents_insert_mention')
        self.command('wait 50')
        self.assertIn('@a.txt#L2-4', self.command('print-agent-input'))
        self.assertNotIn('@a.txt', self.term())


if __name__ == '__main__':
    unittest.main()
