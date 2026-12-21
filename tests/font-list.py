#!/usr/bin/env python3
"""The installed fonts' list beside a font setting: a family from the user's font folder is listed,
the row under the selection is only shown, Esc leaves the setting, Enter saves the file's path.

Headless, with a home folder of its own holding one font (the built-in Iosevka's file).
"""
import configparser
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()
FONT = ROOT / 'assets/fonts/IosevkaFixed-Regular.ttf'
BASE = ('[updates]\ncheck = false\n[git]\nenabled = false\n'
        '[files]\nrestore_session = false\nrestore_project = false\n'
        '[editor]\ncursor_blink = false\nauto_pairs = false\n')
BAR = 40    # the panel bar down the window's left side (panelbar.s): the body starts after it
# Settings at 1700x900, "interface font" searched: the button after the Interface font field (the
# page's column is centred in the body, so it moves by half the bar)
OPEN = ['cmd settings', 'wait 100', 'type interface font', 'wait 100', f'click {1107 + BAR // 2} 420',
        'wait 100']


class FontList(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-font-list-')
        self.work = Path(self.tmp.name).resolve()
        (self.work / 'project').mkdir()
        self.config = self.work / 'config/flint/config'
        self.config.parent.mkdir(parents=True)
        self.config.write_text(BASE, encoding='utf-8')
        self.fonts = []
        for folder in ('Library/Fonts', '.local/share/fonts'):   # macOS, Linux
            (self.work / folder / 'sub').mkdir(parents=True)
            self.fonts.append(self.work / folder / 'sub/Test.ttf')
            shutil.copy(FONT, self.fonts[-1])
            (self.work / folder / 'notes.txt').write_text('not a font\n')

    def tearDown(self):
        self.tmp.cleanup()

    def run_editor(self, actions):
        env = dict(os.environ, HOME=self.work.as_posix(),
                   XDG_CONFIG_HOME=(self.work / 'config').as_posix(),
                   XDG_STATE_HOME=(self.work / 'state').as_posix())
        script = self.work / 'actions.rsc'
        script.write_text('\n'.join([*actions, 'quit']) + '\n', encoding='utf-8')
        result = subprocess.run([str(EXE), (self.work / 'project').as_posix(), '--headless',
                                 '1700x900', '--scale', '1', '--script', script.as_posix()],
                                env=env, capture_output=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors='replace'))
        return result.stdout.decode('utf-8').splitlines()

    def saved(self):
        parser = configparser.ConfigParser(interpolation=None, strict=False)
        parser.read(self.config, encoding='utf-8')
        return parser.get('ui', 'font', fallback='')

    def test_lists_the_family_and_default(self):
        lines = self.run_editor([*OPEN, 'print-palette', 'type iosevka fixed', 'wait 50',
                                 'print-palette'])
        self.assertIn('> Default', lines)           # the setting is empty: its row is selected
        self.assertIn('> Iosevka Fixed', lines)
        self.assertEqual(self.saved(), '')

    def test_groups_have_titles_that_are_not_picked(self):
        # the fixed-pitch families come first, under a title the selection steps over
        lines = self.run_editor([*OPEN, 'key Down', 'print-palette', 'type iosevka fixed',
                                 'wait 50', 'print-palette'])
        self.assertEqual(lines.count('  Monospace'), 2)     # there with a query too
        self.assertNotIn('> Monospace', lines)
        first = lines.index('  Monospace')
        self.assertEqual(lines[first - 1], '  Default')
        self.assertTrue(lines[first + 1].startswith('> '))
        self.assertEqual(self.saved(), '')

    def test_escape_leaves_the_setting(self):
        self.run_editor([*OPEN, 'type iosevka fixed', 'wait 50', 'key Escape', 'wait 50'])
        self.assertEqual(self.saved(), '')

    def test_enter_saves_the_file(self):
        self.run_editor([*OPEN, 'type iosevka fixed', 'wait 50', 'key Return', 'wait 50'])
        self.assertIn(self.saved(), [f.as_posix() for f in self.fonts])
        # its row is the one selected the next time: Enter there changes nothing (the first row,
        # Default, would empty the setting)
        was = self.saved()
        self.run_editor([*OPEN, 'key Return', 'wait 50'])
        self.assertEqual(self.saved(), was)

    def test_a_face_of_a_plain_file_by_number(self):
        # "#0" after a path is the file's first face; the setting stays as written
        self.config.write_text(BASE + f'[ui]\nfont = {self.fonts[0].as_posix()}#0\n',
                               encoding='utf-8')
        self.run_editor(['cmd settings', 'wait 100'])
        self.assertEqual(self.saved(), self.fonts[0].as_posix() + '#0')


if __name__ == '__main__':
    unittest.main()
