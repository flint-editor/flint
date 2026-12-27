#!/usr/bin/env python3
"""The panel bar's top entries (panelbar.s): Explorer and Git pick the sidebar's view. Git puts source
control there (gitview_side_draw), the history then has no panel beside its work tree row, and a commit
from the sidebar commits; the lit entry hides the sidebar, Explorer brings the explorer back."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()
# source control in the sidebar at --scale 1, a window 1400x860, one repository: the message box and
# the button under it (scm.s: header, branch row, message, button)
MESSAGE = (160, 136)
MAIN_BUTTON = (160, 176)


@unittest.skipIf(os.name == 'nt', 'the panel bar is checked on Unix')
class GitSidebar(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='flint-gitside-')
        self.work = Path(self.temporary.name).resolve()
        self.repo = self.work / 'repo'
        self.repo.mkdir()
        config = self.work / 'config/flint/config'
        config.parent.mkdir(parents=True)
        config.write_text('[files]\nrestore_session = false\nrestore_project = false\n'
                          '[updates]\ncheck = false\n[ui]\nagents_panel = false\n'
                          '[editor]\ncursor_blink = false\n')
        self.env = dict(os.environ, HOME=str(self.work), XDG_CONFIG_HOME=str(self.work / 'config'),
                        XDG_STATE_HOME=str(self.work / 'state'), GIT_CONFIG_NOSYSTEM='1')
        self.git('init', '-q', '-b', 'main')
        self.git('config', 'user.name', 'Test')
        self.git('config', 'user.email', 'test@example.invalid')
        (self.repo / 'a.txt').write_text('one\n')
        self.git('add', '.')
        self.git('commit', '-qm', 'Initial')
        (self.repo / 'a.txt').write_text('two\n')            # not staged
        (self.repo / 'b.txt').write_text('staged\n')
        self.git('add', 'b.txt')

    def tearDown(self):
        self.temporary.cleanup()

    def git(self, *args):
        return subprocess.check_output(['git', '-C', str(self.repo), *args], env=self.env, text=True)

    def run_ui(self, lines):
        script = self.work / 'commands.rsc'
        script.write_text('\n'.join(['wait-git', 'wait 100', *lines, 'quit']) + '\n')
        result = subprocess.run([str(EXE), str(self.repo), '--headless', '1400x860', '--scale', '1',
                                 '--script', str(script)], env=self.env, capture_output=True,
                                text=True, timeout=30, check=True)
        return result.stdout.splitlines()

    @staticmethod
    def top(out):
        """{view: ((x, y, w, h), lit)} from print-debug-toolbar's pbtop lines"""
        return {l.split()[2]: (tuple(int(v) for v in l.split()[3:7]), l.endswith(' active'))
                for l in out if l.startswith('pbtop ')}

    @staticmethod
    def center(rect):
        x, y, w, h = rect
        return 'click %d %d' % (x + w // 2, y + h // 2)

    def entries(self):
        out = self.run_ui(['print-debug-toolbar'])
        top = self.top(out)
        self.assertEqual(list(top), ['explorer', 'git', 'run'], out)   # run: the Run sidebar
        self.assertTrue(top['explorer'][1], out)               # the explorer's, as before
        self.assertFalse(top['git'][1], out)
        bottom = [l for l in out if l.startswith('pbar ')]
        self.assertEqual([l.split()[2] for l in bottom][:3], ['debug', 'run', 'terminal'], out)
        self.assertLess(top['git'][0][1] + top['git'][0][3], int(bottom[0].split()[4]), out)
        return top['explorer'][0], top['git'][0]

    def test_entries_switch_the_sidebar(self):
        explorer, git = self.entries()
        out = self.run_ui([self.center(git), 'wait 100', 'wait-git', 'print-debug-toolbar', 'echo --',
                           self.center(explorer), 'wait 100', 'print-debug-toolbar', 'echo --',
                           self.center(explorer), 'wait 100', 'print-debug-toolbar', 'print-state'])
        parts = []
        while '--' in out:
            parts.append(out[:out.index('--')])
            out = out[out.index('--') + 1:]
        parts.append(out)
        on_git, back, hidden = (self.top(p) for p in parts)
        self.assertTrue(on_git['git'][1] and not on_git['explorer'][1], parts[0])
        self.assertTrue(back['explorer'][1] and not back['git'][1], parts[1])
        # the lit entry hides the sidebar: none is lit
        self.assertFalse(hidden['explorer'][1] or hidden['git'][1], parts[2])

    def test_commit_from_the_sidebar(self):
        _, git = self.entries()
        subject = 'From the sidebar'
        # a file open in the editor: the message box has the keys all the same
        out = self.run_ui(['open %s' % (self.repo / 'a.txt'), 'wait 100', self.center(git), 'wait 100',
                           'wait-git', 'print-scm', 'echo --', 'click %d %d' % MESSAGE, 'type ' + subject,
                           'print-state', 'click %d %d' % MAIN_BUTTON, 'wait-git', 'wait 200', 'wait-git',
                           'print-scm', 'print-debug-toolbar'])
        before, after = out[:out.index('--')], out[out.index('--') + 1:]
        self.assertIn('action=commit', before, before)
        self.assertTrue(any(l.split() == ['A', 'b.txt'] for l in before), before)
        state = [l for l in after if l.startswith('tabs=')]
        self.assertIn('dirty=0', state[0], after)                       # nothing typed into a.txt
        self.assertEqual(self.git('log', '-1', '--format=%s').strip(), subject)
        self.assertEqual(self.git('show', '--name-only', '--format=', 'HEAD').split(), ['b.txt'])
        self.assertEqual(self.git('status', '--porcelain').splitlines(), [' M a.txt'])
        self.assertFalse(any(l.split() == ['A', 'b.txt'] for l in after), after)
        self.assertTrue(self.top(after)['git'][1], after)       # the sidebar stays on Git

    def test_history_leaves_source_control_to_the_sidebar(self):
        # the work tree row selected: with the Git view in the sidebar the list takes the tab's width;
        # without it source control is beside the list, its message box there
        _, git = self.entries()
        side = self.run_ui([self.center(git), 'wait 100', 'cmd git_history', 'wait-git', 'wait 200',
                            'click 900 136', 'print-state'])
        tab = self.run_ui(['cmd git_history', 'wait-git', 'wait 200', 'click 1150 136', 'print-state'])
        focus = lambda out: [l.split()[1] for l in out if l.startswith('tabs=')]
        self.assertEqual(focus(side), ['focus=0'], side)        # the list's row, the editor's focus
        self.assertEqual(focus(tab), ['focus=9'], tab)          # FOCUS_SCM: the message box


if __name__ == '__main__':
    unittest.main()
