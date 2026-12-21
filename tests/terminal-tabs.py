#!/usr/bin/env python3
"""Terminal tabs own hover close buttons without changing another tab's selection."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()


# the panel bar down the window's left side (panelbar.s) at scale 1: the panel and its tabs start right of it
BAR = 40

class TerminalTabs(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-terminal-tabs-')
        self.home = Path(self.tmp.name).resolve()
        self.env = dict(os.environ, HOME=self.home.as_posix(),
                        XDG_CONFIG_HOME=(self.home / 'config').as_posix(),
                        XDG_STATE_HOME=(self.home / 'state').as_posix())
        config = self.home / 'config/flint/config'
        config.parent.mkdir(parents=True)
        # Python provides the same interactive terminal and OSC titles on every platform.
        config.write_text('[ui]\nsidebar = false\nagents_panel = false\n'
                          '[terminal]\nshell = ' + Path(sys.executable).as_posix() + '\n'
                          '[updates]\ncheck = false\n[git]\nenabled = false\n', encoding='utf-8')

    def tearDown(self):
        # Windows releases the folder only once every pseudoconsole's shell has exited.
        for _ in range(50):
            try:
                self.tmp.cleanup()
                return
            except OSError:
                time.sleep(0.2)
        self.tmp.cleanup()

    def run_editor(self, actions, width=1000):
        lines = []
        for index in range(3):
            lines += ['cmd new_terminal', 'wait 300',
                      f"type print('\\x1b]0;tab\\x07SESSION_{index}')",
                      'key Return', 'wait 200']
        script = self.home / 'commands.rsc'
        script.write_text('\n'.join([*lines, *actions, 'quit']) + '\n', encoding='utf-8')
        result = subprocess.run([str(EXE), str(self.home), '--headless', f'{width}x700',
                                 '--script', str(script)], env=self.env, capture_output=True,
                                text=True, encoding='utf-8', timeout=20)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def states(self, output):
        return [line for line in output.splitlines() if line.startswith('tabs=')]

    def close_crop(self, path, tab):
        magic, dimensions, maximum, pixels = path.read_bytes().split(b'\n', 3)
        self.assertEqual((magic, maximum), (b'P6', b'255'))
        width, height = map(int, dimensions.split())
        self.assertEqual((width, height), (1000, 700))
        # Fixed UI metrics: 66 px tabs, 20 px close target inside each tab.
        x = BAR + 46 + tab * 66
        return b''.join(pixels[(y * width + x) * 3:(y * width + x + 20) * 3]
                        for y in range(418, 438))

    def test_close_buttons_follow_each_hovered_tab(self):
        idle = self.home / 'idle.ppm'
        shots = [self.home / f'hover-{i}.ppm' for i in range(3)]
        away = self.home / 'away.ppm'
        actions = ['move 500 200', f'shot {idle.as_posix()}']
        for i, shot in enumerate(shots):
            actions += [f'move {BAR + 18 + i * 66} 428', f'shot {shot.as_posix()}']
        actions += ['move 500 200', f'shot {away.as_posix()}']
        self.run_editor(actions)
        for i, shot in enumerate(shots):
            for tab in range(3):
                before, after = self.close_crop(idle, tab), self.close_crop(shot, tab)
                if tab == i:
                    self.assertNotEqual(before, after)
                else:
                    self.assertEqual(before, after)
                self.assertEqual(before, self.close_crop(away, tab))

    def test_closing_inactive_tab_preserves_current_terminal(self):
        output = self.run_editor([f'move {BAR + 56} 428', 'down', 'print-state', 'print-term',
                                  'up', 'print-state', 'print-term'])
        states = self.states(output)
        self.assertEqual(len(states), 2, output)
        self.assertIn('term=3', states[0])
        self.assertIn('term=2', states[1])
        self.assertEqual(output.count('\nSESSION_2\n'), 2, output)
        self.assertNotIn('SESSION_0', output)

    def test_middle_active_and_last_tabs_close_individually(self):
        output = self.run_editor([f'click {BAR + 122} 428', 'print-state', 'print-term',
                                  f'click {BAR + 122} 428', 'print-state', 'print-term',
                                  f'click {BAR + 56} 428', 'print-state'])
        states = self.states(output)
        self.assertEqual(len(states), 3, output)
        self.assertIn('term=2', states[0])
        self.assertIn('term=1', states[1])
        self.assertNotIn('term=', states[2])
        self.assertIn('\nSESSION_2\n', output)
        self.assertIn('\nSESSION_0\n', output)
        self.assertNotIn('SESSION_1', output)

    def test_crowded_tabs_do_not_take_toolbar_clicks(self):
        # the header's buttons from the right edge, 24 px each and 4 apart, 8 in: Hide, Full-Screen,
        # Full-Width, New; at this width the tabs run under all four
        output = self.run_editor([f'click {BAR + 96} 428', 'print-state',
                                  f'click {BAR + 180} 428', 'print-state'], width=BAR + 200)
        states = self.states(output)
        self.assertEqual(len(states), 2, output)
        self.assertIn('term=4', states[0])
        self.assertIn('term=4 hidden', states[1])

    def test_overflowing_tabs_keep_the_current_one_reachable(self):
        # 16 terminals cannot all fit 600 px: the strip scrolls to the current one, and
        # Next/Previous Tab cycle terminals while the terminal has focus.
        lines = []
        for index in range(16):
            lines += ['cmd new_terminal', 'wait 250', f"type print('SESSION_{index}')",
                      'key Return', 'wait 150']
        # from the last terminal, the next one wraps to the first and the strip follows
        lines += ['move 300 100', 'key ctrl+Tab', f'click {BAR + 20} 428', 'print-term',
                  'key ctrl+Tab', 'print-term',
                  # back to the last: the leftmost tab shown is no longer the first terminal
                  'key ctrl+shift+Tab', 'key ctrl+shift+Tab', f'click {BAR + 20} 428', 'print-term', 'quit']
        script = self.home / 'commands.rsc'
        script.write_text('\n'.join(lines) + '\n', encoding='utf-8')
        result = subprocess.run([str(EXE), str(self.home), '--headless', f'{BAR + 600}x700',
                                 '--script', str(script)], env=self.env, capture_output=True,
                                text=True, encoding='utf-8', timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)
        shown = [line for line in result.stdout.splitlines() if line.startswith('SESSION_')]
        self.assertEqual(len(shown), 3, result.stdout)
        self.assertEqual(shown[:2], ['SESSION_0', 'SESSION_1'])
        self.assertNotEqual(shown[2], 'SESSION_0')


if __name__ == '__main__':
    unittest.main(verbosity=2)
