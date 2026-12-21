#!/usr/bin/env python3
"""A file's history and a selection's (Git: Show History for File, Git: Show History for Selection, and
the editor menu's Git row): a tab "History: NAME" with what the selected commit changed in the file
(renames followed) or in the selected lines alone, and under the diff the commits, newest first; a
click on one shows what that one changed."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()
CHEVRON = ' ›'


class GitFileHistory(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='flint-filehist-')
        self.work = Path(self.temporary.name).resolve()
        self.repo = self.work / 'repo'
        self.repo.mkdir()
        config = self.work / 'config/flint/config'
        config.parent.mkdir(parents=True)
        config.write_text('[files]\nrestore_session = false\nrestore_project = false\n'
                          '[updates]\ncheck = false\n[ui]\nagents_panel = false\n')
        self.env = dict(os.environ, HOME=str(self.work),
                        XDG_CONFIG_HOME=str(self.work / 'config'),
                        XDG_STATE_HOME=str(self.work / 'state'), GIT_CONFIG_NOSYSTEM='1')
        self.git('init', '-q', '-b', 'main')
        self.git('config', 'user.name', 'Test')
        self.git('config', 'user.email', 'test@example.invalid')
        self.write('a.txt', 'one\ntwo\nthree\nfour\n', 'first', add=True)
        (self.repo / 'b.txt').write_text('x\n')
        self.git('add', '.')
        self.git('commit', '-qm', 'only b')
        self.write('a.txt', 'one\ntwo\nTHREE\nfour\n', 'a line three')
        self.git('mv', 'a.txt', 'c.txt')
        self.git('commit', '-qm', 'rename a to c')
        self.write('c.txt', 'ONE\ntwo\nTHREE\nfour\n', 'c line one')

    def tearDown(self):
        self.temporary.cleanup()

    def git(self, *args):
        return subprocess.check_output(['git', '-C', str(self.repo), *args], env=self.env)

    def write(self, name, text, message, add=False):
        (self.repo / name).write_text(text)
        self.git('add', name)
        self.git('commit', '-qm', message)

    def run_ui(self, lines, file='c.txt'):
        script = self.work / 'commands.rsc'
        script.write_text('\n'.join(['wait-git', *lines, 'quit']) + '\n')
        result = subprocess.run([str(EXE), str(self.repo / file), '--headless', '1400x860',
                                 '--script', str(script)], env=self.env, capture_output=True,
                                text=True, timeout=25, check=True, cwd=self.repo)
        return result.stdout

    def test_file_history_follows_renames(self):
        out = self.run_ui(['cmd git_file_history', 'wait 800', 'print-filehist', 'print-doc', 'print-tabs'])
        lines = out.splitlines()
        self.assertEqual(lines[:5], ['History of c.txt', '* c line one <', '* rename a to c', '* a line three',
                                     '* first'])
        self.assertEqual(lines[5:12], ['@@ -1,4 +1,4 @@', 'one', 'ONE', 'two', 'THREE', 'four', '<eod>'])
        self.assertEqual(lines[-1], 'tabs=c.txt | *History: c.txt')
        # the fourth row: the commit that made the file, under the name it had then
        out = self.run_ui(['cmd git_file_history', 'wait 800', 'click 300 720', 'wait 800', 'print-filehist',
                           'print-doc'])
        lines = out.splitlines()
        self.assertEqual(lines[4], '* first <')
        self.assertEqual(lines[6:10], ['one', 'two', 'three', 'four'])

    def test_selection_history(self):
        # lines 2 and 3: the selection ends where line 4 starts
        keys = ['key Down', 'key shift+Down', 'key shift+Down', 'cmd git_selection_history', 'wait 800']
        out = self.run_ui([*keys, 'print-filehist', 'print-doc'])
        self.assertEqual(out.splitlines(), [
            'History of c.txt, lines 2-3', '* a line three <', '* first',
            '@@ -2,2 +2,2 @@', 'two', 'three', 'THREE', '<eod>'])
        # a click on the second commit: what it changed in those lines
        out = self.run_ui([*keys, 'click 300 672', 'wait 300', 'print-filehist', 'print-doc'])
        self.assertEqual(out.splitlines(), [
            'History of c.txt, lines 2-3', '* a line three', '* first <',
            '@@ -0,0 +2,2 @@', 'two', 'three', '<eod>'])
        # no selection: the caret's line
        out = self.run_ui(['cmd git_selection_history', 'wait 800', 'print-filehist'])
        self.assertEqual(out.splitlines(), ['History of c.txt, line 1', '* c line one <', '* first'])

    def test_one_tab_and_the_layouts(self):
        out = self.run_ui(['cmd git_file_history', 'wait 800', 'key ctrl+Tab', 'cmd git_selection_history',
                           'wait 800', 'print-tabs', 'print-filehist', 'click 92 94', 'wait 300',
                           'print-diff-split'])
        lines = out.splitlines()
        self.assertEqual(lines[0], 'tabs=c.txt | *History: c.txt')
        self.assertEqual(lines[1], 'History of c.txt, line 1')
        self.assertEqual(lines[-1], '- one | + ONE')

    def test_editor_menu(self):
        out = self.run_ui(['click 300 150 right', 'print-menu', 'menu-pick Git' + CHEVRON, 'print-menu',
                           'menu-pick Show History for File', 'wait 800', 'print-filehist'])
        lines = out.splitlines()
        self.assertEqual(lines[:8], ['Cut', 'Copy', 'Paste', 'Select All', 'Toggle Comment', 'Go to File',
                                     '-', 'Git' + CHEVRON])
        self.assertEqual(lines[8:11], ['Show History for Selection', 'Show History for File', 'History of c.txt'])

    def test_file_outside_the_repository(self):
        other = self.work / 'other.txt'
        other.write_text('x\n')
        script = self.work / 'commands.rsc'
        script.write_text('wait-git\ncmd git_file_history\nprint-toast\nprint-tabs\nquit\n')
        out = subprocess.run([str(EXE), str(self.repo), str(other), '--headless', '1400x860', '--script',
                              str(script)], env=self.env, capture_output=True, text=True, timeout=25,
                             check=True).stdout
        self.assertIn('This file is not in the repository', out)
        self.assertNotIn('History', out.splitlines()[-1])


if __name__ == '__main__':
    unittest.main()
