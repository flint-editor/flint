#!/usr/bin/env python3
"""The source control contract (docs/extensions/v1.1.md, features git-data, commit-message, quickdiff
and scm), driven headlessly with the scripted fake extension tests/ext/scmfake.py in a real git
repository: Git data through flint under [needs] git = read and the trust pause, commit-message
providers beside the built-in ones, quick-diff bases for the gutter, and a second VCS provider tab."""
import json
import re
import os
from pathlib import Path
import shutil
import subprocess
import sys
import unittest
import urllib.parse

host = __import__('ext-host')
ROOT = host.ROOT
FAKE = ROOT / 'tests/ext/scmfake.py'
ZERO = '0' * 40
BAR = 40    # the panel bar down the window's left side (panelbar.s): the body starts after it
MID = BAR // 2    # Settings' column is centred in the body, so it moves by half the bar


def parse_blame(body):
    """a git-blame body: ({sha: (author, mail, summary)}, [(sha, l1, l2, orig)])"""
    data = body.encode()
    end = data.index(b'\n')
    nc, nr = map(int, data[:end].split())
    pos, commits, runs = end + 1, {}, []
    for _ in range(nc):
        end = data.index(b'\n', pos)
        sha, time, al, ml, sl = data[pos:end].decode().split(' ')
        pos = end + 1
        fields = []
        for n in (int(al), int(ml), int(sl)):
            fields.append(data[pos:pos + n].decode())
            pos += n
        commits[sha] = tuple(fields)
    for _ in range(nr):
        end = data.index(b'\n', pos)
        runs.append(tuple(data[pos:end].decode().split(' ')))
        pos = end + 1
    assert pos == len(data), (pos, len(data))
    return commits, runs


class Base(unittest.TestCase):
    # the host tests' isolated run without their test methods
    run_editor = host.Host.run_editor
    tearDown = host.Host.tearDown

    def setUp(self):
        host.Host.setUp(self)
        self.env['GIT_CONFIG_NOSYSTEM'] = '1'
        config = self.work / 'config/flint/config'
        config.write_text(config.read_text().replace('[git]\nenabled = false\n', '[git]\nenabled = true\n'))
        self.git('init', '-q', '-b', 'main')
        self.git('config', 'user.name', 'Ada')
        self.git('config', 'user.email', 'ada@example.invalid')
        self.git('add', '-A')
        self.git('commit', '-qm', 'First')
        (self.proj / 'a.txt').write_text('hello world\nsecond line\nthird line\n', encoding='utf-8')
        self.git('commit', '-qam', 'Third line')

    def git(self, *args, cwd=None):
        return subprocess.run(['git', '-C', str(cwd or self.proj), *args], env=self.env, check=True,
                              capture_output=True).stdout.decode()

    def lib_repo(self):
        """a second workspace folder with a repository of its own (resources group)"""
        lib = self.work / 'lib'
        lib.mkdir()
        (lib / 'x.txt').write_text('x\n', encoding='utf-8')
        (lib / 'x.go').write_text('package x\n', encoding='utf-8')
        self.git('init', '-q', '-b', 'main', cwd=lib)
        self.git('add', '-A', cwd=lib)
        self.git('-c', 'user.name=Ada', '-c', 'user.email=ada@example.invalid', 'commit', '-qm', 'One', cwd=lib)
        return lib

    def ext(self, name='fake', needs='git = read\ndocuments = read', hello='hello 1 git-data',
            commands=None, answers=None, events=None, ini='', folder='exts'):
        root = self.work / folder
        dst = root / 'flint-tests' / name
        dst.mkdir(parents=True, exist_ok=True)
        cmds = ''.join(f'{c} = {c.title()}\n' for c in (commands or {}))
        (dst / 'extension.ini').write_text(
            f'name = {name}\nowner = flint-tests\ntitle = {name.title()}\nversion = 1\nprotocol = 1\n'
            f'runtime = python3\nrun = scmfake.py\non = command\n{ini}\n[commands]\n{cmds}'
            f'[needs]\n{needs}\n', encoding='utf-8')
        shutil.copy(FAKE, dst / 'scmfake.py')
        (dst / 'script.json').write_text(json.dumps({
            'hello': hello, 'commands': commands or {}, 'answers': answers or {}, 'events': events or {}}))
        return root

    def fake_log(self, name='fake'):
        path = self.work / f'state/flint/extensions/flint-tests--{name}/log.txt'
        return path.read_text(encoding='utf-8').splitlines() if path.exists() else []

    def replies(self, name='fake'):
        """(reply line, body or None) for each ok/error the fake received"""
        log, out = self.fake_log(name), []
        for i, line in enumerate(log):
            if line.startswith('< ok ') or line.startswith('< error '):
                body = None
                if i + 1 < len(log) and log[i + 1].startswith('| '):
                    body = eval(log[i + 1][2:])
                out.append((line[2:], body))
        return out

    def run_cmd(self, cmd, actions=(), name='fake', **kw):
        return self.run_editor([f'cmd {name}.{cmd}', f'wait-ext {name} running', 'wait 300', 'wait-git',
                                'wait 300', *actions], drop_waits=True, **kw)



