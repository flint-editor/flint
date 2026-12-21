#!/usr/bin/env python3
"""Mermaid diagrams in file previews (mermaid.s): a .mmd file has the eye and previews as one diagram, a
Markdown file's ```mermaid blocks are drawn by [editor] mermaid_renderer in the background and kept in the
cache folder, a diagram the renderer refuses keeps its code with the renderer's message, and a renderer
that is not installed says how to install it. The renderer is a stand-in mmdr on the PATH."""
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import time
import unittest
import zlib
import struct

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()
CONFIG = ('[files]\nrestore_session = false\nrestore_project = false\n'
          '[updates]\ncheck = false\n[git]\nenabled = false\n'
          '[ui]\nagents_panel = false\nsidebar = false\n'
          '[editor]\ncursor_blink = false\nmermaid_renderer = mmdr\n')
MMD = 'flowchart LR\n    A --> B\n'
MD = '# Doc\n\n```mermaid\nflowchart LR\n    A --> C\n```\n\ntext\n'
BROKEN = '# Doc\n\n```mermaid\nflowchart LR; BROKEN -->\n```\n'
# mmdr as render.sh calls it: --size prints the size, -e png -o OUT writes the picture; "BROKEN" fails
FAKE_MMDR = '''#!/bin/sh
in= out= size=
while [ $# -gt 0 ]; do
    case $1 in -i) in=$2; shift ;; -o) out=$2; shift ;; --size) size=1 ;; esac
    shift
done
grep -q BROKEN "$in" && { echo "error: invalid flowchart edge syntax" >&2; exit 1; }
[ -n "$size" ] && { echo '{"width": 120.0, "height": 40.0}'; exit 0; }
cp "$FAKE_PNG" "$out"
'''


def png(width, height):
    raw = b''.join(b'\x00' + b'\x40\x80\xc0' * width for _ in range(height))
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))


