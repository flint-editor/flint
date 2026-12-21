#!/usr/bin/env python3
"""Regular expressions (rx.s) in Find (the bar's .* or alt+x) and in Find in Files and Replace in Files,
and Find in Files' field of files to exclude (a regular expression on their paths)."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()

A = 'alpha total1 one\nTotal22 total\nkeep  end\nfoo_bar foo\n'


class Regex(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-rx-')
        self.work = Path(self.tmp.name).resolve()
        self.proj = self.work / 'proj'
        (self.proj / 'sub').mkdir(parents=True)
        (self.proj / 'vendor').mkdir()
        (self.proj / 'a.txt').write_text(A, encoding='utf-8')
        (self.proj / 'sub/b.txt').write_text('x total7\n', encoding='utf-8')
        (self.proj / 'vendor/c.txt').write_text('total9\n', encoding='utf-8')
        (self.work / 'config/flint').mkdir(parents=True)
        self.env = dict(os.environ, HOME=self.work.as_posix(),
                        XDG_CONFIG_HOME=(self.work / 'config').as_posix(),
                        XDG_STATE_HOME=(self.work / 'state').as_posix())

    def tearDown(self):
        self.tmp.cleanup()

    def run_editor(self, actions, text=None):
        if text is not None:
            (self.proj / 'a.txt').write_text(text, encoding='utf-8')
        script = self.work / 'actions.rsc'
        script.write_text('\n'.join(['wait 100', 'open ' + (self.proj / 'a.txt').as_posix(), *actions, 'quit'])
                          + '\n', encoding='utf-8')
        result = subprocess.run([str(EXE), self.proj.as_posix(), '--headless', '1000x700', '--scale', '1',
                                 '--script', script.as_posix()], env=self.env, capture_output=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors='replace'))
        return result.stdout.decode('utf-8', errors='replace').splitlines()

    def found(self, pattern, text, times=1):
        """The (line, col, length) Find selects after typing the pattern with .* on and Enter `times` times."""
        out = self.run_editor(['key ctrl+f', 'key alt+x', 'type ' + pattern, 'key Escape', 'key ctrl+Home']
                              + ['cmd find_next', 'print-state'] * times, text)
        states = [l for l in out if l.startswith('tabs=')]
        sel = []
        for s in states:
            f = dict(p.split('=', 1) for p in s.split() if '=' in p)
            sel.append((int(f['line']), int(f['col']) - int(f['sel']), int(f['sel'])))
        return sel

    def test_find_matches_a_regular_expression(self):
        self.assertEqual(self.found(r'total\d+', A, 3), [(1, 7, 6), (2, 1, 7), (1, 7, 6)])
        self.assertEqual(self.found(r'^\w+\s', A, 4), [(1, 1, 6), (2, 1, 8), (3, 1, 5), (4, 1, 8)])

    def test_the_syntax(self):
        text = 'aaa cat dog cog\nx-12 y_3 [b] a.b\n'
        self.assertEqual(self.found(r'[cd]og', text, 2), [(1, 9, 3), (1, 13, 3)])
        self.assertEqual(self.found(r'\bc\w+$', text), [(1, 13, 3)])
        self.assertEqual(self.found(r'(ca|do)[tg]', text, 2), [(1, 5, 3), (1, 9, 3)])
        self.assertEqual(self.found(r'-\d+', text), [(2, 2, 3)])
        self.assertEqual(self.found(r'\[b\]', text), [(2, 10, 3)])
        self.assertEqual(self.found(r'a\.b', text), [(2, 14, 3)])
        self.assertEqual(self.found(r'[^a-z \n]+', text, 2), [(2, 2, 3), (2, 7, 2)])
        self.assertEqual(self.found(r'(a)+ c', text), [(1, 1, 5)])

    def test_find_in_files_with_a_regular_expression_and_files_left_out(self):
        out = self.run_editor(['key ctrl+shift+f', 'key alt+x', r'type tot[a-z]l\d', 'wait-grep', 'print-palette',
                               'key Tab', 'type vendor', 'wait-grep', 'print-palette'])
        lists = '\n'.join(out).split('field=')[1:]
        self.assertIn('total9', lists[0])
        self.assertIn('x total7', lists[0])
        self.assertNotIn('total9', lists[1])
        self.assertIn('Total22 total', lists[1])

    def test_the_exclusion_works_without_regular_expressions_too(self):
        out = self.run_editor(['key ctrl+shift+f', 'type total', 'key Tab', 'type ^(sub|vendor)/', 'wait-grep',
                               'print-palette'])
        self.assertEqual([l for l in out if l.startswith(('>', ' '))], ['> alpha total1 one', '  Total22 total'], out)

    def test_a_leading_star_is_left_out(self):
        (self.proj / 'sub/x_test.go').write_text('total3\n', encoding='utf-8')
        (self.proj / 'sub/testXgo').write_text('total4\n', encoding='utf-8')
        for exclude, left in (('*test.go', ['total3', 'total4']), ('.*test.go', ['total3', 'total4']),
                              (r'_test\.go$', ['total3'])):
            with self.subTest(exclude=exclude):
                out = self.run_editor(['key ctrl+shift+f', 'type total', 'key Tab', 'type ' + exclude, 'wait-grep',
                                       'print-palette'])
                shown = '\n'.join(out)
                for t in ('total3', 'total4'):
                    (self.assertNotIn if t in left else self.assertIn)(t, shown)

    def test_replace_in_files_with_a_regular_expression(self):
        self.run_editor(['key ctrl+shift+r', 'key alt+x', r'type total\d+', 'key Tab', 'type N', 'key Tab',
                         'type vendor', 'wait-grep', 'key ctrl+Return', 'wait 300'])
        self.assertEqual((self.proj / 'a.txt').read_text(), 'alpha N one\nN total\nkeep  end\nfoo_bar foo\n')
        self.assertEqual((self.proj / 'sub/b.txt').read_text(), 'x N\n')
        self.assertEqual((self.proj / 'vendor/c.txt').read_text(), 'total9\n')


if __name__ == '__main__':
    unittest.main()
