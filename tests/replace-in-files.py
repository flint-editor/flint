#!/usr/bin/env python3
"""Replace in Files (ctrl+shift+r): find in files with a second field for what the matches become;
ctrl+Enter replaces every match in the project's files as one multi-file edit, which Undo Last
Multi-File Edit takes back."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()

A = 'alpha total one\nTotal total\nkeep\n'
B = 'x\n  the total here\n'
C = 'nothing\n'


class Replace(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-rep-')
        self.work = Path(self.tmp.name).resolve()
        self.proj = self.work / 'proj'
        (self.proj / 'sub').mkdir(parents=True)
        (self.proj / 'a.txt').write_text(A, encoding='utf-8')
        (self.proj / 'sub/b.txt').write_text(B, encoding='utf-8')
        (self.proj / 'c.txt').write_text(C, encoding='utf-8')
        (self.work / 'config/flint').mkdir(parents=True)
        self.env = dict(os.environ, HOME=self.work.as_posix(),
                        XDG_CONFIG_HOME=(self.work / 'config').as_posix(),
                        XDG_STATE_HOME=(self.work / 'state').as_posix())

    def tearDown(self):
        self.tmp.cleanup()

    def run_editor(self, actions, files=('a.txt',)):
        opens = ['open ' + (self.proj / name).as_posix() for name in files]
        script = self.work / 'actions.rsc'
        script.write_text('\n'.join(['wait 100', *opens, *actions, 'quit']) + '\n', encoding='utf-8')
        result = subprocess.run([str(EXE), self.proj.as_posix(), '--headless', '1000x600', '--scale', '1',
                                 '--script', script.as_posix()], env=self.env, capture_output=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors='replace'))
        return result.stdout.decode('utf-8', errors='replace').splitlines()

    def texts(self):
        return [(self.proj / n).read_text(encoding='utf-8') for n in ('a.txt', 'sub/b.txt', 'c.txt')]

    def replace(self, find, to):
        return ['key ctrl+shift+r', 'type ' + find, 'key Tab', 'type ' + to, 'wait-grep', 'wait 100',
                'key ctrl+Return', 'wait 300']

    def test_ctrl_enter_replaces_every_match_in_every_file(self):
        out = self.run_editor(self.replace('total', 'sum') + ['print-toast', 'print-palette', 'print-state'])
        self.assertEqual(self.texts(), ['alpha sum one\nsum sum\nkeep\n', 'x\n  the sum here\n', C], out)
        self.assertIn('toast=Applied \'Replace "total" with "sum"\' to 2 files', out)
        self.assertIn('dirty=0', [l for l in out if l.startswith('tabs=')][-1])   # the open file was written too

    def test_a_capital_in_the_query_keeps_its_case(self):
        out = self.run_editor(self.replace('Total', 'Sum') + ['print-toast', 'print-state'])
        self.assertEqual(self.texts()[0], 'alpha total one\nSum total\nkeep\n')    # only an open file: written too
        self.assertIn('toast=Applied \'Replace "Total" with "Sum"\' to 1 file', out)
        self.assertIn('dirty=0', [l for l in out if l.startswith('tabs=')][-1])

    def test_the_replacement_may_be_empty_and_may_hold_the_query(self):
        self.run_editor(['key ctrl+shift+r', 'type total', 'wait-grep', 'key ctrl+Return', 'wait 300'])
        self.assertEqual(self.texts()[0], 'alpha  one\n \nkeep\n')
        self.run_editor(self.replace('keep', 'keep keep'))
        self.assertEqual(self.texts()[0], 'alpha  one\n \nkeep keep\n')

    def test_undo_last_multi_file_edit_takes_it_back(self):
        self.run_editor(self.replace('total', 'sum') + ['cmd undo_workspace_edit', 'wait 300'])
        self.assertEqual(self.texts(), [A, B, C])

    def test_no_match_changes_nothing(self):
        out = self.run_editor(self.replace('zebra', 'sum') + ['print-toast'])
        self.assertEqual(self.texts(), [A, B, C])
        self.assertIn('toast=Replace in Files: no matches', out)

    def test_a_file_with_unsaved_changes_stops_it(self):
        out = self.run_editor(['type zz'] + self.replace('total', 'sum') + ['print-toast'])
        self.assertEqual(self.texts(), [A, B, C], out)
        self.assertIn('toast=A document changed since the edit was made: nothing changed', out)

    def test_find_in_files_has_no_replacement_tab_goes_to_the_files_left_out(self):
        out = self.run_editor(['key ctrl+shift+f', 'type total', 'key Tab', 'type b.txt', 'wait-grep', 'print-palette'])
        self.assertIn('field=total', out)
        self.assertEqual([l for l in out if l.startswith(('>', ' '))], ['> alpha total one', '  Total total'], out)


if __name__ == '__main__':
    unittest.main()
