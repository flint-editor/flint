#!/usr/bin/env python3
"""The project menu's recent folders: each shows its folder's name, a name two folders share gets its
parent's name muted at the right, and resting on a folder shows its path (~ for home) in a tooltip."""
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()

# 1280x800 at scale 1: the project name in the title bar opens the menu; its recent folders start at
# y 134, a row each 32 high
PROJECT_BUTTON = (60, 20)
FIRST_ROW = 134
ROW = 32
AWAY = (900, 600)


@unittest.skipIf(os.name == 'nt', 'the control socket is Unix only')
class RecentProjects(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-recent-', dir='/tmp')
        self.work = Path(self.tmp.name).resolve()
        self.project = self.work / 'project'
        self.project.mkdir()
        (self.project / 'file.txt').write_text('text\n', encoding='utf-8')
        self.config = self.work / 'config/flint/config'
        self.config.parent.mkdir(parents=True)
        self.state = self.work / 'state/flint'
        self.state.mkdir(parents=True)
        self.env = dict(os.environ, HOME=str(self.work), XDG_CONFIG_HOME=str(self.work / 'config'),
                        XDG_STATE_HOME=str(self.work / 'state'), GIT_CONFIG_NOSYSTEM='1')
        self.process = self.client = self.reader = None

    def tearDown(self):
        if self.process is not None:
            if self.process.poll() is None:
                self.process.terminate()
            self.process.wait(timeout=10)
            self.process.stderr.close()
        for closable in (self.reader, self.client):
            if closable is not None:
                closable.close()
        self.tmp.cleanup()

    def session(self, folder, when):
        """A session of the folder (under HOME), written at when: the menu lists it, newest first."""
        path = self.work / folder
        path.mkdir(parents=True, exist_ok=True)
        name = str(path).replace('%', '%%25').replace('/', '%') + '.session'
        session = self.state / name
        session.write_text('', encoding='utf-8')
        os.utime(session, (when, when))

    def start(self):
        self.config.write_text('[files]\nrestore_session = false\nrestore_project = false\n'
                               '[updates]\ncheck = false\n[git]\nenabled = false\n'
                               '[editor]\ncursor_blink = false\n[ui]\nagents_panel = false\n',
                               encoding='utf-8')
        control = self.work / 'control'
        self.process = subprocess.Popen([str(EXE), str(self.project), '--headless', '1280x800',
                                         '--scale', '1', '--control', str(control)], env=self.env,
                                        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        self.client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.client.settimeout(10)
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
        self.command('wait 150')

    def command(self, line):
        self.client.sendall((line + '\n').encode('utf-8'))
        output = []
        while True:
            reply = self.reader.readline()
            if reply == 'ok\n':
                return ''.join(output)
            self.assertNotIn(reply, ('', 'error\n'), line)
            output.append(reply)

    def open_menu(self):
        self.command('move %d %d' % AWAY)
        self.command('click %d %d' % PROJECT_BUTTON)
        self.command('wait 100')

    def recents(self):
        lines = self.command('print-menu').splitlines()
        first = lines.index('-') + 1
        return lines[first:lines.index('-', first)]

    def tip_over(self, row, wait=700):
        self.command(f'move 100 {FIRST_ROW + row * ROW}')
        self.command(f'wait {wait}')
        return self.command('print-tip').strip()

    def pixels(self, name):
        path = self.work / (name + '.ppm')
        self.command('shot ' + str(path))
        magic, size, maximum, pixels = path.read_bytes().split(b'\n', 3)
        return int(size.split()[0]), pixels

    def test_names_with_the_path_in_a_tooltip(self):
        base = time.time() - 1000
        self.session('Desktop/work/ps-platform', base)
        self.session('notes', base + 10)
        self.start()
        self.open_menu()
        self.assertEqual(self.recents(), ['notes', 'ps-platform'])
        self.assertEqual(self.command('print-tip').strip(), 'tip=')
        self.assertEqual(self.tip_over(0), 'tip=~/notes')
        # the next row's tooltip follows the pointer without the delay again
        self.assertEqual(self.tip_over(1, wait=50), 'tip=~/Desktop/work/ps-platform')
        # leaving the menu hides it; picking a folder still opens that folder
        self.command('move %d %d' % AWAY)
        self.command('wait 50')
        self.assertEqual(self.command('print-tip').strip(), 'tip=')
        self.command(f'click 100 {FIRST_ROW + ROW}')
        self.command('wait 300')
        self.assertEqual(self.command('print-project').strip(),
                         'project=~/Desktop/work/ps-platform')

    def test_a_shared_name_shows_its_parent(self):
        base = time.time() - 1000
        self.session('a/proj', base)
        self.session('b/proj', base + 10)
        self.session('solo', base + 20)
        self.start()
        self.open_menu()
        self.assertEqual(self.recents(), ['solo', 'proj', 'proj'])
        self.assertEqual(self.tip_over(1), 'tip=~/b/proj')
        self.assertEqual(self.tip_over(2, wait=50), 'tip=~/a/proj')
        # the twins' rows have a muted hint at their right, the lone name's row has nothing there
        self.command('move %d %d' % AWAY)
        self.command('wait 600')
        width, pixels = self.pixels('menu')

        def inked(row):
            # the row's right part inside the menu (x 45 to 240), past the names: pixels unlike
            # the menu's ground
            y0 = FIRST_ROW + row * ROW - ROW // 2 + 6
            ground = pixels[(y0 * width + 140) * 3:(y0 * width + 141) * 3]
            seen = set()
            for y in range(y0, y0 + ROW - 12):
                line = pixels[(y * width + 140) * 3:(y * width + 232) * 3]
                seen.update(line[i:i + 3] for i in range(0, len(line), 3))
            return len(seen - {ground})

        self.assertEqual(inked(0), 0)
        self.assertGreater(inked(1), 0)
        self.assertGreater(inked(2), 0)


if __name__ == '__main__':
    unittest.main()
