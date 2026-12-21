#!/usr/bin/env python3
"""A git diff tab's Previous File and Next File (the toolbar's arrows; Diff: Previous File, Diff: Next
File): the tab goes, in place, to the file before or after its own among the change's files."""
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()


@unittest.skipIf(shutil.which('git') is None, 'git is not installed')
class Step(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-dstep-')
        self.work = Path(self.tmp.name).resolve()
        self.proj = self.work / 'proj'
        (self.proj / 'sub').mkdir(parents=True)
        for name in ('a.txt', 'sub/b.txt', 'c.txt'):
            (self.proj / name).write_text('one\n', encoding='utf-8')
        git = ['git', '-C', str(self.proj), '-c', 'user.name=t', '-c', 'user.email=t@t']
        subprocess.run([*git, 'init', '-q'], check=True)
        subprocess.run([*git, 'add', '.'], check=True)
        subprocess.run([*git, 'commit', '-q', '-m', 'one'], check=True)
        (self.proj / 'a.txt').write_text('one\ntwo\n', encoding='utf-8')
        (self.proj / 'sub/b.txt').write_text('one\nbee\n', encoding='utf-8')
        (self.proj / 'd.txt').write_text('new\n', encoding='utf-8')     # untracked
        (self.work / 'config/flint').mkdir(parents=True)
        (self.work / 'config/flint/config').write_text('[git]\nenabled = true\n', encoding='utf-8')
        self.env = dict(os.environ, HOME=self.work.as_posix(),
                        XDG_CONFIG_HOME=(self.work / 'config').as_posix(),
                        XDG_STATE_HOME=(self.work / 'state').as_posix())

    def tearDown(self):
        self.tmp.cleanup()

    def run_editor(self, actions):
        script = self.work / 'actions.rsc'
        script.write_text('\n'.join(['wait 100', 'wait-git', 'open ' + (self.proj / 'a.txt').as_posix(),
                                     'cmd git_changes', 'wait-git', *actions, 'quit']) + '\n', encoding='utf-8')
        result = subprocess.run([str(EXE), self.proj.as_posix(), '--headless', '1000x600', '--scale', '1',
                                 '--script', script.as_posix()], env=self.env, capture_output=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors='replace'))
        return result.stdout.decode('utf-8', errors='replace').splitlines()

    def active(self, out):
        return [l.split(' active=')[1].split(' line=')[0] for l in out if l.startswith('tabs=')]

    def test_next_and_previous_walk_the_changed_files_in_one_tab(self):
        step = ['wait-git', 'wait 150', 'print-state']
        out = self.run_editor(['cmd diff_next_file', *step, 'print-doc', 'cmd diff_next_file', *step,
                               'cmd diff_next_file', *step, 'print-toast', 'cmd diff_prev_file', *step,
                               'cmd diff_prev_file', *step, 'cmd diff_prev_file', *step, 'print-toast'])
        self.assertEqual(self.active(out), ['b.txt (changes)', 'd.txt (changes)', 'd.txt (changes)',
                                            'b.txt (changes)', 'a.txt (changes)', 'a.txt (changes)'], out)
        self.assertTrue(all(l.startswith('tabs=2 ') for l in out if l.startswith('tabs=')), out)
        self.assertIn('bee', out)                                   # the next file's diff, fetched
        self.assertEqual([l for l in out if l.startswith('toast=')],
                         ['toast=No next file in this change', 'toast=No previous file in this change'])

    def test_the_toolbar_has_the_two_arrows(self):
        out = self.run_editor(['shot ' + (self.work / 's.ppm').as_posix(), 'click 371 93', 'wait-git', 'wait 150',
                               'print-state', 'click 401 93', 'wait-git', 'wait 150', 'print-state'])
        self.assertEqual(self.active(out), ['a.txt (changes)', 'b.txt (changes)'], out)


if __name__ == '__main__':
    unittest.main()
