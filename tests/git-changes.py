#!/usr/bin/env python3
"""The changes tab (Git: Show All Changes, or a click on a file in source control): every changed
file of the work tree in one diff tab under its own header, or one file at a time, with source
control on the right. [git] diff_files keeps the choice; a folded file shows its header alone."""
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

BAR = 40    # the panel bar down the window's left side (panelbar.s): the body starts after it
# a diff tab's toolbar (diffsplit.s), at --scale 1 without the sidebar
UNIFIED_BUTTON = (BAR + 22, 94)
SPLIT_BUTTON = (BAR + 52, 94)


@unittest.skipIf(os.name == 'nt', 'the control socket is Unix only')
class ChangesTab(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-changes-', dir='/tmp')
        self.work = Path(self.tmp.name).resolve()
        self.project = self.work / 'project'
        self.project.mkdir()
        (self.project / 'a.txt').write_text('a1\na2\na3\n', encoding='utf-8')
        (self.project / 'b.txt').write_text('b1\nb2\nb3\n', encoding='utf-8')
        git = ['git', '-C', str(self.project), '-c', 'user.name=t', '-c', 'user.email=t@t']
        subprocess.run([*git, 'init', '-q'], check=True)
        subprocess.run([*git, 'add', '.'], check=True)
        subprocess.run([*git, 'commit', '-q', '-m', 'one'], check=True)
        (self.project / 'a.txt').write_text('a1\na2\na3\nmore\n', encoding='utf-8')
        (self.project / 'b.txt').write_text('b1\nB2\nb3\n', encoding='utf-8')
        (self.project / 'new.txt').write_text('n1\nn2\n', encoding='utf-8')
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

    def start(self, size='1400x800'):
        control = self.work / 'control'
        control.unlink(missing_ok=True)
        self.process = subprocess.Popen([str(EXE), str(self.project), '--headless', size,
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

    def changes(self):
        """(head fields, {path: fields}) from print-changes"""
        lines = self.command('print-changes').splitlines()
        head = dict(p.split('=', 1) for p in lines[0].split()[1:] if '=' in p)
        files = {}
        for line in lines[1:]:
            parts = line.split()
            fields = dict(p.split('=', 1) for p in parts if '=' in p)
            fields['counts'] = ' '.join(p for p in parts if p[0] in '+-')
            files[fields['file']] = fields
        return head, files

    def doc(self):
        text = self.command('print-doc')
        return text.split('<eod>')[0].splitlines()

    def show(self):
        self.command('cmd git_all_changes')
        self.command('wait-git')
        self.command('wait 50')
        self.command('wait-git')

    def test_all_files_one_after_another(self):
        self.start()
        self.show()
        self.assertEqual(self.command('print-tabs').strip(), 'tabs=*Changes')
        head, files = self.changes()
        self.assertEqual(head['mode'], 'all')
        self.assertEqual(head['busy'], '0')
        self.assertEqual(head['side'], '1')
        self.assertEqual(set(files), {'a.txt', 'b.txt', 'new.txt'})
        self.assertEqual(files['a.txt']['counts'], '+1 -0')
        self.assertEqual(files['b.txt']['counts'], '+1 -1')
        self.assertEqual(files['new.txt']['counts'], '+2 -0')
        doc = self.doc()
        for path, fields in files.items():
            self.assertEqual(doc[int(fields['line'])], path)
        self.assertIn('more', doc)
        self.assertIn('B2', doc)
        self.assertIn('n2', doc)

    def test_one_file_at_a_time_and_the_choice_is_kept(self):
        self.start()
        self.show()
        order = sorted(self.changes()[1].items(), key=lambda kv: int(kv[1]['line']))
        first, second = order[0][0], order[1][0]
        self.command('changes-act one')
        head, files = self.changes()
        self.assertEqual(head['mode'], 'one')
        self.assertEqual(head['sel'], first)
        shown = [p for p, f in files.items() if f['line'] != '-']
        self.assertEqual(shown, [first])
        self.assertEqual(self.doc()[0], first)
        self.command('changes-act next')
        head, files = self.changes()
        self.assertEqual(head['sel'], second)
        self.assertEqual(self.doc()[0], second)
        self.command('changes-act prev')
        self.assertEqual(self.changes()[0]['sel'], first)
        self.assertIn('diff_files = one', self.config.read_text(encoding='utf-8'))
        self.stop()
        self.start()
        self.show()
        self.assertEqual(self.changes()[0]['mode'], 'one')

    def test_a_folded_file_shows_its_header_alone(self):
        self.start()
        self.show()
        files = self.changes()[1]
        index = sorted(files, key=lambda p: int(files[p]['line'])).index('a.txt')
        self.command(f'changes-act fold {index}')
        head, files = self.changes()
        self.assertEqual(files['a.txt']['folded'], '1')
        self.assertEqual(head['sel'], 'a.txt')
        self.assertNotIn('more', self.doc())
        self.command(f'changes-act fold {index}')
        self.assertIn('more', self.doc())

    def test_the_list_follows_git(self):
        self.start()
        self.show()
        subprocess.run(['git', '-C', str(self.project), 'checkout', '-q', '--', 'b.txt'], check=True)
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            self.command('wait 100')
            self.command('wait-git')
            files = self.changes()[1]
            if 'b.txt' not in files:
                break
        self.assertEqual(set(files), {'a.txt', 'new.txt'})
        self.assertNotIn('B2', self.doc())

    def test_a_diff_tab_has_the_two_layouts_too(self):
        self.start()
        self.command(f'open {self.project / "b.txt"}')
        self.command('cmd git_changes')
        self.command('wait-git')
        self.command('wait 50')
        self.assertEqual(self.command('print-diff-split').strip(), 'unified')
        self.command('shot ' + os.environ.get('DIFFTAB_SHOT', os.devnull))
        self.command(f'click {SPLIT_BUTTON[0]} {SPLIT_BUTTON[1]}')
        self.command('wait 50')
        self.command('shot ' + os.environ.get('DIFFTAB_SHOT2', os.devnull))
        rows = self.command('print-diff-split').splitlines()
        self.assertIn('- b2 | + B2', rows)
        self.assertIn('  b1 |   b1', rows)
        self.assertIn('diff_layout = split', self.config.read_text(encoding='utf-8'))
        self.command(f'click {UNIFIED_BUTTON[0]} {UNIFIED_BUTTON[1]}')
        self.command('wait 50')
        self.assertEqual(self.command('print-diff-split').strip(), 'unified')
        self.assertIn('B2', self.doc())

    def test_side_by_side_pairs_deleted_and_added_lines(self):
        self.start()
        self.show()
        self.command('changes-act split')
        head, files = self.changes()
        self.assertEqual(head['layout'], 'split')
        rows = self.command('print-changes-split').splitlines()
        self.assertIn('- b2 | + B2', rows)
        self.assertIn('.  | + more', rows)
        self.assertIn('.  | + n1', rows)
        for path in ('a.txt', 'b.txt', 'new.txt'):
            self.assertEqual(rows[int(files[path]['row'])], f'F {path} | F {path}')
        self.assertIn('diff_layout = split', self.config.read_text(encoding='utf-8'))
        self.command('changes-act one')
        rows = self.command('print-changes-split').splitlines()
        self.assertEqual(sum(r.startswith('F ') for r in rows), 1)
        self.command('changes-act unified')
        self.assertEqual(self.changes()[0]['layout'], 'unified')

    def test_scrolling_selects_the_file_at_the_top_and_moves_both_sides(self):
        (self.project / 'a.txt').write_text(''.join(f'x{i}\n' for i in range(80)), encoding='utf-8')
        self.start()
        self.show()
        for layout, x in (('unified', BAR + 300), ('split', BAR + 200), ('split', BAR + 900)):
            self.command(f'changes-act {layout}')
            self.command('changes-act all')
            for _ in range(8):
                self.command(f'move {x} 400')
                self.command('scroll 300')
                self.command('wait 30')
            self.command('wait 100')
            head = self.changes()[0]
            self.assertGreater(int(head['top']), 80, (layout, x))
            self.assertNotEqual(head['sel'], 'a.txt', (layout, x))
            for _ in range(10):
                self.command(f'move {x} 400')
                self.command('scroll -300')
                self.command('wait 30')
            self.command('wait 100')
            head = self.changes()[0]
            self.assertEqual((head['top'], head['sel']), ('0', 'a.txt'), (layout, x))

    def git(self, *args):
        return subprocess.run(['git', '-C', str(self.project), *args], check=True,
                              capture_output=True, text=True).stdout

    def until(self, check, what, full=False):
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            self.command('wait 100')
            self.command('wait-git')
            head, files = self.changes()
            if check(files):
                return (head, files) if full else files
        self.fail(what)

    def two_hunks(self):
        """long.txt committed, then changed near its start and its end: two hunks"""
        lines = [f'l{i}\n' for i in range(30)]
        (self.project / 'long.txt').write_text(''.join(lines), encoding='utf-8')
        self.git('-c', 'user.name=t', '-c', 'user.email=t@t', 'add', 'long.txt')
        self.git('-c', 'user.name=t', '-c', 'user.email=t@t', 'commit', '-q', '-m', 'long')
        lines[1] = 'FIRST\n'
        lines[27] = 'LAST\n'
        (self.project / 'long.txt').write_text(''.join(lines), encoding='utf-8')

    def hunk_index(self, files, path, k):
        """the place among all hunk rows of path's k-th hunk"""
        order = sorted(files, key=lambda p: int(files[p]['line']))
        before = sum(len(files[p]['hunks']) for p in order[:order.index(path)])
        return before + k

    def test_a_hunk_is_staged_unstaged_and_restored(self):
        self.two_hunks()
        self.start()
        self.show()
        files = self.changes()[1]
        self.assertEqual(files['long.txt']['hunks'], 'UU')
        self.command(f'changes-act stage-hunk {self.hunk_index(files, "long.txt", 1)}')
        files = self.until(lambda f: f['long.txt']['hunks'] == 'US', 'the second hunk was not staged')
        staged = self.git('diff', '--cached', '--', 'long.txt')
        self.assertIn('+LAST', staged)
        self.assertNotIn('+FIRST', staged)
        self.command(f'changes-act unstage-hunk {self.hunk_index(files, "long.txt", 1)}')
        files = self.until(lambda f: f['long.txt']['hunks'] == 'UU', 'the hunk was not unstaged')
        self.assertEqual(self.git('diff', '--cached', '--', 'long.txt'), '')
        self.command(f'changes-act restore-hunk {self.hunk_index(files, "long.txt", 0)}')
        self.until(lambda f: f['long.txt']['hunks'] == 'U', 'the first hunk was not restored')
        text = (self.project / 'long.txt').read_text(encoding='utf-8')
        self.assertIn('l1\n', text)
        self.assertIn('LAST\n', text)

    def test_each_block_of_a_hunk_is_its_own(self):
        """two blocks two lines apart share a hunk: a line changed, then a line deleted"""
        lines = [f'l{i}\n' for i in range(12)]
        (self.project / 'near.txt').write_text(''.join(lines), encoding='utf-8')
        self.git('-c', 'user.name=t', '-c', 'user.email=t@t', 'add', 'near.txt')
        self.git('-c', 'user.name=t', '-c', 'user.email=t@t', 'commit', '-q', '-m', 'near')
        lines[4] = 'CHANGED\n'
        del lines[7]
        (self.project / 'near.txt').write_text(''.join(lines), encoding='utf-8')
        self.start()
        self.show()
        files = self.changes()[1]
        self.assertEqual(files['near.txt']['hunks'], 'UU')
        self.command(f'changes-act stage-hunk {self.hunk_index(files, "near.txt", 1)}')
        files = self.until(lambda f: f['near.txt']['hunks'] == 'US', 'the deletion was not staged')
        staged = self.git('diff', '--cached', '--', 'near.txt')
        self.assertIn('-l7', staged)
        self.assertNotIn('CHANGED', staged)
        self.command(f'changes-act unstage-hunk {self.hunk_index(files, "near.txt", 1)}')
        files = self.until(lambda f: f['near.txt']['hunks'] == 'UU', 'the deletion was not unstaged')
        self.command(f'changes-act restore-hunk {self.hunk_index(files, "near.txt", 0)}')
        self.until(lambda f: f['near.txt']['hunks'] == 'U', 'the change was not restored')
        text = (self.project / 'near.txt').read_text(encoding='utf-8')
        self.assertIn('l4\n', text)
        self.assertNotIn('l7\n', text)

    def test_staged_and_not_staged_are_shown_apart(self):
        """long.txt with its first change staged: the staged view has it alone, with unstage; the
        view of the changes not staged has the other, with restore and stage"""
        self.two_hunks()
        self.start()
        self.show()
        files = self.changes()[1]
        self.command(f'changes-act stage-hunk {self.hunk_index(files, "long.txt", 0)}')
        self.until(lambda f: f['long.txt']['hunks'] == 'SU', 'the first hunk was not staged')
        self.command('changes-act area 1')
        head, files = self.until(lambda f: 'long.txt' in f and len(f['long.txt']['hunks']) == 1,
                                 'the staged view did not come', full=True)
        self.assertEqual(head['area'], '1')
        self.assertNotIn('new.txt', files)          # untracked: not staged
        self.assertIn('FIRST', '\n'.join(self.doc()))
        self.assertNotIn('LAST', '\n'.join(self.doc()))
        self.command('changes-act unstage-hunk 0')
        self.until(lambda f: 'long.txt' not in f, 'the hunk was not unstaged')
        self.command('changes-act area 2')
        head, files = self.until(lambda f: 'long.txt' in f, 'the view of changes not staged did not come',
                                 full=True)
        self.assertEqual((head['area'], files['long.txt']['hunks']), ('2', 'UU'))
        self.assertIn('new.txt', files)

    def test_a_staged_hunk_is_restored_from_both(self):
        self.two_hunks()
        self.git('add', 'long.txt')
        self.start()
        self.show()
        files = self.changes()[1]
        self.assertEqual(files['long.txt']['hunks'], 'SS')
        self.command(f'changes-act restore-hunk {self.hunk_index(files, "long.txt", 0)}')
        self.until(lambda f: f['long.txt']['hunks'] == 'S', 'the staged hunk was not restored')
        self.assertNotIn('FIRST', self.git('diff', '--cached', '--', 'long.txt'))
        self.assertNotIn('FIRST', (self.project / 'long.txt').read_text(encoding='utf-8'))

    def test_files_are_staged_and_unstaged(self):
        self.start()
        self.show()
        files = self.changes()[1]
        order = sorted(files, key=lambda p: int(files[p]['line']))
        self.command(f'changes-act stage {order.index("new.txt")}')
        self.until(lambda f: 'new.txt' in self.git('diff', '--cached', '--name-only'), 'not staged')
        self.assertEqual(self.changes()[1]['new.txt']['hunks'], 'S')
        files = self.changes()[1]
        order = sorted(files, key=lambda p: int(files[p]['line']))
        self.command(f'changes-act unstage {order.index("new.txt")}')
        self.until(lambda f: self.git('diff', '--cached', '--name-only') == '', 'not unstaged')
        self.command('changes-act stage-all')
        self.until(lambda f: set(self.git('diff', '--cached', '--name-only').split())
                   == {'a.txt', 'b.txt', 'new.txt'}, 'not all staged')
        self.command('changes-act unstage-all')
        self.until(lambda f: self.git('diff', '--cached', '--name-only') == '', 'not all unstaged')

    def test_narrow_window_has_no_source_control_beside(self):
        self.start('500x600')
        self.show()
        self.assertEqual(self.changes()[0]['side'], '0')


if __name__ == '__main__':
    unittest.main()