@unittest.skipIf(os.name == 'nt', 'the control socket is Unix only')
class Mermaid(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-mermaid-', dir='/tmp')
        self.work = Path(self.tmp.name).resolve()
        self.project = self.work / 'project'
        self.project.mkdir()
        (self.project / 'flow.mmd').write_text(MMD, encoding='utf-8')
        (self.project / 'doc.md').write_text(MD, encoding='utf-8')
        (self.project / 'broken.md').write_text(BROKEN, encoding='utf-8')
        bin_dir = self.work / 'bin'
        bin_dir.mkdir()
        (bin_dir / 'mmdr').write_text(FAKE_MMDR, encoding='utf-8')
        (bin_dir / 'mmdr').chmod(0o755)
        (self.work / 'pixel.png').write_bytes(png(240, 80))
        self.cache = self.work / 'cache/flint/mermaid'
        self.env = dict(os.environ, HOME=str(self.work), XDG_CONFIG_HOME=str(self.work / 'config'),
                        XDG_STATE_HOME=str(self.work / 'state'), XDG_CACHE_HOME=str(self.work / 'cache'),
                        FAKE_PNG=str(self.work / 'pixel.png'),
                        PATH=str(bin_dir) + ':/usr/bin:/bin')
        self.config = self.work / 'config/flint/config'
        self.config.parent.mkdir(parents=True, exist_ok=True)
        self.process = None
        self.client = None
        self.reader = None

    def tearDown(self):
        self.stop()
        self.tmp.cleanup()

    def start(self, extra=''):
        self.config.write_text(CONFIG + extra, encoding='utf-8')
        control = self.work / 'control'
        control.unlink(missing_ok=True)
        self.process = subprocess.Popen([str(EXE), str(self.project), '--headless', '1200x700',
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

    def preview(self, name):
        self.command(f'open {self.project / name}')
        self.command('wait 50')
        self.command('cmd toggle_preview')
        self.command('wait 50')

    def wait_for(self, pattern):
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            # not render.sh's temporary picture, renamed once it is whole
            found = sorted(f for f in self.cache.glob(pattern) if not f.name.endswith('.tmp.png')) \
                if self.cache.exists() else []
            if found:
                return found
            self.command('wait 100')
        self.fail(f'no {pattern} in {self.cache}')

    def test_a_mermaid_file_previews_as_one_diagram(self):
        self.start()
        self.preview('flow.mmd')
        self.assertIn('preview doc=flow.mmd kind=markdown', self.command('print-preview'))
        drawn = self.wait_for('*.png')
        self.assertEqual(len(drawn), 1)
        self.assertEqual(drawn[0].read_bytes(), (self.work / 'pixel.png').read_bytes())
        self.assertEqual((self.cache / (drawn[0].stem + '.mmd')).read_text(encoding='utf-8'), MMD)
        self.assertEqual(list(self.cache.glob('*.err')), [])
        self.assertIsNone(self.process.poll())

    def test_a_markdown_block_is_drawn_and_kept(self):
        self.start()
        self.preview('doc.md')
        drawn = self.wait_for('*.png')
        self.assertEqual((self.cache / (drawn[0].stem + '.mmd')).read_text(encoding='utf-8'),
                         'flowchart LR\n    A --> C\n')
        self.stop()
        # the next session shows it from the cache: nothing drawn again
        stamp = drawn[0].stat().st_mtime_ns
        self.start()
        self.preview('doc.md')
        self.command('wait 500')
        self.assertEqual(sorted(self.cache.glob('*.png')), drawn)
        self.assertEqual(drawn[0].stat().st_mtime_ns, stamp)

    def test_a_refused_diagram_keeps_its_code_and_the_message(self):
        self.start()
        self.preview('broken.md')
        refused = self.wait_for('*.err')
        self.assertEqual(refused[0].read_text(encoding='utf-8'), 'invalid flowchart edge syntax\n')
        self.assertEqual(list(self.cache.glob('*.png')), [])
        self.command('wait 300')
        self.assertIsNone(self.process.poll())

    def test_a_missing_renderer_says_how_to_install_it(self):
        self.env['PATH'] = '/usr/bin:/bin'
        self.start()
        self.preview('doc.md')
        refused = self.wait_for('*.err')
        self.assertIn('cargo install mermaid-rs-renderer', refused[0].read_text(encoding='utf-8'))

    def test_the_full_screen_button_opens_the_picture_and_back_returns(self):
        self.config.write_text(CONFIG + '[editor]\npreview_layout = full\n', encoding='utf-8')
        self.start('[editor]\npreview_layout = full\n')
        self.preview('doc.md')
        drawn = self.wait_for('*.png')
        self.command('wait 300')
        shot = self.work / 'shot.ppm'
        self.command(f'shot {shot}')
        data = shot.read_bytes()
        head, size, depth, pixels = data.split(b'\n', 3)
        width, height = map(int, size.split())
        # the button's four corners are drawn in the theme's purple
        purple = [(x, y) for y in range(60, height - 40) for x in range(40, width - 40)
                  if pixels[(y * width + x) * 3] > 140 and pixels[(y * width + x) * 3 + 2] > 140
                  and pixels[(y * width + x) * 3 + 1] < 110]
        self.assertTrue(purple, 'no full-screen button')
        x = (min(p[0] for p in purple) + max(p[0] for p in purple)) // 2
        y = (min(p[1] for p in purple) + max(p[1] for p in purple)) // 2
        self.command(f'click {x} {y}')
        self.command('wait 300')
        self.assertEqual(self.command('print-tabs').strip(), f'tabs=doc.md | *{drawn[0].name}')
        self.command('click 66 102')    # Back, at the image's top left
        self.command('wait 300')
        self.assertEqual(self.command('print-tabs').strip(), 'tabs=*doc.md')

    def test_a_file_without_mermaid_is_left_alone(self):
        (self.project / 'plain.md').write_text('# Plain\n\n```sh\necho mermaid\n```\n', encoding='utf-8')
        self.start()
        self.preview('plain.md')
        self.command('wait 300')
        self.assertFalse(self.cache.exists() and any(self.cache.iterdir()))


if __name__ == '__main__':
    unittest.main()
