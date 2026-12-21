#!/usr/bin/env python3
"""The merge view (gitmerge.s): a conflicted file in three panes, current on the left, the result in
the middle, incoming on the right. Each conflict is accepted from a side, both, or reset; Apply
writes the result, and stages the file when no conflict is left."""
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()
CONFIG = ('[files]\nrestore_session = false\nrestore_project = false\n'
          '[updates]\ncheck = false\n[git]\nenabled = true\n'
          '[editor]\ncursor_blink = false\n'
          '[ui]\nagents_panel = false\nsidebar = false\n')


@unittest.skipIf(os.name == 'nt', 'the control socket is Unix only')
class MergeView(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-merge-', dir='/tmp')
        self.work = Path(self.tmp.name).resolve()
        self.project = self.work / 'project'
        self.project.mkdir()
        self.env = dict(os.environ, HOME=str(self.work), XDG_CONFIG_HOME=str(self.work / 'config'),
                        XDG_STATE_HOME=str(self.work / 'state'))
        self.config = self.work / 'config/flint/config'
        self.config.parent.mkdir(parents=True, exist_ok=True)
        self.config.write_text(CONFIG, encoding='utf-8')
        self.process = None
        self.client = None
        self.reader = None

    def tearDown(self):
        self.stop()
        self.tmp.cleanup()

    def git(self, *args, check=True):
        return subprocess.run(['git', '-C', str(self.project), '-c', 'user.name=t',
                               '-c', 'user.email=t@t', *args], check=check,
                              capture_output=True, text=True, env=self.env).stdout

    def conflict(self, style='merge'):
        """f.txt: ours and theirs change lines 2 and 9; theirs alone changes line 5"""
        self.git('init', '-q', '-b', 'main')
        self.git('config', 'merge.conflictStyle', style)
        lines = [f'l{i}' for i in range(1, 11)]
        path = self.project / 'f.txt'
        path.write_text('\n'.join(lines) + '\n', encoding='utf-8')
        self.git('add', '.')
        self.git('commit', '-q', '-m', 'base')
        self.git('checkout', '-q', '-b', 'feature')
        theirs = list(lines)
        theirs[1], theirs[4], theirs[8] = 'T2', 'T5', 'T9'
        path.write_text('\n'.join(theirs) + '\n', encoding='utf-8')
        self.git('commit', '-q', '-am', 'theirs')
        self.git('checkout', '-q', 'main')
        ours = list(lines)
        ours[1], ours[8] = 'O2', 'O9'
        path.write_text('\n'.join(ours) + '\n', encoding='utf-8')
        self.git('commit', '-q', '-am', 'ours')
        self.git('merge', '-q', 'feature', check=False)
        self.assertIn('<<<<<<<', path.read_text(encoding='utf-8'))

    def start(self):
        control = self.work / 'control'
        control.unlink(missing_ok=True)
        self.process = subprocess.Popen([str(EXE), str(self.project), '--headless', '1400x800',
                                         '--scale', '1', '--control', str(control)], env=self.env,
                                        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        self.client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.client.settimeout(15)
        deadline = time.monotonic() + 10
        while True:
            try:
                self.client.connect(str(control))
                break
            except (FileNotFoundError, ConnectionRefusedError):
                if self.process.poll() is not None or time.monotonic() > deadline:
                    self.fail('editor did not start')
                time.sleep(0.01)
        self.reader = self.client.makefile('r', encoding='utf-8')
        self.command('wait 100')
        self.command('wait-git')

    def stop(self):
        if self.process is not None:
            if self.process.poll() is None:
                self.process.terminate()
                self.process.wait(timeout=10)
            self.process.stderr.close()
            self.process = None
        if self.reader is not None:
            self.reader.close()
            self.reader = None
        if self.client is not None:
            self.client.close()
            self.client = None

    def command(self, line):
        self.client.sendall((line + '\n').encode('utf-8'))
        output = []
        while True:
            reply = self.reader.readline()
            if reply == 'ok\n':
                return ''.join(output)
            self.assertNotIn(reply, ('', 'error\n'), line)
            output.append(reply)

    def merge(self):
        """(head fields, rows) from print-merge"""
        lines = self.command('print-merge').splitlines()
        head = dict(p.split('=', 1) for p in lines[0].split()[1:] if '=' in p)
        return head, lines[1:]

    def test_conflicts_are_resolved_and_the_file_staged(self):
        self.conflict()
        self.start()
        self.command('merge-act show f.txt')
        self.assertEqual(self.command('print-tabs').strip(), 'tabs=*Merge: f.txt')
        head, rows = self.merge()
        self.assertEqual((head['path'], head['conflicts'], head['open']), ('f.txt', '2', '2'))
        self.assertIn('< O2 | !  | > T2', rows)
        self.assertIn('  T5 |   T5 |   T5', rows)    # git merged it already
        self.assertIn('  l1 |   l1 |   l1', rows)
        self.command('merge-act ours 0')
        head, rows = self.merge()
        self.assertEqual(head['open'], '1')
        self.assertIn('< O2 | < O2 | > T2', rows)
        self.command('merge-act theirs 1')
        head, rows = self.merge()
        self.assertEqual(head['open'], '0')
        self.assertIn('< O9 | > T9 | > T9', rows)
        self.command('merge-act apply')
        self.assertEqual((self.project / 'f.txt').read_text(encoding='utf-8'),
                         'l1\nO2\nl3\nl4\nT5\nl6\nl7\nl8\nT9\nl10\n')
        self.assertEqual(self.command('print-merge'), 'merge none\n')
        deadline = time.monotonic() + 10
        while self.git('ls-files', '-u') and time.monotonic() < deadline:
            time.sleep(0.1)
        self.assertEqual(self.git('ls-files', '-u'), '')
        self.assertIn('f.txt', self.git('diff', '--cached', '--name-only'))

    def test_both_and_reset_and_the_base_of_diff3(self):
        self.conflict('diff3')
        self.start()
        self.command('merge-act show f.txt')
        head, rows = self.merge()
        self.assertIn('< O2 | ! l2 | > T2', rows)
        self.command('merge-act both 0')
        rows = self.merge()[1]
        at = rows.index('< O2 | < O2 | > T2')
        self.assertEqual(rows[at + 1], '.  | > T2 | . ')
        self.command('merge-act reset 0')
        self.assertIn('< O2 | ! l2 | > T2', self.merge()[1])
        self.command('merge-act all-theirs')
        self.assertEqual(self.merge()[0]['open'], '0')
        self.command('merge-act all-ours')
        rows = self.merge()[1]
        self.assertIn('< O9 | < O9 | > T9', rows)

    def test_the_arrows_add_a_side_after_what_the_result_has(self):
        self.conflict()
        self.start()
        self.command('merge-act show f.txt')
        self.command('merge-act take-left 0')
        self.assertIn('< O2 | < O2 | > T2', self.merge()[1])
        self.command('merge-act take-right 0')
        rows = self.merge()[1]
        at = rows.index('< O2 | < O2 | > T2')
        self.assertEqual(rows[at + 1], '.  | > T2 | . ')
        self.command('merge-act take-right 1')
        self.command('merge-act take-left 1')
        rows = self.merge()[1]
        at = rows.index('< O9 | > T9 | > T9')
        self.assertEqual(rows[at + 1], '.  | < O9 | . ')
        self.command('merge-act take-left 1')     # it has that side: nothing changes
        self.assertEqual(self.merge()[1], rows)
        self.command('merge-act apply')
        self.assertEqual((self.project / 'f.txt').read_text(encoding='utf-8'),
                         'l1\nO2\nT2\nl3\nl4\nT5\nl6\nl7\nl8\nT9\nO9\nl10\n')

    def test_a_conflict_left_keeps_its_markers(self):
        self.conflict()
        self.start()
        self.command('merge-act show f.txt')
        self.command('merge-act theirs 0')
        self.command('merge-act apply')
        text = (self.project / 'f.txt').read_text(encoding='utf-8')
        self.assertTrue(text.startswith('l1\nT2\nl3\n'))
        self.assertEqual(text.count('<<<<<<<'), 1)
        self.assertIn('O9', text)
        head, rows = self.merge()
        self.assertEqual((head['conflicts'], head['open']), ('1', '1'))
        self.assertIn('  T2 |   T2 |   T2', rows)
        self.assertNotEqual(self.git('ls-files', '-u'), '')

    def test_next_and_previous_conflict(self):
        self.conflict()
        self.start()
        self.command('merge-act show f.txt')
        first = int(self.merge()[0]['top'])
        self.command('merge-act next')
        second = int(self.merge()[0]['top'])
        self.assertGreater(second, first)
        self.command('merge-act next')
        self.assertEqual(int(self.merge()[0]['top']), second)
        self.command('merge-act prev')
        self.assertEqual(int(self.merge()[0]['top']), first)

    def doc(self):
        return self.command('print-doc').split('\n<eod>')[0]

    def test_inline_conflicts_are_marked_and_resolved(self):
        self.conflict()
        self.start()
        self.command(f'open {self.project / "f.txt"}')
        self.assertEqual(self.command('print-conflicts').strip(), '.<o=t>......<o=t>..')
        self.command('conflict-act 1 2')         # incoming
        self.assertTrue(self.doc().startswith('l1\nT2\nl3\n'))
        marks = self.command('print-conflicts').strip()
        self.assertEqual(marks, '........<o=t>..')
        self.command(f'conflict-act {marks.index("<")} 3')     # both
        self.assertEqual(self.doc(), 'l1\nT2\nl3\nl4\nT5\nl6\nl7\nl8\nO9\nT9\nl10\n')
        self.assertEqual(self.command('print-conflicts').strip(), '............')
        self.command('cmd undo')
        self.assertEqual(self.command('print-conflicts').strip(), '........<o=t>..')

    def test_inline_merge_view_button(self):
        self.conflict('diff3')
        self.start()
        self.command(f'open {self.project / "f.txt"}')
        self.assertEqual(self.command('print-conflicts').strip(), '.<o|b=t>......<o|b=t>..')
        self.command('conflict-act 1 4')
        self.assertEqual(self.merge()[0]['path'], 'f.txt')

    def test_a_file_without_markers_is_not_shown(self):
        self.git('init', '-q')
        (self.project / 'g.txt').write_text('plain\n', encoding='utf-8')
        self.start()
        self.command('merge-act show g.txt')
        self.assertEqual(self.command('print-merge'), 'merge none\n')


if __name__ == '__main__':
    unittest.main()