class GitData(Base):
    """C1: Git data through flint"""

    def test_repo_and_status_answer_from_flints_status(self):
        (self.proj / 'a.txt').write_text('changed\n', encoding='utf-8')
        (self.proj / 'new file.txt').write_text('x\n', encoding='utf-8')
        exts = self.ext(commands={'go': [['git-repo', None], ['git-status', None]]})
        self.run_cmd('go', exts=exts)
        (repo, rbody), (status, sbody) = self.replies()
        head, rest = rbody.split('\n', 1)
        rl, bl, ul, kind, ahead, behind, state = head.split(' ')
        self.assertEqual((kind, ahead, behind, state), ('branch', '0', '0', 'dirty'))
        self.assertEqual(rest, self.proj.as_posix() + 'main')
        self.assertEqual((int(rl), int(bl), int(ul)), (len(self.proj.as_posix()), 4, 0))
        self.assertEqual(sbody, '2\n.M 5\na.txt?? 12\nnew file.txt')

    def test_blame_covers_unsaved_text(self):
        exts = self.ext(commands={'go': [['git-blame $DOC', None]]})
        self.run_editor(['key ctrl+End', 'key Up', 'key End', 'type  (edited)', 'cmd fake.go',
                         'wait-ext fake running', 'wait 300', 'wait-git', 'wait 300'], exts=exts)
        [(reply, body)] = self.replies()
        self.assertTrue(reply.startswith('ok 1 '), reply)
        self.assertEqual(int(reply.split()[2]), len(body.encode()))
        commits, runs = parse_blame(body)
        first = self.git('rev-parse', 'HEAD~1').strip()
        second = self.git('rev-parse', 'HEAD').strip()
        self.assertEqual(commits[first], ('Ada', 'ada@example.invalid', 'First'))
        self.assertNotIn(second, commits)       # its only line is edited and not saved
        self.assertIn(ZERO, commits)
        self.assertEqual(runs, [(first, '1', '2', '1'), (ZERO, '3', '3', '3')])

    def test_blame_of_a_long_document_is_fed_as_git_reads_it(self):
        # 200 KB: more than a pipe holds, so flint writes it as git takes it
        text = ''.join(f'line {i:06d} of a long file with some words to make it longer\n' for i in range(3000))
        (self.proj / 'big.txt').write_text(text, encoding='utf-8')
        self.git('add', 'big.txt')
        self.git('commit', '-qm', 'Big')
        exts = self.ext(commands={'go': [['git-blame $DOC', None]]})
        self.run_editor(['key ctrl+End', 'key Up', 'type edited ', 'cmd fake.go', 'wait-ext fake running',
                         'wait 300', 'wait-git', 'wait 300'], exts=exts, files=('big.txt',))
        [(reply, body)] = self.replies()
        commits, runs = parse_blame(body)
        big = self.git('rev-parse', 'HEAD').strip()
        self.assertEqual(runs, [(big, '1', '2999', '1'), (ZERO, '3000', '3000', '3000')])

    def test_blame_of_a_crlf_file_compares_its_line_ends(self):
        (self.proj / 'w.txt').write_bytes(b'one\r\ntwo\r\nthree\r\n')
        self.git('add', 'w.txt')
        self.git('commit', '-qm', 'Windows')
        exts = self.ext(commands={'go': [['git-blame $DOC', None]]})
        self.run_editor(['cmd fake.go', 'wait-ext fake running', 'wait 300', 'wait-git', 'wait 300'],
                        exts=exts, files=('w.txt',))
        commits, runs = parse_blame(self.replies()[0][1])
        self.assertEqual(runs, [(self.git('rev-parse', 'HEAD').strip(), '1', '3', '1')])

    def test_show_over_four_megabytes_is_toobig(self):
        (self.proj / 'huge.bin').write_bytes(b'x' * (4 * 1024 * 1024 + 1))
        self.git('add', 'huge.bin')
        self.git('commit', '-qm', 'Huge')
        exts = self.ext(commands={'go': [['git-show HEAD 8', 'huge.bin'], ['git-repo', None]]})
        self.run_cmd('go', exts=exts)
        got = self.replies()
        self.assertTrue(got[0][0].startswith('error 1 toobig'), got)
        self.assertTrue(got[1][0].startswith('ok 2 '), got)

    def test_the_longest_revision_and_path_together(self):
        # review: REV (200 bytes) and PATH (4095) together once overran the copy of REV:PATH
        rev, path = 'a' * 200, 'd/' * 2046 + 'abc'
        exts = self.ext(commands={'go': [[f'git-show {rev} {len(path)}', path], ['git-repo', None]]})
        self.run_cmd('go', exts=exts)
        got = self.replies()
        self.assertTrue(got[0][0].startswith('error 1 nofile'), got)
        self.assertTrue(got[1][0].startswith('ok 2 '), got)
        self.assertEqual(got[1][1].split('\n', 1)[1], self.proj.as_posix() + 'main')

    def test_a_plain_ok_carries_no_old_body(self):
        # review: git-diff-open's "ok ID" once came with the body of the git-show before it
        exts = self.ext(commands={'go': [['git-show HEAD 5', 'a.txt'], ['git-diff-open HEAD~1 HEAD 5', 'a.txt'],
                                         ['git-repo', None]]})
        self.run_cmd('go', exts=exts)
        log = self.fake_log()
        i, j = log.index('< ok 2'), [k for k, l in enumerate(log) if l.startswith('< ok 3 ')][0]
        self.assertTrue(all(l.startswith('< 0 ') for l in log[i + 1:j]), log[i:j + 1])

    def test_ahead_alone_changes_the_signature(self):
        # review: the ahead count was dropped from what decides "0 git changed"
        sigs = []
        self.git('branch', '-f', 'up', 'HEAD~1')
        self.git('branch', '--set-upstream-to=up')
        for ahead in (1, 2):
            out = self.run_editor(['wait-git', 'wait 200', 'print-git', 'print-git-data'], drop_waits=True)
            self.assertIn(f'ahead={ahead}', out[0])
            sigs.append([l for l in out if l.startswith('git-data sig=')][0])
            self.git('commit', '-q', '--allow-empty', '-m', 'Empty')     # the status stays clean
        self.assertNotEqual(sigs[0], sigs[1])

    def test_a_stopped_extension_gets_no_old_answers(self):
        exts = self.ext(commands={'go': [['git-log 1000 0 0 0', None]]})
        out = self.run_editor(['cmd fake.go', 'wait-ext fake running', 'ext-set fake stop', 'wait 300',
                               'wait-git', 'print-git-data'], exts=exts, drop_waits=True)
        self.assertIn('git-data pending=0', out)

    def test_log_of_a_file_of_lines_and_of_the_history(self):
        path = (self.proj / 'a.txt').as_posix()
        exts = self.ext(commands={'go': [['git-log 10 0 0 5', 'a.txt'], [f'git-log 10 3 3 {len(path)}', path],
                                         ['git-log 1 0 0 0', None]]})
        self.run_cmd('go', exts=exts)
        (_, whole), (_, lines), (_, history) = self.replies()
        second, first = self.git('log', '--format=%H').split()
        stamp = self.git('log', '-1', '--format=%at').strip()
        self.assertEqual(whole, f'2\n{second} {first} {stamp} 3 10\nAdaThird line'
                                f'{first} - {self.git("log", "-1", "--format=%at", first).strip()} 3 5\nAdaFirst')
        self.assertEqual(lines.split('\n')[0], '1')
        self.assertTrue(lines.split('\n')[1].startswith(second + ' '))
        self.assertEqual(history.split('\n')[0], '1')

    def test_show_gives_a_file_at_a_revision(self):
        exts = self.ext(commands={'go': [['git-show HEAD~1 5', 'a.txt'], ['git-show nope 5', 'a.txt'],
                                         ['git-show -x 5', 'a.txt'], ['git-show HEAD 8', '../x.txt'],
                                         ['git-show HEAD 9', '/etc/hosts']]})
        self.run_cmd('go', exts=exts)
        got = self.replies()
        self.assertEqual(got[0], ('ok 1 24', 'hello world\nsecond line\n'))
        self.assertTrue(got[1][0].startswith('error 2 nofile'), got)
        self.assertTrue(got[2][0].startswith('error 3 syntax'), got)
        self.assertTrue(got[3][0].startswith('error 4 nofile'), got)
        self.assertTrue(got[4][0].startswith('error 5 nofile'), got)

    def test_diff_open_shows_two_revisions_in_flints_diff_view(self):
        exts = self.ext(commands={'go': [['git-diff-open HEAD~1 HEAD 5', 'a.txt']],
                                  'wt': [['git-diff-open HEAD~1 - 5', 'a.txt']]})
        first = self.git('rev-parse', '--short=7', 'HEAD~1').strip()
        second = self.git('rev-parse', '--short=7', 'HEAD').strip()
        out = self.run_cmd('go', ['print-tabs', 'print-doc', 'cmd fake.wt', 'wait 300', 'wait-git',
                                  'print-tabs'], exts=exts)
        self.assertIn(f'a.txt (HEAD~1..HEAD)', out[0])
        self.assertIn('@@ -1,2 +1,3 @@', out)
        self.assertIn('third line', out)
        self.assertIn('a.txt (HEAD~1..changes)', out[-1])
        self.assertEqual(self.replies()[0], ('ok 1', None))

    def test_without_the_feature_or_the_capability(self):
        exts = self.ext(hello='hello 1', commands={'go': [['git-repo', None]]})
        self.run_cmd('go', exts=exts)
        self.assertEqual(self.replies(), [('error 1 unknown no such request', None)])
        exts = self.ext(needs='documents = read', commands={'go': [['git-repo', None]]}, folder='noneeds')
        self.run_cmd('go', exts=exts)
        self.assertEqual(self.replies()[-1], ('error 1 needs git=read', None))

    def test_features_are_agreed(self):
        exts = self.ext(hello='hello 1 git-data nonsense', commands={'go': []})
        self.run_cmd('go', exts=exts)
        self.assertIn('< 0 features git-data', self.fake_log())

    def test_outside_a_repository(self):
        shutil.rmtree(self.proj / '.git')
        exts = self.ext(commands={'go': [['git-repo', None]]})
        self.run_cmd('go', exts=exts)
        self.assertEqual(self.replies(), [('error 1 nofile not in a Git repository', None)])

    def test_git_changed_after_a_save_and_a_commit(self):
        exts = self.ext(commands={'go': []})
        self.run_editor(['cmd fake.go', 'wait-ext fake running', 'wait 300', 'wait-git', 'wait 200',
                         'type x', 'key ctrl+s', 'wait 300', 'wait-git', 'wait 300'], exts=exts)
        log = self.fake_log()
        n = log.count('< 0 git changed')
        self.assertGreaterEqual(n, 1, log)
        # a commit made elsewhere while flint runs moves HEAD
        later = subprocess.Popen(['sh', '-c', 'sleep 2; git commit -qam More'], cwd=self.proj, env=self.env)
        self.run_editor(['cmd fake.go', 'wait-ext fake running', 'wait 3500', 'wait-git', 'wait 300'],
                        exts=exts)
        later.wait()
        self.assertGreaterEqual(self.fake_log().count('< 0 git changed'), n + 1)

    @unittest.skipIf(os.name == 'nt', 'flint:// links open folders on Linux and macOS here')
    def test_trust_pause_refuses_git_data(self):
        exts = self.ext(commands={'go': [['git-repo', None], ['git-blame $DOC', None]]})
        link = 'flint://file' + urllib.parse.quote(self.proj.as_posix())
        script = self.work / 'actions.rsc'
        script.write_text('\n'.join(['wait 100', 'open ' + (self.proj / 'a.txt').as_posix(), 'cmd fake.go',
                                     'wait-ext fake running', 'wait 500', 'print-git', 'quit']) + '\n')
        result = subprocess.run([str(host.EXE), link, '--headless', '1000x600', '--scale', '1',
                                 '--extensions', str(exts), '--script', str(script)], env=self.env,
                                capture_output=True, timeout=60, cwd=self.work)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('git paused', result.stdout.decode())
        self.assertEqual([r for r, _ in self.replies()], ['error 1 refused git is paused in this folder',
                                                          'error 2 refused git is paused in this folder'])

    def test_another_folders_repository_answers(self):
        """the project's folder has no repository; the shown one is another workspace folder's"""
        shutil.rmtree(self.proj / '.git')
        lib = self.lib_repo()
        exts = self.ext(commands={'go': [['git-repo', None]]})
        self.run_editor([f'folder-add {lib.as_posix()}', f'open {lib.as_posix()}/x.txt', 'wait 100', 'wait-git',
                         'cmd fake.go', 'wait-ext fake running', 'wait 300', 'wait-git', 'wait 300'],
                        exts=exts, drop_waits=True)
        [(reply, body)] = self.replies()
        self.assertTrue(reply.startswith('ok 1 '), reply)
        self.assertIn(lib.as_posix() + 'main', body)


