#!/usr/bin/env python3
"""The Color Scheme page (cspage.s): every theme key by group, colors typed in any notation (#hex,
rgb(), rgba(), hsl()) showing at once, the picker's fields, Save writing a built-in theme as a copy
that becomes the theme, Revert, the preview's parts choosing their key, and an unsaved tab closed
putting the file's colors back. Headless, at 1440x900 with the agents panel closed."""
import configparser
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()
BASE = ('[updates]\ncheck = false\n[git]\nenabled = false\n'
        '[files]\nrestore_session = false\nrestore_project = false\n'
        '[editor]\ncursor_blink = false\nauto_pairs = false\n')
AT = re.compile(r'^(.*) at=(-?\d+),(-?\d+),(-?\d+),(-?\d+)$')
HEAD = re.compile(r'^theme=(\S+) sel=(\S+) value=(\S+) dirty=(\d+) picker=(\d) fmt=(\S+)$')


class ColorScheme(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-colors-')
        self.work = Path(self.tmp.name).resolve()
        (self.work / 'project').mkdir()
        self.config = self.work / 'config/flint/config'
        self.config.parent.mkdir(parents=True)
        self.config.write_text(BASE, encoding='utf-8')

    def tearDown(self):
        self.tmp.cleanup()

    def run_page(self, actions):
        env = dict(os.environ, HOME=self.work.as_posix(), XDG_CONFIG_HOME=(self.work / 'config').as_posix(),
                   XDG_STATE_HOME=(self.work / 'state').as_posix())
        script = self.work / 'actions.rsc'
        script.write_text('\n'.join(['wait 100', 'color-page', 'wait 100', *actions, 'quit']) + '\n',
                          encoding='utf-8')
        r = subprocess.run([str(EXE), (self.work / 'project').as_posix(), '--headless', '1440x900',
                            '--scale', '1', '--script', script.as_posix()], env=env, capture_output=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr.decode(errors='replace'))
        return r.stdout.decode('utf-8', errors='replace').splitlines()

    def heads(self, out):
        return [HEAD.match(l).groups() for l in out if HEAD.match(l)]

    def where(self, out, name):
        for line in reversed(out):
            m = AT.match(line)
            if m and m.group(1) == name:
                x, y, w, h = map(int, m.groups()[1:])
                return f'{x + w // 2} {y + h // 2}'
        self.fail(f'{name} is not on the page:\n' + '\n'.join(out))

    def value(self, actions):
        return self.heads(self.run_page(actions + ['wait 100', 'print-color-page']))[-1]

    def test_the_groups_and_keys(self):
        out = self.run_page(['color-page-select escape', 'wait 100', 'print-color-page'])
        theme, sel, value, dirty, picker, fmt = self.heads(out)[-1]
        self.assertEqual((sel, dirty, picker, fmt), ('escape', '0', '0', 'hex'))
        names = [AT.match(l).group(1) for l in out if AT.match(l)]
        self.assertIn('key escape', names)      # chosen: its row scrolled into view
        self.assertIn('button Syntax 20', names)
        self.assertIn('sample keyword', names)

    def test_every_notation(self):
        for typed, want in (('#123456', '#123456'), ('abcdef', '#abcdef'), ('rgb(255, 0, 0)', '#ff0000'),
                            ('rgba(0 0 255 / 50%)', '#0000ff80'), ('rgba(0, 0, 255, 0.5)', '#0000ff80'),
                            ('hsl(120, 100%, 50%)', '#00ff00'), ('hsl(0deg 0% 100%)', '#ffffff')):
            with self.subTest(typed):
                head = self.value(['color-page-select keyword', f'color-page-set keyword {typed}'])
                self.assertEqual(head[2], want)
                self.assertEqual(head[3], '1')

    def test_save_writes_a_copy_that_becomes_the_theme(self):
        out = self.run_page(['color-page-set keyword #ff0000', 'color-page-set bg rgb(1, 2, 3)', 'wait 100',
                             'color-page-save', 'wait 100', 'print-color-page'])
        theme, sel, value, dirty, *_ = self.heads(out)[-1]
        self.assertEqual(dirty, '0')
        self.assertTrue(theme.endswith('-custom'), theme)
        saved = self.work / f'config/flint/themes/{theme}.theme'
        text = saved.read_text(encoding='utf-8')
        self.assertRegex(text, r'(?m)^name = .+ \(custom\)$')
        self.assertRegex(text, r'(?m)^bg +=\s#010203$')
        self.assertRegex(text, r'\[syntax\]\n(?:.*\n)*?keyword +=\s#ff0000\n')
        parser = configparser.ConfigParser(interpolation=None, strict=False)
        parser.read(self.config, encoding='utf-8')
        self.assertIn(theme, {parser.get('ui', k, fallback='') for k in ('theme', 'dark_theme', 'light_theme')})
        # opened again, the page edits the copy and its file has the colors
        again = self.value(['color-page-select keyword'])
        self.assertEqual((again[0], again[2], again[3]), (theme, '#ff0000', '0'))

    def test_saving_a_users_theme_writes_it_in_place(self):
        themes = self.work / 'config/flint/themes'
        themes.mkdir(parents=True)
        (themes / 'mine.theme').write_text('name = Mine\nkind = dark\nbg = #101010\nfg = #e0e0e0\n', encoding='utf-8')
        self.config.write_text(BASE + '[ui]\ntheme = mine\ndark_theme = mine\n', encoding='utf-8')
        out = self.run_page(['color-page-set fg #abcdef', 'color-page-save', 'wait 100', 'print-color-page'])
        self.assertEqual(self.heads(out)[-1][0], 'mine')
        text = (themes / 'mine.theme').read_text(encoding='utf-8')
        self.assertIn('name = Mine\n', text)
        self.assertRegex(text, r'(?m)^fg +=\s#abcdef$')
        self.assertFalse((themes / 'mine-custom.theme').exists())

    def test_revert_and_undo(self):
        before = self.value(['color-page-select string'])
        head = self.value(['color-page-select string', 'color-page-set string #ff00ff', 'color-page-revert'])
        self.assertEqual((head[2], head[3]), (before[2], '0'))

    def test_a_preview_part_chooses_its_key(self):
        out = self.run_page(['color-page-select keyword', 'wait 100', 'print-color-page'])
        click = self.where(out, 'sample string')
        head = self.value(['color-page-select keyword', 'wait 100', f'click {click}'])
        self.assertEqual(head[1], 'string')

    def test_the_picker_fields(self):
        out = self.run_page(['color-page-select keyword', 'color-page-picker', 'color-page-format hsl', 'wait 100',
                             'print-color-page'])
        head = self.heads(out)[-1]
        self.assertEqual((head[4], head[5]), ('1', 'hsl'))
        self.assertEqual(len([l for l in out if l.startswith('text ')]), 3)
        light = self.where(out, 'field L %')
        out = self.run_page(['color-page-select keyword', 'color-page-picker', 'color-page-format hsl', 'wait 100',
                             f'click {light}', 'key ctrl+a', 'type 100', 'key Return', 'wait 100', 'print-color-page'])
        self.assertEqual(self.heads(out)[-1][2], '#ffffff')
        # the Hex field takes any notation
        out = self.run_page(['color-page-select keyword', 'color-page-picker', 'wait 100', 'print-color-page'])
        hexf = self.where(out, 'field Hex, rgb(), rgba() or hsl()')
        out = self.run_page(['color-page-select keyword', 'color-page-picker', 'wait 100', f'click {hexf}',
                             'key ctrl+a', 'type rgb(0, 128, 255)', 'key Return', 'wait 100', 'print-color-page'])
        self.assertEqual(self.heads(out)[-1][2], '#0080ff')

    def test_the_square_sets_saturation_and_brightness(self):
        out = self.run_page(['color-page-select keyword', 'color-page-picker', 'wait 100', 'print-color-page'])
        x, y, w, h = map(int, AT.match(next(l for l in reversed(out) if l.startswith('square at='))).groups()[1:])
        head = self.value(['color-page-select keyword', 'color-page-picker', 'wait 100', f'click {x} {y + h - 1}'])
        self.assertEqual(head[2], '#000000')            # the bottom is black whatever the hue

    def test_closing_unsaved_puts_the_file_back(self):
        before = self.value(['color-page-select number'])
        head = self.value(['color-page-select number', 'color-page-set number #00ffee', 'wait 100', 'cmd close_tab',
                           'wait 200', 'color-page', 'wait 100', 'color-page-select number'])
        self.assertEqual((head[2], head[3]), (before[2], '0'))

    def test_interface_keys_show_their_component(self):
        out = self.run_page(['color-page-select status', 'wait 100', 'print-color-page'])
        names = [AT.match(l).group(1) for l in out if AT.match(l)]
        self.assertIn('pin status', names)
        self.assertIn('pin muted', names)
        self.assertNotIn('sample status', names)
        head = self.value(['color-page-select status', 'wait 100', f'click {self.where(out, "pin muted")}'])
        self.assertEqual(head[1], 'muted')

    def test_editor_keys_label_only_the_chosen_part(self):
        out = self.run_page(['color-page-select selection', 'wait 100', 'print-color-page'])
        pins = [AT.match(l).group(1) for l in out if AT.match(l) and l.startswith('pin ')]
        self.assertEqual(pins, ['pin selection'])

    def test_the_picker_closes_with_x_and_undoes(self):
        out = self.run_page(['color-page-select keyword', 'color-page-picker', 'wait 100', 'print-color-page'])
        close = self.where(out, 'button \u00d7')
        head = self.value(['color-page-select keyword', 'color-page-picker', 'wait 100', f'click {close}'])
        self.assertEqual(head[4], '0')
        before = self.value(['color-page-select keyword'])[2]
        x, y, w, h = map(int, AT.match(next(l for l in reversed(out) if l.startswith('square at='))).groups()[1:])
        out = self.run_page(['color-page-select keyword', 'color-page-picker', 'wait 100', f'click {x} {y + h - 1}',
                             'wait 100', 'print-color-page'])
        self.assertEqual(self.heads(out)[-1][2], '#000000')
        undo = self.where(out, 'button Undo')
        head = self.value(['color-page-select keyword', 'color-page-picker', 'wait 100', f'click {x} {y + h - 1}',
                           'wait 100', f'click {undo}'])
        self.assertEqual((head[2], head[3]), (before, '0'))


if __name__ == '__main__':
    unittest.main()