def notes_request(rev1, rev2, path, notes):
    """a diff-notes request: [line, body] for the fake; notes are (side, line, state, key, text)"""
    body = path.encode()
    for side, line, state, key, text in notes:
        body += f'{side} {line} {state} {len(key.encode())} {len(text.encode())}\n'.encode() + key.encode() + text.encode()
    return [f'diff-notes {rev1} {rev2} {len(path.encode())} {len(notes)} {len(body)}', body.decode()]


class DiffNotes(Base):
    """diff-notes (flint-personal, diffnotes.s): an extension's notes on lines of the diff view git-diff-open made,
    their clicks, and comments asked on its lines (Alt+C, the + on a hovered line)"""
    NOTES = [('new', 3, 'open', 't1', 'rl: is this intended?'), ('old', 1, 'resolved', 't2', 'mk: done')]

    def exts(self, notes=None, hello='hello 1 git-data diff-notes', folder='exts'):
        notes = self.NOTES if notes is None else notes
        return self.ext(hello=hello, folder=folder, commands={
            'go': [['git-diff-open HEAD~1 HEAD 5', 'a.txt'], notes_request('HEAD~1', 'HEAD', 'a.txt', notes)],
            'plain': [['git-diff-open HEAD~1 HEAD 5', 'a.txt']],
            'clear': [notes_request('HEAD~1', 'HEAD', 'a.txt', [])]})

    def noted(self, out, name='unified'):
        """print-diff-notes' rows of a document: {key: (doc line, rest, text box centre, dot centre)}"""
        rows = {}
        for line in out:
            m = re.match(rf'{name} (\d+) (old=\d+ new=\d+ \w+) (\S+) (.*?)(?: at (\d+) (\d+) (\d+) (\d+) dot (\d+) (\d+) (\d+) (\d+))?$', line)
            if m:
                g = m.groups()
                at = dot = None
                if g[4]:
                    x, y, w, h, px, py, pw, ph = map(int, g[4:])
                    at, dot = (x + w // 2, y + h // 2), (px + pw // 2, py + ph // 2)
                rows[g[2]] = (int(g[0]), g[1] + ' ' + g[3], at, dot)
        return rows

    def test_notes_are_mapped_and_drawn_on_their_lines(self):
        out = self.run_cmd('go', ['wait 200', 'print-diff-notes'], exts=self.exts())
        self.assertIn('diff HEAD~1 HEAD a.txt 2', out)
        rows = self.noted(out)
        self.assertEqual(rows['t1'][1], 'old=0 new=3 open rl: is this intended?')
        self.assertEqual(rows['t2'][1], 'old=1 new=1 resolved mk: done')
        self.assertIsNotNone(rows['t1'][2], 'drawn')
        self.assertEqual(self.replies()[1], ('ok 2', None))

    def test_a_click_on_a_note_tells_its_extension(self):
        out = self.run_cmd('go', ['wait 200', 'print-diff-notes'], exts=self.exts())
        x, y = self.noted(out)['t1'][2]
        px, py = self.noted(out)['t2'][3]
        self.run_cmd('go', ['wait 200', f'move {x} {y}', 'wait 50', f'click {x} {y}', 'wait 200',
                            f'move {px} {py}', 'wait 50', f'click {px} {py}', 'wait 300'], exts=self.exts())
        log = self.fake_log()
        self.assertIn('< 0 diff-note t1', log)          # its text
        self.assertIn('< 0 diff-note t2', log)          # its dot
        self.assertFalse([l for l in log if 'diff-comment' in l])

    def test_alt_c_on_a_registered_diff_asks_its_extension(self):
        out = self.run_cmd('go', ['wait 200', 'print-diff-notes'], exts=self.exts())
        line = self.noted(out)['t1'][0]
        keys = ['key Down'] * (line - 1)
        self.run_cmd('go', ['wait 200', *keys, 'cmd agents_comment', 'wait 300'], exts=self.exts())
        log = self.fake_log()
        self.assertIn('< 0 diff-comment HEAD~1 HEAD new 3 3 a.txt', log)

    def test_the_plus_on_a_hovered_line_asks_for_a_comment(self):
        out = self.run_cmd('go', ['wait 200', 'print-diff-notes'], exts=self.exts())
        m = [l for l in out if ' t2 ' in l][0].split()
        px, py, ph = map(int, (m[-4], m[-3], m[-1]))
        y = py + int(m[-1]) + 4      # the line under t2's ("second line", 2 on both sides): no notes
        self.run_cmd('go', ['wait 200', f'move {px + ph // 2} {y + ph // 2}', 'wait 50',
                            f'click {px + ph // 2} {y + ph // 2}', 'wait 300'], exts=self.exts())
        self.assertIn('< 0 diff-comment HEAD~1 HEAD new 2 2 a.txt', self.fake_log())

    COMPOSE = 'hello 1 git-data diff-notes diff-compose'

    def plus_at(self):
        """the centre of the + of the line under t2's ("second line", 2 on both sides)"""
        out = self.run_cmd('go', ['wait 200', 'print-diff-notes'], exts=self.exts(hello=self.COMPOSE))
        m = [l for l in out if ' t2 ' in l][0].split()
        px, py, ph = map(int, (m[-4], m[-3], m[-1]))
        row = [l for l in out if ' t1 ' in l][0].split()
        lh = int(row[-6])            # t1's text box height: a row
        return px + ph // 2, py + ph // 2 + lh

    def box(self, out):
        """print-diff-notes' line of the comment box: (line, rows, x, y, w, h, text bytes) or None"""
        for line in out:
            m = re.match(r'box (\d+) (\d+) at (\d+) (\d+) (\d+) (\d+) text (\d+)$', line)
            if m:
                return tuple(map(int, m.groups()))
        return None

    def test_the_plus_opens_a_box_under_the_line_and_its_text_is_sent(self):
        x, y = self.plus_at()
        out = self.run_cmd('go', ['wait 200', f'move {x} {y}', 'wait 50', f'click {x} {y}', 'wait 200',
                                  'type why 5?', 'wait 100', 'print-diff-notes', 'key ctrl+Return', 'wait 300',
                                  'print-diff-notes', 'echo end'], exts=self.exts(hello=self.COMPOSE))
        cut = out.index('end') if 'end' in out else len(out)
        boxes = [l for l in out[:cut] if l.startswith('box ')]
        self.assertEqual(len(boxes), 1, out)                # open while written, gone once sent
        line, rows, bx, by, bw, bh, n = self.box(out)
        self.assertEqual(n, len('why 5?'))
        self.assertGreater(by, y)                           # under the line asked
        self.assertGreaterEqual(rows, 4)
        log = self.fake_log()
        self.assertIn('< 0 diff-comment-text HEAD~1 HEAD new 2 2 review d2h5IDU/ a.txt', log)
        self.assertFalse([l for l in log if l.startswith('< 0 diff-comment ')])

    def test_the_boxs_buttons_send_or_cancel(self):
        x, y = self.plus_at()
        out = self.run_cmd('go', ['wait 200', f'move {x} {y}', 'wait 50', f'click {x} {y}', 'wait 200',
                                  'type x', 'wait 100', 'print-diff-notes'], exts=self.exts(hello=self.COMPOSE))
        line, rows, bx, by, bw, bh, n = self.box(out)
        # the buttons sit at the box's bottom right: Add to review rightmost, Add single comment left of it
        ry = by + bh - 20
        self.run_cmd('go', ['wait 200', f'move {x} {y}', 'wait 50', f'click {x} {y}', 'wait 200', 'type x', 'wait 100',
                            f'move {bx + bw - 160} {ry}', 'wait 50', f'click {bx + bw - 160} {ry}', 'wait 300'],
                     exts=self.exts(hello=self.COMPOSE))
        self.assertIn('< 0 diff-comment-text HEAD~1 HEAD new 2 2 single eA== a.txt', self.fake_log())
        out = self.run_cmd('go', ['wait 200', f'move {x} {y}', 'wait 50', f'click {x} {y}', 'wait 200', 'type x',
                                  'key Escape', 'wait 200', 'print-diff-notes'], exts=self.exts(hello=self.COMPOSE))
        self.assertIsNone(self.box(out))
        self.assertEqual(len([l for l in self.fake_log() if 'diff-comment' in l]), 1)    # the single one above

    def test_alt_c_opens_the_box_and_a_blank_one_sends_nothing(self):
        out = self.run_cmd('go', ['wait 200', 'key Down', 'key Down', 'cmd agents_comment', 'wait 200',
                                  'key ctrl+Return', 'wait 200', 'print-diff-notes'], exts=self.exts(hello=self.COMPOSE))
        self.assertIsNotNone(self.box(out))                 # still open: nothing to send
        self.assertFalse([l for l in self.fake_log() if 'diff-comment' in l])

    def test_side_by_side_maps_each_side(self):
        config = self.work / 'config/flint/config'
        config.write_text(config.read_text().replace('[git]\nenabled = true\n', '[git]\nenabled = true\ndiff_layout = split\n'))
        out = self.run_cmd('go', ['wait 200', 'print-diff-split', 'print-diff-notes'], exts=self.exts())
        self.assertEqual(self.noted(out, 'right')['t1'][1], 'old=0 new=3 open rl: is this intended?')
        self.assertEqual(self.noted(out, 'left')['t2'][1], 'old=1 new=0 resolved mk: done')
        x, y = self.noted(out, 'right')['t1'][2]
        self.run_cmd('go', ['wait 200', f'click {x - 200} {y}', 'wait 100', 'cmd agents_comment', 'wait 300'],
                     exts=self.exts())
        self.assertIn('< 0 diff-comment HEAD~1 HEAD new 3 3 a.txt', self.fake_log())

    def test_a_path_with_spaces_runs_to_the_lines_end(self):
        (self.proj / 'my notes.txt').write_text('one\n', encoding='utf-8')
        self.git('add', '-A')
        self.git('commit', '-qm', 'Notes')
        (self.proj / 'my notes.txt').write_text('one\ntwo\n', encoding='utf-8')
        self.git('commit', '-qam', 'Two')
        exts = self.ext(hello='hello 1 git-data diff-notes', commands={'go': [
            ['git-diff-open HEAD~1 HEAD 12', 'my notes.txt'], notes_request('HEAD~1', 'HEAD', 'my notes.txt', [])]})
        self.run_cmd('go', ['wait 200', 'key Down', 'key Down', 'cmd agents_comment', 'wait 300'], exts=exts)
        self.assertIn('< 0 diff-comment HEAD~1 HEAD new 2 2 my notes.txt', self.fake_log())

    def test_an_unregistered_diff_keeps_the_agents_comment(self):
        self.run_cmd('plain', ['wait 200', 'key Down', 'key Down', 'cmd agents_comment', 'wait 300'], exts=self.exts())
        self.assertFalse([l for l in self.fake_log() if 'diff-comment' in l])

    def test_clearing_keeps_the_diff_registered_and_a_stop_drops_it(self):
        out = self.run_cmd('go', ['wait 200', 'cmd fake.clear', 'wait 300', 'print-diff-notes',
                                  'ext-set fake stop', 'wait 300', 'print-diff-notes', 'echo end'], exts=self.exts())
        self.assertIn('diff HEAD~1 HEAD a.txt 0', out)
        self.assertEqual(out.count('diff HEAD~1 HEAD a.txt 0'), 1, out)
        self.assertFalse(self.noted(out))

    def test_bad_requests(self):
        def req(n, recs):
            body = 'a.txt' + recs
            return [f'diff-notes HEAD~1 HEAD 5 {n} {len(body)}', body]
        good = req(1, 'new 1 open 1 0\nk')
        exts = self.ext(hello='hello 1 git-data diff-notes', commands={'go': [   # three refusals in a row stop it
            req(1, 'old 0 open 1 0\nk'), good, req(2, 'new 1 open 1 0\nk'), good,
            req(1, 'new 1 shut 1 0\nk'), good, req(1, 'new 1 open 2 0\nk k'), good]})
        self.run_cmd('go', ['wait 1000'], exts=exts)
        got = [r[0] for r in self.replies()]
        self.assertEqual(len(got), 8, got)
        for i, g in enumerate(got):
            self.assertTrue(g.startswith(f'error {i + 1} syntax') if i % 2 == 0 else g == f'ok {i + 1}', got)
        exts = self.ext(hello='hello 1 git-data', folder='nofeat', commands={'go': [notes_request('HEAD~1', 'HEAD', 'a.txt', [])]})
        self.run_cmd('go', exts=exts)
        self.assertEqual(self.replies()[-1][0], 'error 1 unknown no such request')

    def test_features_are_agreed(self):
        self.run_cmd('go', exts=self.exts())
        self.assertIn('< 0 features git-data diff-notes', self.fake_log())


class Menus(Base):
    """C2: menus on history and Source Control rows, with their targets and when-clause keys"""

    def test_commit_and_commit_file_menus(self):
        sha = self.git('rev-parse', 'HEAD').strip()
        out = self.run_editor(['wait-git', 'cmd git_history', 'wait-git', 'wait 200', f'click {BAR + 200} 118 right',
                               'wait 100', 'print-menu', 'print-scm-ext', 'print-context scmProvider',
                               'key Escape', f'click {BAR + 200} 118', 'wait-git', 'wait 200', 'click 700 202 right',
                               'wait 100', 'print-menu', 'print-scm-ext', 'print-context scmResourceStatus',
                               'menu-pick Open Changes', 'wait-git', 'print-tabs'], drop_waits=True)
        self.assertEqual(out[0], 'Copy Commit ID')
        self.assertIn('menu=history_commit commit ' + sha, out)
        self.assertIn('scmProvider=git', out)
        self.assertIn('Open Changes', out)
        self.assertIn('menu=history_file commit ' + sha + ' a.txt', out)
        self.assertIn('scmResourceStatus=M', out)
        self.assertIn('a.txt (' + sha[:7] + ')', out[-1])

    def test_changed_file_menu(self):
        (self.proj / 'a.txt').write_text('changed\n', encoding='utf-8')
        (self.proj / 'c.txt').write_text('new\n', encoding='utf-8')
        self.git('add', 'c.txt')
        out = self.run_editor(['wait-git', 'cmd git_history', 'wait-git', 'wait 200', 'click 700 314 right',
                               'wait 100', 'print-scm-ext', 'print-context scmResourceGroup', 'key Escape',
                               'click 700 378 right', 'wait 100', 'print-menu', 'print-scm-ext',
                               'print-context scmResourceGroup', 'menu-pick Open File', 'wait 100',
                               'print-tabs'], drop_waits=True)
        self.assertIn('menu=scm_resource resource staged c.txt', out)
        self.assertIn('scmResourceGroup=staged', out)
        self.assertIn('menu=scm_resource resource changes a.txt', out)
        self.assertIn('scmResourceGroup=changes', out)
        self.assertIn('Open File', out)
        self.assertTrue(out[-1].startswith('tabs=*a.txt'), out)     # it was open: shown again

    def test_extensions_add_items_to_history_rows(self):
        sha = self.git('rev-parse', 'HEAD').strip()
        exts = self.ext('tools', needs='', hello='hello 1 command-args', commands={'show_commit': []},
                        ini="[menu.history_commit]\nshow_commit.group = 5_tools\n"
                            "[menu.scm_resource]\nshow_commit.when = scmProvider == 'nobody'\n")
        out = self.run_editor(['wait-git', 'cmd git_history', 'wait-git', 'wait 200', f'click {BAR + 200} 118 right',
                               'wait 100', 'print-menu', 'menu-pick Show_Commit', 'wait-ext tools running', 'wait 300'],
                              exts=exts, drop_waits=True)
        self.assertEqual(out[:3], ['Copy Commit ID', '-', 'Show_Commit [flint-tests/tools]'], out)
        log = self.fake_log('tools')
        runs = [(l, log[i + 1]) for i, l in enumerate(log) if l.startswith('< 0 run tools.show_commit')]
        self.assertEqual(len(runs), 1, log)
        self.assertRegex(runs[0][0], r'^< 0 run tools\.show_commit \d+ menu \d+$')
        self.assertEqual(runs[0][1], '| ' + repr(f'commit {sha}\n'))

    def tools(self):
        return self.ext('tools', needs='', hello='hello 1 command-args', commands={'sync': [], 'other': []},
                        ini="[command-options]\nsync.icon = refresh\nother.icon = plus\n[menu.scm_title]\n"
                            "sync.when = scmProvider == git\nother.when = scmProvider == 'flint-tests/hg'\n")

    def test_header_buttons_on_gits_source_control(self):
        # at 1000x600 the work tree's branch row is at y 100, its buttons end at the right edge; only
        # the item whose clause names git shows (one button, at x 971)
        self.run_editor(['wait-git', 'cmd git_history', 'wait-git', 'wait 300', 'click 947 100', 'wait 300',
                         'click 971 100', 'wait-ext tools running', 'wait 300'], exts=self.tools(), drop_waits=True)
        log = self.fake_log('tools')
        runs = [(l.split()[3], log[i + 1]) for i, l in enumerate(log) if l.startswith('< 0 run tools.')]
        self.assertEqual(runs, [('tools.sync', '| ' + repr(f'scm git {self.proj.as_posix()}\n'))], log)

    def test_git_trusted_key(self):
        out = self.run_editor(['wait-git', 'print-context gitTrusted'], drop_waits=True)
        self.assertIn('gitTrusted=true', out)


class QuickDiff(Base):
    """C3: a quick-diff provider's base text draws the gutter marks"""

    def provider(self, body='hello world\nold line\nthird line\n', **kw):
        answers = {'quickdiff': {'body': body}}
        return self.ext('qd', needs='', hello='hello 1 quickdiff', answers=answers,
                        ini='on = startup\n[provides]\nquickdiff = *.txt', **kw)

    def marks(self, out):
        return [l for l in out if l.startswith('marks ')]

    def test_a_file_outside_git_gets_the_providers_marks(self):
        shutil.rmtree(self.proj / '.git')
        out = self.run_editor(['wait-ext qd running', 'wait 500', 'print-git'], exts=self.provider(),
                              drop_waits=True)
        self.assertEqual(self.marks(out), ['marks .~..'])
        log = self.fake_log('qd')
        asks = [l for l in log if ' quickdiff ' in l]
        self.assertEqual(len(asks), 1, log)
        self.assertRegex(asks[0], r'^< \d+ quickdiff 1 0$')

    def test_saving_asks_again_and_an_empty_base_clears_the_marks(self):
        shutil.rmtree(self.proj / '.git')
        out = self.run_editor(['wait-ext qd running', 'wait 500', 'print-git', 'key ctrl+s', 'wait 500',
                               'print-git'], exts=self.provider(body=''), drop_waits=True)
        self.assertEqual(self.marks(out), [])
        self.assertEqual(len([l for l in self.fake_log('qd') if ' quickdiff ' in l]), 2)

    def test_a_providers_marks_stay_when_another_repository_is_shown(self):
        shutil.rmtree(self.proj / '.git')
        lib = self.lib_repo()
        out = self.run_editor(['wait-ext qd running', 'wait 500', f'folder-add {lib.as_posix()}',
                               f'open {lib.as_posix()}/x.go', 'wait 100', 'wait-git', 'print-git',
                               f'open {(self.proj / "a.txt").as_posix()}', 'wait 300', 'print-git'],
                              exts=self.provider(), drop_waits=True)
        self.assertIn('git on branch=main', out)
        self.assertEqual(self.marks(out)[-1:], ['marks .~..'], out)

    def test_flints_git_keeps_its_files(self):
        (self.proj / 'a.txt').write_text('hello world\nsecond line\nthird line\nfourth\n', encoding='utf-8')
        out = self.run_editor(['wait-ext qd running', 'wait-git', 'wait 500', 'print-git'], exts=self.provider(),
                              drop_waits=True)
        self.assertEqual(self.marks(out), ['marks ...+.'])
        self.assertEqual([l for l in self.fake_log('qd') if ' quickdiff ' in l], [])

    def test_refresh_asks_only_about_the_providers_own_files(self):
        shutil.rmtree(self.proj / '.git')
        go = str(self.proj / 'b.go')
        self.ext('qdgo', needs='', hello='hello 1 quickdiff', answers={'quickdiff': {'body': 'package a\n'}},
                 ini='on = startup\n[provides]\nquickdiff = *.go')
        exts = self.provider(commands={'all': [['quickdiff-refresh 1', '-']],
                                       'go': [[f'quickdiff-refresh {len(go)}', go]]})
        self.run_editor(['wait-ext qd running', 'wait-ext qdgo running', 'wait 500', 'cmd qd.go', 'wait 500',
                         'cmd qd.all', 'wait 500'], exts=exts, files=('a.txt', 'b.go'))
        # requests answered: those sent minus those withdrawn (a start racing the file's opening may
        # ask twice and withdraw the first)
        def asks(name):
            log = self.fake_log(name)
            return len([l for l in log if ' quickdiff ' in l]) - len([l for l in log if l.startswith('< 0 cancel ')])
        self.assertEqual(asks('qdgo'), 1, self.fake_log('qdgo'))    # only when b.go opened
        self.assertEqual(asks('qd'), 2, self.fake_log('qd'))        # a.txt: opened, then "-"

    def test_refresh_asks_again(self):
        shutil.rmtree(self.proj / '.git')
        exts = self.provider(commands={'refresh': [['quickdiff-refresh 1', '-']],
                                       'one': [[f'quickdiff-refresh {len(str(self.proj / "a.txt"))}',
                                                str(self.proj / 'a.txt')]]})
        self.run_editor(['wait-ext qd running', 'wait 500', 'cmd qd.refresh', 'wait 500', 'cmd qd.one',
                         'wait 500'], exts=exts, drop_waits=True)
        self.assertEqual(len([l for l in self.fake_log('qd') if ' quickdiff ' in l]), 3)
        self.assertEqual([r for r, _ in self.replies('qd')][-2:], ['ok 1', 'ok 2'])

    def test_a_silent_provider_has_one_request_per_document(self):
        # review: every save added a request that never ended, until language queries had no room
        shutil.rmtree(self.proj / '.git')
        answers = {'quickdiff': {'never': True}}
        exts = self.ext('qd', needs='', hello='hello 1 quickdiff', answers=answers,
                        ini='on = startup\n[provides]\nquickdiff = *.txt')
        saves = []
        for _ in range(70):
            saves += ['type x', 'key ctrl+s', 'wait 20']
        out = self.run_editor(['wait-ext qd running', 'wait 300', *saves, 'wait 300', 'print-scm-ext'],
                              exts=exts, drop_waits=True)
        self.assertIn('quickdiff-pending=1', ' '.join(out))
        self.assertGreaterEqual(len([l for l in self.fake_log('qd') if l.startswith('< 0 cancel ')]), 60)

    def test_a_stopped_provider_takes_its_base_with_it(self):
        # review: a base stayed after its provider stopped
        shutil.rmtree(self.proj / '.git')
        out = self.run_editor(['wait-ext qd running', 'wait 500', 'print-git', 'ext-set qd stop', 'wait 500',
                               'print-git'], exts=self.provider(), drop_waits=True)
        self.assertEqual(self.marks(out), ['marks .~..'])

    def test_refresh_without_the_feature(self):
        exts = self.ext('qd', needs='', hello='hello 1', commands={'refresh': [['quickdiff-refresh 1', '-']]})
        self.run_editor(['cmd qd.refresh', 'wait-ext qd running', 'wait 500'], exts=exts, drop_waits=True)
        self.assertEqual(self.replies('qd'), [('error 1 unknown no such request', None)])


def act(icon, name, args='', label=''):
    return f'action {icon} {name} {len(args.encode())} {len(label.encode())}\n{args}{label}'


def scm_body(status, placeholder, actions, groups):
    """an scm-update body: groups are (id, label, actions, resources), a resource (code, color, path,
    records)"""
    out = f'{len(status)} {len(placeholder)} {len(actions)} {len(groups)}\n{status}{placeholder}'
    out += ''.join(actions)
    for gid, label, gacts, res in groups:
        out += f'group {gid} {len(label)} {len(gacts)} {len(res)}\n{label}' + ''.join(gacts)
        for code, color, path, recs in res:
            out += f'res {code} {color} {len(path.encode())} {len(recs)}\n{path}' + ''.join(recs)
    return out


class ScmPanel(Base):
    """C4: a second version control system's panel, its colors and its quick-diff root"""

    def provider(self, body, root=None, extra=(), hello='hello 1 scm command-args'):
        root = str(root or self.proj)
        reg = f'{len(root.encode())} 9\n{root}Mercurial'
        cmds = {'start': [[f'scm-register {len(reg.encode())}', reg],
                          [f'scm-update $SCM {len(body.encode())}', body], *extra],
                'commit': [], 'open': [], 'stage': [], 'forget': [], 'input': [['scm-input $SCM', None]],
                'set': [['scm-input-set $SCM 5', 'hello']]}
        return self.ext('hg', needs='project = read', hello=hello, commands=cmds,
                        ini='[provides]\nscm = yes')

    def body(self):
        return scm_body('3 changes on default', 'Message (Ctrl+Enter to commit)',
                        [act('check', 'commit', 'go', 'Commit'), act('refresh', 'stage')],
                        [('changes', 'Changes', [act('plus', 'stage', 'all', 'Add All')],
                          [('M', 'modified', 'a.txt', ['command open 5\na.txt', act('plus', 'stage', 'a.txt', 'Add'),
                                                        act('minus', 'forget', 'a.txt', 'Forget')]),
                           ('?', 'untracked', 'src/new.txt', ['strike 0\n', 'tip 3\nnew']),
                           ('!', 'deleted', 'gone.txt', [])])])

    def start(self, exts, *actions):
        return self.run_editor(['cmd hg.start', 'wait-ext hg running', 'wait 400', *actions, 'print-scm-ext'],
                               exts=exts, drop_waits=True)

    def test_the_panel_shows_status_buttons_and_groups(self):
        out = self.start(self.provider(self.body()), 'cmd toggle_sidebar', 'wait 300', f'move {BAR + 80} 509', 'wait 700',
                         'print-tip')
        self.assertIn('tip=new', out)                               # src/new.txt's tip record
        line = [l for l in out if l.startswith('scm 1 flint-tests/hg ')]
        self.assertEqual(line, [f'scm 1 flint-tests/hg {self.proj.as_posix()} label=Mercurial '
                                'status=3 changes on default input= actions=Commit,Stage'], out)
        rows = [l for l in out if l.startswith('row ')]
        self.assertEqual(len(rows), 4, out)
        self.assertIn('label=Changes', rows[0])
        self.assertIn('badge=3', rows[0])
        self.assertIn('label=a.txt desc=M', rows[1])
        self.assertIn('label=new.txt desc=?  src', rows[2])
        self.assertEqual([r for r, _ in self.replies('hg')], ['ok 1 1', 'ok 2'])

    def test_clicks_buttons_and_menus_run_its_commands(self):
        out = self.start(self.provider(self.body()), 'scm-click 1 changes a.txt', 'wait 200', 'scm-action 1 0',
                         'wait 200', 'scm-menu 1 changes a.txt', 'print-menu', 'print-scm-ext',
                         'print-context scmProvider', 'print-context scmResourceStatus', 'menu-pick Forget', 'wait 200',
                         'scm-menu 1 changes', 'print-menu', 'menu-pick Add All', 'wait 200',
                         'scm-click 1 changes gone.txt', 'wait 200', 'print-tabs')
        self.assertIn('Add', out)
        self.assertIn('Forget', out)
        self.assertIn('Open File', out)
        self.assertIn('Add All', out)
        self.assertIn('menu=scm_resource resource changes a.txt', out)
        self.assertIn('scmProvider=flint-tests/hg', out)
        self.assertIn('scmResourceStatus=M', out)
        self.assertIn('menu=scm_group group changes', out)
        log = self.fake_log('hg')
        # "< 0 run hg.NAME DOC ref LEN", then "| BODY"
        runs = [(l.split()[3], log[i + 1]) for i, l in enumerate(log) if l.startswith('< 0 run hg.') and ' ref ' in l]
        self.assertEqual(runs, [('hg.open', "| 'a.txt'"), ('hg.commit', "| 'go'"), ('hg.forget', "| 'a.txt'"),
                                ('hg.stage', "| 'all'")])
        tabs = [l for l in out if l.startswith('tabs=')]
        self.assertTrue(tabs[-1].endswith('*gone.txt'), out)     # a resource without a command opens its file

    def test_inline_buttons_run_their_actions(self):
        # with the sidebar shown at 1000x600 (after the panel bar): a.txt's row is at y 481; its actions with icons are
        # buttons at its right end while it is hovered, the first rightmost
        out = self.start(self.provider(self.body()), 'cmd toggle_sidebar', 'wait 300', f'move {BAR + 100} 481',
                         'wait 200', f'click {BAR + 210} 481', 'wait 300', f'move {BAR + 100} 481', 'wait 200',
                         f'click {BAR + 184} 481', 'wait 300')
        log = self.fake_log('hg')
        runs = [(l.split()[3], log[i + 1]) for i, l in enumerate(log) if l.startswith('< 0 run hg.') and ' ref ' in l]
        self.assertEqual(runs, [('hg.stage', "| 'a.txt'"), ('hg.forget', "| 'a.txt'")], out)   # not the row's open

    def test_other_extensions_add_header_buttons(self):
        # scmProvider is the panel's provider while the items' clauses evaluate: the git-only item
        # does not show, the hg one is the only button (x 222 past the panel bar, in the header at y 320)
        self.provider(self.body())
        exts = Menus.tools(self)
        self.start(exts, 'cmd toggle_sidebar', 'wait 300', f'click {BAR + 222} 320', 'wait-ext tools running', 'wait 300')
        log = self.fake_log('tools')
        runs = [(l.split()[3], log[i + 1]) for i, l in enumerate(log) if l.startswith('< 0 run tools.')]
        self.assertEqual(runs, [('tools.other', '| ' + repr(f'scm flint-tests/hg {self.proj.as_posix()}\n'))], log)

    def qd_provider(self):
        body = scm_body('default', '', [], [('changes', 'Changes', [], [('M', 'modified', 'a.txt', [])])])
        root = str(self.proj)
        reg = f'{len(root.encode())} 9\n{root}Mercurial'
        return self.ext('hg', needs='project = read', hello='hello 1 scm quickdiff command-args',
                        ini='on = startup\n[provides]\nquickdiff = *.txt',
                        answers={'quickdiff': {'body': 'hello world\nold line\n'}},
                        events={'0 ready': [[f'scm-register {len(reg.encode())}', reg],
                                            [f'scm-update $SCM {len(body.encode())}', body]]})

    def test_a_click_without_a_command_opens_the_changes_against_the_base(self):
        out = self.run_editor(['wait-ext hg running', 'wait-scm 1', 'wait 300', 'wait-quickdiff',
                               'scm-click 1 changes a.txt', 'wait 300', 'print-tabs', 'print-doc'],
                              exts=self.qd_provider(), drop_waits=True)
        tabs = [l for l in out if l.startswith('tabs=')]
        self.assertEqual(tabs, ['tabs=a.txt | *a.txt (Mercurial)'], out)
        # the diff document: the hunk, then its lines (the gutter marks which are old and new)
        self.assertIn('@@ -1,2 +1,3 @@ a.txt', out)
        self.assertLess(out.index('old line'), out.index('second line'))

    def test_the_file_opens_first_when_it_is_not_open(self):
        out = self.run_editor(['wait-ext hg running', 'wait-scm 1', 'scm-click 1 changes a.txt', 'wait 300',
                               'wait-quickdiff', 'wait 200', 'print-tabs'], exts=self.qd_provider(), files=(),
                              drop_waits=True)
        self.assertEqual([l for l in out if l.startswith('tabs=')], ['tabs=a.txt | *a.txt (Mercurial)'], out)

    def test_the_message_box(self):
        out = self.start(self.provider(self.body()), 'scm-focus 1', 'type fix it', 'cmd hg.input', 'wait 200',
                         'key ctrl+Return', 'wait 200', 'cmd hg.set', 'wait 200')
        self.assertIn(('ok 3 6', 'fix it'), self.replies('hg'))
        self.assertIn('input=hello', [l for l in out if l.startswith('scm 1 ')][0])
        log = self.fake_log('hg')
        # Ctrl+Enter in the message box runs the first button: Commit, its ARGS "go"
        self.assertIn(("< 0 run hg.commit 1 ref 2", "| 'go'"),
                      [(l, log[i + 1]) for i, l in enumerate(log) if l.startswith('< 0 run hg.commit')])

    def test_explorer_colors_and_letters(self):
        shutil.rmtree(self.proj / '.git')
        out = self.start(self.provider(self.body()), f'print-vcs {self.proj / "a.txt"}',
                         f'print-vcs {self.proj / "src/new.txt"}', f'print-vcs {self.proj / "src"}',
                         f'print-vcs {self.proj / "b.go"}')
        vcs = [l for l in out if l.startswith('vcs=')]
        self.assertTrue(vcs[0].startswith('vcs=M dir=0 color='), vcs)
        self.assertTrue(vcs[1].startswith('vcs=? dir=0 color='), vcs)
        self.assertTrue(vcs[2].startswith('vcs=? dir=1 color='), vcs)
        self.assertEqual(vcs[3], 'vcs=- dir=0 color=000000')
        self.assertNotEqual(vcs[0].split('color=')[1], vcs[1].split('color=')[1])

    def test_a_registered_root_takes_quick_diff_inside_git(self):
        reg = f'{len(str(self.proj).encode())} 2\n{self.proj}hg'
        exts = self.ext('hg', needs='project = read', hello='hello 1 scm quickdiff',
                        ini='on = startup\n[provides]\nscm = yes\nquickdiff = *.txt',
                        answers={'quickdiff': {'body': 'hello world\nold line\nthird line\n'}},
                        events={'0 ready': [[f'scm-register {len(reg.encode())}', reg]]})
        out = self.run_editor(['wait-ext hg running', 'wait 500', 'cmd save', 'wait 500', 'print-git'],
                              exts=exts, drop_waits=True)
        self.assertIn('marks .~..', out)

    def test_other_extensions_add_items_to_its_rows(self):
        self.provider(self.body())
        exts = self.ext('tools', needs='', hello='hello 1 command-args', commands={'lint': [], 'other': []},
                        ini="[menu.scm_resource]\nlint.when = scmProvider == 'flint-tests/hg' && scmResourceStatus == M\n"
                            "other.when = scmProvider == 'git'\n")
        out = self.start(exts, 'scm-menu 1 changes a.txt', 'print-menu', 'menu-pick Lint', 'wait 500')
        rows = out[:out.index('Open File') + 4]
        self.assertIn('Lint [flint-tests/tools]', rows)
        self.assertNotIn('Other [flint-tests/tools]', rows)
        log = self.fake_log('tools')
        runs = [log[i + 1] for i, l in enumerate(log) if l.startswith('< 0 run tools.lint')]
        self.assertEqual(runs, ['| ' + repr('resource changes a.txt\n')], log)

    def test_files_already_open_get_a_newly_registered_roots_base(self):
        reg = f'{len(str(self.proj).encode())} 2\n{self.proj}hg'
        exts = self.ext('hg', needs='project = read', hello='hello 1 scm quickdiff',
                        ini='on = startup\n[provides]\nscm = yes\nquickdiff = *.txt',
                        answers={'quickdiff': {'body': 'hello world\nold line\nthird line\n'}},
                        commands={'reg': [[f'scm-register {len(reg.encode())}', reg]]})
        out = self.run_editor(['wait-ext hg running', 'wait-git', 'wait 300', 'print-git', 'cmd hg.reg', 'wait 300',
                               'wait-quickdiff', 'print-git'], exts=exts, drop_waits=True)
        marks = [l for l in out if l.startswith('marks ')]
        self.assertEqual(marks[-1], 'marks .~..', out)               # the provider's base, not HEAD's
        asks = [l for l in self.fake_log('hg') if re.match(r'^< \d+ quickdiff ', l)]
        self.assertEqual(len(asks), 1, self.fake_log('hg'))

    # ---------------- round-3 review ----------------

    def test_duplicate_ids_and_paths(self):
        twice = scm_body('s', '', [], [('g', 'G', [], []), ('g', 'G2', [], [])])
        dup = scm_body('s', '', [], [('g', 'G', [], [('M', '-', 'a.txt', []), ('A', '-', 'a.txt', [])])])
        exts = self.provider(self.body(), extra=[[f'scm-update $SCM {len(twice)}', twice],
                                                 [f'scm-update $SCM {len(dup)}', dup]])
        out = self.start(exts, 'cmd toggle_sidebar', 'wait 300')
        got = [r for r, _ in self.replies('hg')]
        self.assertTrue(got[2].startswith('error 3 syntax'), got)   # a group id twice: refused
        self.assertEqual(got[3], 'ok 4')                             # a path twice: the first one shows
        rows = [l for l in out if l.startswith('row ')]
        self.assertEqual(len(rows), 2, out)
        self.assertIn('desc=M', rows[1])

    def test_a_menu_opened_before_an_update_runs_nothing(self):
        # the same layout with another command where the menu's Add was (action 4)
        other = scm_body('s', '', [act('check', 'commit', 'go', 'Commit'), act('refresh', 'stage')],
                         [('changes', 'Changes', [act('plus', 'stage', 'all', 'Add All')], [
                             ('M', 'modified', 'a.txt', ['command open 5\na.txt', act('minus', 'forget', 'b.txt', 'B')])])])
        exts = self.provider(self.body())
        script = json.loads((self.work / 'exts/flint-tests/hg/script.json').read_text())
        script['commands']['set'] = [[f'scm-update $SCM {len(other)}', other]]
        (self.work / 'exts/flint-tests/hg/script.json').write_text(json.dumps(script))
        self.start(exts, 'scm-menu 1 changes a.txt', 'cmd hg.set', 'wait 400', 'menu-pick Add', 'wait 300')
        log = self.fake_log('hg')
        self.assertFalse([l for l in log if ' ref ' in l and l.startswith('< 0 run hg.')], log)

    def test_root_and_path_together_fit_a_path(self):
        root = '/' + 'r' * 3000
        reg = f'{len(root)} 2\n{root}hg'
        long = scm_body('s', '', [], [('g', 'G', [], [('M', '-', 'p' * 1200, [])])])
        cmds = {'start': [[f'scm-register {len(reg)}', reg], [f'scm-update $SCM {len(long)}', long]]}
        exts = self.ext('hg', needs='project = read', hello='hello 1 scm', commands=cmds)
        self.start(exts)
        got = [r for r, _ in self.replies('hg')]
        self.assertTrue(got[1].startswith('error 2 syntax'), got)

    def test_message_boxes_have_an_id_per_registration(self):
        # a provider gone and another in its slot: their message boxes differ (a paste captured for
        # the first never lands in the second)
        exts = self.provider(self.body())
        out = self.start(exts, 'print-scm-box 1', 'ext-set hg restart', 'wait-ext hg running', 'cmd hg.start',
                         'wait 400', 'print-scm-box 2')
        boxes = [l for l in out if l.startswith('box=')]
        self.assertEqual(len(boxes), 2, out)
        self.assertNotEqual(boxes[0], boxes[1])

    def test_paste_into_the_message_box_keeps_lines(self):
        out = self.start(self.provider(self.body()), 'key ctrl+a', 'cmd copy', 'scm-focus 1', 'cmd paste',
                         'cmd hg.input', 'wait 300')
        self.assertIn(('ok 3 35', 'hello world\nsecond line\nthird line\n'), self.replies('hg'))

    def test_a_press_in_the_tree_takes_the_keyboard_from_the_box(self):
        out = self.start(self.provider(self.body()), 'cmd toggle_sidebar', 'wait 300', 'scm-focus 1',
                         f'click {BAR + 100} 481', 'type x')
        self.assertIn('input= actions=', [l for l in out if l.startswith('scm 1 ')][0])

    def test_a_root_holds_only_paths_below_it(self):
        shutil.rmtree(self.proj / '.git')
        (self.proj / 'subX').write_text('one\n', encoding='utf-8')
        reg = f'{len(str(self.proj)) + 4} 2\n{self.proj}/subhg'
        exts = self.ext('hg', needs='project = read', hello='hello 1 scm quickdiff',
                        ini='on = startup\n[provides]\nquickdiff = *.txt',
                        answers={'quickdiff': {'body': 'x\n'}},
                        events={'0 ready': [[f'scm-register {len(reg)}', reg]]})
        other = self.ext('qd2', needs='', hello='hello 1 quickdiff', ini='on = startup\n[provides]\nquickdiff = subX',
                         answers={'quickdiff': {'body': 'two\n'}})
        out = self.run_editor(['wait-ext hg running', 'wait-ext qd2 running', 'wait 500', 'wait-quickdiff',
                               'print-git'], exts=exts, files=('subX',), drop_waits=True)
        # outside every registered root and outside git: the provider whose patterns match it answers
        self.assertEqual([l for l in out if l.startswith('marks ')], ['marks ~.'], out)

    def test_a_crlf_base_equal_to_the_file_opens_the_file(self):
        exts = self.qd_provider()
        script = json.loads((self.work / 'exts/flint-tests/hg/script.json').read_text())
        script['answers']['quickdiff']['body'] = 'hello world\r\nsecond line\r\nthird line\r\n'
        (self.work / 'exts/flint-tests/hg/script.json').write_text(json.dumps(script))
        # another tab is active: the click shows the file
        out = self.run_editor(['wait-ext hg running', 'wait-scm 1', 'wait 300', 'wait-quickdiff',
                               'scm-click 1 changes a.txt', 'wait 300', 'print-tabs'], exts=exts,
                              files=('a.txt', 'b.go'), drop_waits=True)
        self.assertEqual([l for l in out if l.startswith('tabs=')], ['tabs=*a.txt | b.go'], out)

    def test_files_with_the_same_name_get_their_own_diff_tabs(self):
        (self.proj / 'sub').mkdir()
        (self.proj / 'sub/a.txt').write_text('other\n', encoding='utf-8')
        body = scm_body('default', '', [], [('changes', 'Changes', [], [('M', 'modified', 'a.txt', []),
                                                                      ('M', 'modified', 'sub/a.txt', [])])])
        root = str(self.proj)
        reg = f'{len(root.encode())} 9\n{root}Mercurial'
        exts = self.ext('hg', needs='project = read', hello='hello 1 scm quickdiff command-args',
                        ini='on = startup\n[provides]\nquickdiff = *.txt', answers={'quickdiff': {'body': 'base\n'}},
                        events={'0 ready': [[f'scm-register {len(reg.encode())}', reg],
                                            [f'scm-update $SCM {len(body.encode())}', body]]})
        out = self.run_editor(['wait-ext hg running', 'wait-scm 1', 'open ' + str(self.proj / 'sub/a.txt'),
                               'wait 300', 'wait-quickdiff', 'scm-click 1 changes a.txt', 'wait 200',
                               'scm-click 1 changes sub/a.txt', 'wait 200', 'print-tabs'], exts=exts, drop_waits=True)
        tabs = [l for l in out if l.startswith('tabs=')][-1]
        self.assertEqual(tabs.count('a.txt (Mercurial)'), 2, out)

    def test_an_update_while_the_base_is_on_its_way_keeps_the_click(self):
        exts = self.qd_provider()
        script = json.loads((self.work / 'exts/flint-tests/hg/script.json').read_text())
        script['answers']['quickdiff']['delay'] = 1
        body = script['events']['0 ready'][1]
        script['commands'] = {'again': [body]}
        script['events']['0 run hg.again'] = []
        (self.work / 'exts/flint-tests/hg/script.json').write_text(json.dumps(script))
        (self.work / 'exts/flint-tests/hg/extension.ini').write_text(
            (self.work / 'exts/flint-tests/hg/extension.ini').read_text().replace('[commands]\n', '[commands]\nagain = Again\n'))
        out = self.run_editor(['wait-ext hg running', 'wait-scm 1', 'scm-click 1 changes a.txt', 'cmd hg.again',
                               'wait 1500', 'wait-quickdiff', 'wait 200', 'print-tabs'], exts=exts, files=(),
                              drop_waits=True)
        self.assertEqual([l for l in out if l.startswith('tabs=')], ['tabs=a.txt | *a.txt (Mercurial)'], out)

    def test_stopping_removes_its_panels(self):
        out = self.start(self.provider(self.body()), 'ext-set hg stop', 'wait 400')
        self.assertFalse([l for l in out if l.startswith('scm 1 ')], out)

    def test_bad_updates_and_handles(self):
        bad = '1 0 0 1\nxgroup g 1 0 1\nGres M nocolor 1 0\na'
        exts = self.provider(self.body(), extra=[[f'scm-update $SCM {len(bad)}', bad], ['scm-input 99', None]])
        out = self.start(exts)
        got = [r for r, _ in self.replies('hg')]
        self.assertTrue(got[2].startswith('error 3 syntax'), got)
        self.assertEqual(got[3], 'error 4 refused no such provider')
        self.assertIn('label=a.txt desc=M', ' '.join(out))       # the bad update changed nothing
        n = len(got)                                                # the log goes on in the same folder
        exts = self.provider(self.body(), hello='hello 1')
        self.start(exts)
        self.assertTrue(self.replies('hg')[n][0].startswith('error 1 unknown'), self.replies('hg'))


class ToolInVenv(Base):
    """A version control extension runs its tool, a script whose #! names a virtual environment's
    Python: under the kernel sandbox, the #! line past 64 bytes and the interpreter's install tree
    (a framework Python runs itself again from inside it) are allowed with run = TOOL"""

    def test_a_script_with_a_long_interpreter_path_runs(self):
        venv = self.work / ('a-virtual-environment-with-a-rather-long-name-' + 'x' * 40)
        subprocess.run([sys.executable, '-m', 'venv', '--without-pip', str(venv)], check=True, capture_output=True)
        tool = venv / 'bin' / 'vcstool'
        tool.write_text(f'#!{venv}/bin/python3\nimport sys\nprint("tool ran", sys.version_info[0])\n')
        tool.chmod(0o755)
        self.assertGreater(len(f'{venv}/bin/python3'), 64)
        self.env['PATH'] = f'{venv}/bin:' + self.env.get('PATH', '/usr/bin:/bin')
        # the extension is a shell script, as a compiled one would be: nothing else lets Python run
        dst = self.work / 'exts/flint-tests/hg'
        dst.mkdir(parents=True)
        (dst / 'extension.ini').write_text('name = hg\nowner = flint-tests\ntitle = Hg\nversion = 1\nprotocol = 1\n'
                                           'runtime = sh\nrun = fake.sh\non = command\n[commands]\ntool = Tool\n'
                                           '[needs]\nproject = read\nrun = vcstool\n')
        (dst / 'fake.sh').write_text('printf "hello 1\\n"\n'
                                     'while IFS= read -r line; do\n'
                                     '  case "$line" in\n'
                                     '    "0 run "*) if out=$(vcstool 2>&1); then r="exec ok"; else r="exec failed"; fi\n'
                                     '      printf "%s %s\\n" "$r" "$out" >> "$FLINT_STATE/log.txt" ;;\n'
                                     '    "0 bye"*) exit 0 ;;\n'
                                     '  esac\n'
                                     'done\n')
        out = self.run_editor(['cmd hg.tool', 'wait-ext hg running', 'wait 2000', 'print-extensions'],
                              exts=self.work / 'exts', drop_waits=True)
        log = [l.strip() for l in self.fake_log('hg') if l.startswith('exec ')]
        if 'confined=0' in ' '.join(out):
            self.skipTest('the kernel cannot confine here')
        self.assertEqual(log, ['exec ok tool ran 3'], out)


class CommitMessage(Base):
    """C2: a commit-message extension beside the built-in providers"""

    def setUp(self):
        super().setUp()
        config = self.work / 'config/flint/config'
        config.write_text(config.read_text() + '[git]\ncommit_ai = ext:flint-tests/writer\n')
        (self.proj / 'a.txt').write_text('hello world\nsecond line\nthird line\nfourth line\n', encoding='utf-8')
        self.git('add', 'a.txt')

    def writer(self, **answer):
        return self.ext('writer', needs='', hello='hello 1 commit-message',
                        ini='\n[provides]\ncommit_message = yes', answers={'commit-message': answer})

    def generate(self, exts, *more):
        return self.run_editor(['wait-git', 'cmd git_history', 'wait-git', 'cmd git_generate_message', *more,
                                'wait-ai', 'print-scm', 'print-ai', 'print-scm-ext'], exts=exts, drop_waits=True)

    def test_generate_asks_the_extension_with_the_staged_diff(self):
        out = self.generate(self.writer(body='Add a fourth line\n\nIt was missing.'))
        self.assertIn('message=Add a fourth line||It was missing.', out)
        self.assertIn('Ready. Review the generated message before committing.', out)
        self.assertIn('commit-provider=flint-tests/writer asked=0 quickdiff-pending=0', out)
        log = self.fake_log('writer')
        request = [l for l in log if ' commit-message ' in l]
        self.assertEqual(len(request), 1, log)
        body = eval(log[log.index(request[0]) + 1][2:])
        head, rest = body.split('\n', 1)
        bl, dl = map(int, head.split())
        self.assertEqual(rest[:bl], 'main')
        self.assertEqual(len(rest[bl:].encode()), dl)
        self.assertIn('+fourth line', rest[bl:])
        self.assertIn('a.txt', rest[bl:])

    def test_cancel_sends_cancel_and_keeps_the_draft(self):
        out = self.generate(self.writer(body='Too late', delay=3), 'wait 1500', 'cmd git_generate_message')
        self.assertIn('Cancelled. Your draft was kept.', out)
        self.assertNotIn('message=Too late', out)
        self.assertTrue(any(l.startswith('< 0 cancel ') for l in self.fake_log('writer')), self.fake_log('writer'))

    def test_an_error_is_shown(self):
        out = self.generate(self.writer(error='refused no model is configured'))
        self.assertIn('Writer: refused no model is configured', out)

    def test_control_characters_are_refused(self):
        out = self.generate(self.writer(body='\x1b[31mred'))
        self.assertIn('The extension returned an empty, oversized or invalid message. Your draft was kept.', out)

    def test_an_extension_without_the_feature(self):
        exts = self.ext('writer', needs='', hello='hello 1', ini='\n[provides]\ncommit_message = yes')
        out = self.generate(exts)
        self.assertIn('The extension does not provide commit messages (it did not agree commit-message).', out)

    def test_settings_lists_it_and_saves_its_name(self):
        config = self.work / 'config/flint/config'
        config.write_text(config.read_text().replace('commit_ai = ext:flint-tests/writer\n', ''))
        exts = self.writer(body='x')
        out = self.run_editor(['cmd settings', 'wait 200', 'type message drafts', 'wait 200', f'click {812 + MID} 468',
                               'wait 200', 'print-scm-ext', 'print-ai'], exts=exts, drop_waits=True)
        self.assertIn('commit-provider=flint-tests/writer asked=0 quickdiff-pending=0', out)
        self.assertIn('An extension writes the messages.', out)
        self.assertIn('commit_ai = ext:flint-tests/writer', config.read_text())

    def test_a_missing_extension_is_named(self):
        out = self.generate(self.work / 'none')
        self.assertIn('The selected commit message extension is not installed.', out)
        self.assertIn('commit-provider=flint-tests/writer asked=0 quickdiff-pending=0', out)


if __name__ == '__main__':
    unittest.main()
