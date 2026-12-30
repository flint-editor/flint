#!/usr/bin/env python3
"""Follow system dark mode: the theme for the system's mode at startup and when it changes, the
theme list saving for the mode in use, Toggle Light/Dark Theme, live config reloads, and configs
from before dark_theme and light_theme keeping their theme.

Headless, so the system's mode comes from FLINT_APPEARANCE at startup and from the `appearance`
script command later, as a platform reports it (tests/linux-appearance.py covers the real sources).
"""
import configparser
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()
BASE = ('[updates]\ncheck = false\n[git]\nenabled = false\n'
        '[files]\nrestore_session = false\nrestore_project = false\n'
        '[editor]\ncursor_blink = false\nauto_pairs = false\n')


class Appearance(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-appearance-')
        self.work = Path(self.tmp.name).resolve()
        (self.work / 'project').mkdir()
        self.config = self.work / 'config/flint/config'
        self.config.parent.mkdir(parents=True)

    def tearDown(self):
        self.tmp.cleanup()

    def run_editor(self, actions, config='', system=None):
        if config is not None:
            self.config.write_text(BASE + config, encoding='utf-8')
        env = dict(os.environ, HOME=self.work.as_posix(),
                   XDG_CONFIG_HOME=(self.work / 'config').as_posix(),
                   XDG_STATE_HOME=(self.work / 'state').as_posix())
        env.pop('FLINT_APPEARANCE', None)
        if system:
            env['FLINT_APPEARANCE'] = system
        script = self.work / 'actions.rsc'
        script.write_text('\n'.join([*actions, 'quit']) + '\n', encoding='utf-8')
        result = subprocess.run([str(EXE), (self.work / 'project').as_posix(), '--headless',
                                 '1000x700', '--scale', '1', '--script', script.as_posix()],
                                env=env, capture_output=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors='replace'))
        return [line for line in result.stdout.decode('utf-8').splitlines()]

    def states(self, *args, **kwargs):
        lines = self.run_editor(*args, **kwargs)
        return [dict(part.split('=', 1) for part in line.split())
                for line in lines if line.startswith('system=')]

    def saved(self):
        parser = configparser.ConfigParser(interpolation=None, strict=False)
        parser.read(self.config, encoding='utf-8')
        return {key: parser.get('ui', key) for key in
                ('follow_system', 'theme', 'dark_theme', 'light_theme')}

    def test_defaults_follow_the_system(self):
        for system, shown in ((None, 'flint-dark'), ('dark', 'flint-dark'), ('light', 'flint-light')):
            with self.subTest(system=system):
                state, = self.states(['print-appearance'], system=system)
                self.assertEqual(state, {'system': system or 'unknown', 'follow': '1',
                                         'theme': 'flint-dark', 'dark': 'flint-dark',
                                         'light': 'flint-light', 'shown': shown})

    def test_system_changes_switch_the_theme_live(self):
        states = self.states(['appearance light', 'print-appearance', 'appearance dark',
                              'print-appearance', 'appearance light', 'appearance unknown',
                              'print-appearance', 'appearance light', 'appearance light',
                              'print-appearance'],
                             config='[ui]\ndark_theme = zenburn\nlight_theme = rouge-light\n')
        self.assertEqual([s['shown'] for s in states],
                         ['rouge-light', 'zenburn', 'zenburn', 'rouge-light'])
        # without follow_system the mode changes nothing
        states = self.states(['appearance light', 'print-appearance', 'appearance dark',
                              'print-appearance'],
                             config='[ui]\nfollow_system = false\ntheme = moonlight\n', system='dark')
        self.assertEqual([s['shown'] for s in states], ['moonlight', 'moonlight'])

    def test_theme_list_saves_for_the_mode_in_use(self):
        for system, key in (('light', 'light_theme'), ('dark', 'dark_theme'), (None, 'dark_theme')):
            with self.subTest(system=system):
                states = self.states(['cmd select_theme', 'type chalk', 'key Return',
                                      'print-appearance'], system=system)
                self.assertEqual(states[0]['shown'], 'chalk')
                saved = self.saved()
                self.assertEqual(saved[key], 'chalk')
                self.assertEqual(saved['theme'], 'flint-dark')
                self.assertEqual(saved['follow_system'], 'true')
                other = 'dark_theme' if key == 'light_theme' else 'light_theme'
                self.assertEqual(saved[other], 'flint-' + other.split('_')[0])
        # without follow_system, theme
        self.states(['cmd select_theme', 'type chalk', 'key Return'],
                    config='[ui]\nfollow_system = false\n', system='light')
        self.assertEqual(self.saved(), {'follow_system': 'false', 'theme': 'chalk',
                                        'dark_theme': 'flint-dark', 'light_theme': 'flint-light'})

    def test_inactive_theme_choice_stays_after_confirmation_and_restart(self):
        for system, slot, choice in (('light', 'dark_theme', 'zenburn'),
                                      ('dark', 'light_theme', 'rouge-light')):
            with self.subTest(system=system):
                states = self.states(['cmd settings', 'type ui.' + slot, 'click 800 348',
                                      'type ' + choice.replace('-', ' '), 'print-appearance', 'key Return',
                                      'print-appearance', 'appearance ' + ('dark' if system == 'light' else 'light'),
                                      'print-appearance', 'appearance ' + system,
                                      'print-appearance'],
                                     config='[ui]\nsidebar = false\nagents_panel = false\n',
                                     system=system)
                self.assertEqual([s['shown'] for s in states],
                                 ['flint-' + slot.split('_')[0], *([choice] * 3)])
                self.assertEqual([s['follow'] for s in states], ['1', '0', '0', '0'])
                saved = self.saved()
                self.assertEqual(saved[slot], choice)
                self.assertEqual(saved['theme'], choice)
                self.assertEqual(saved['follow_system'], 'false')
                restarted, = self.states(['print-appearance'], config=None, system=system)
                self.assertEqual((restarted['shown'], restarted['follow']), (choice, '0'))

    def test_cancelling_inactive_theme_keeps_system_following(self):
        states = self.states(['cmd settings', 'type ui.dark_theme', 'click 800 348',
                              'type zenburn', 'print-appearance', 'key Escape', 'print-appearance',
                              'appearance dark', 'print-appearance'],
                             config='[ui]\nsidebar = false\nagents_panel = false\n', system='light')
        self.assertEqual([s['shown'] for s in states], ['flint-dark', 'flint-light', 'flint-dark'])
        self.assertTrue(all(s['follow'] == '1' and s['dark'] == 'flint-dark' for s in states))

    def test_theme_list_preview_escape_and_a_system_change_while_open(self):
        # Escape shows the settings' theme again; a mode change while the list is open waits for it
        states = self.states(['cmd select_theme', 'type rouge', 'key Down',
                              'print-appearance', 'appearance light', 'print-appearance',
                              'key Escape', 'print-appearance'], system='dark')
        self.assertEqual([s['shown'] for s in states], ['rouge-light', 'rouge-light', 'flint-light'])
        # Accepting after the system changed keeps the choice as a fixed theme, while still
        # saving the setting the list was opened for.
        states = self.states(['cmd select_theme', 'appearance light', 'type zenburn', 'key Return',
                              'print-appearance'], system='dark')
        self.assertEqual((states[0]['shown'], states[0]['follow']), ('zenburn', '0'))
        self.assertEqual(self.saved()['theme'], 'zenburn')
        self.assertEqual(self.saved()['dark_theme'], 'zenburn')
        self.assertEqual(self.saved()['light_theme'], 'flint-light')

    def test_toggle_light_dark_theme(self):
        lines = self.run_editor(['cmd toggle_light_dark_theme', 'print-toast', 'print-appearance'],
                                system='light')
        self.assertIn("toast=The theme follows the system's dark mode (Settings)", lines)
        self.assertIn('shown=flint-light', lines[-1])
        states = self.states(['cmd toggle_light_dark_theme', 'print-appearance',
                              'cmd toggle_light_dark_theme', 'print-appearance'],
                             config='[ui]\nfollow_system = false\ntheme = zenburn\n'
                                    'dark_theme = moonlight\nlight_theme = rouge-light\n')
        self.assertEqual([s['shown'] for s in states], ['rouge-light', 'moonlight'])
        self.assertEqual(self.saved()['theme'], 'moonlight')

    def test_old_configs_keep_their_theme(self):
        # (theme, system) -> dark_theme, light_theme. The theme goes to its kind's setting and to
        # the one for the system's mode, so nothing changes on screen.
        cases = {('zenburn', 'dark'): ('zenburn', 'flint-light'),
                 ('zenburn', 'light'): ('zenburn', 'zenburn'),
                 ('zenburn', None): ('zenburn', 'flint-light'),
                 ('rouge-light', 'light'): ('flint-dark', 'rouge-light'),
                 ('rouge-light', 'dark'): ('rouge-light', 'rouge-light'),
                 # the old default: the new defaults take over
                 ('flint-dark', 'light'): ('flint-dark', 'flint-light'),
                 # a theme flint does not have: the defaults
                 ('missing', 'dark'): ('flint-dark', 'flint-light')}
        for (theme, system), (dark, light) in cases.items():
            with self.subTest(theme=theme, system=system):
                state, = self.states(['print-appearance'], config=f'[ui]\ntheme = {theme}\n',
                                     system=system)
                self.assertEqual((state['dark'], state['light'], state['theme']), (dark, light, theme))
                if theme not in ('flint-dark', 'missing'):
                    self.assertEqual(state['shown'], theme)
                    self.assertEqual(self.saved()['dark_theme'], dark)
                    self.assertEqual(self.saved()['light_theme'], light)
        # A config that has the new keys is taken as it is
        state, = self.states(['print-appearance'], system='light',
                             config='[ui]\ntheme = zenburn\nlight_theme = flint-light\n')
        self.assertEqual((state['dark'], state['light'], state['shown']),
                         ('flint-dark', 'flint-light', 'flint-light'))

    def test_old_configs_wait_for_a_mode_reported_later(self):
        # X11's XSETTINGS is read with the window and a portal may answer late: the mode found then
        # gets the old theme too, so the screen stays the same
        states = self.states(['print-appearance', 'appearance light', 'print-appearance',
                              'appearance dark', 'appearance light', 'print-appearance'],
                             config='[ui]\ntheme = zenburn\n')
        self.assertEqual([(s['system'], s['shown']) for s in states],
                         [('unknown', 'zenburn'), ('light', 'zenburn'), ('light', 'zenburn')])
        self.assertEqual((self.saved()['dark_theme'], self.saved()['light_theme']), ('zenburn', 'zenburn'))
        # unless a theme was picked first
        states = self.states(['cmd select_theme', 'type chalk', 'key Return', 'appearance light',
                              'print-appearance'], config='[ui]\ntheme = zenburn\n')
        self.assertEqual((states[0]['dark'], states[0]['light'], states[0]['shown']),
                         ('chalk', 'flint-light', 'flint-light'))
        # a light theme, the mode light after all: the dark mode's setting is as when light was known
        # at once
        state, = self.states(['appearance light', 'print-appearance'],
                             config='[ui]\ntheme = rouge-light\n')
        self.assertEqual(state['shown'], 'rouge-light')
        self.assertEqual((self.saved()['dark_theme'], self.saved()['light_theme']),
                         ('flint-dark', 'rouge-light'))

    def test_escape_keeps_the_fallback_of_a_missing_theme(self):
        states = self.states(['print-appearance', 'cmd select_theme', 'type rouge', 'key Down',
                              'print-appearance', 'key Escape', 'print-appearance'],
                             config='[ui]\ndark_theme = nope\n')
        self.assertEqual([s['shown'] for s in states], ['flint-dark', 'rouge-light', 'flint-dark'])

    def test_unknown_theme_names_fall_back(self):
        state, = self.states(['print-appearance'], system='light',
                             config='[ui]\ndark_theme = nope\nlight_theme = nope\n')
        self.assertEqual(state['shown'], 'flint-light')
        state, = self.states(['print-appearance'], system='dark',
                             config='[ui]\ndark_theme = nope\nlight_theme = nope\n')
        self.assertEqual(state['shown'], 'flint-dark')
        # and when the system's mode changes to it while flint runs
        state, = self.states(['appearance light', 'print-appearance'], system='dark',
                             config='[ui]\nlight_theme = nope\n')
        self.assertEqual(state['shown'], 'flint-light')

    def test_leaving_the_theme_list_for_another_list(self):
        # a preview, or a change of the system's mode the open list held back, does not outlive it
        for actions, shown in ((['type rouge', 'key Down'], 'flint-dark'),
                               (['appearance light'], 'flint-light')):
            with self.subTest(actions=actions):
                state, = self.states(['cmd select_theme', *actions, 'cmd quick_open', 'key Escape',
                                      'print-appearance'], system='dark')
                self.assertEqual(state['shown'], shown)

    def edit_config(self, *lines):
        actions = ['cmd open_config', 'cmd select_all', 'key BackSpace']
        for line in (*lines, '[updates]', 'check = false'):
            actions += ['type ' + line, 'key Return']
        return actions + ['cmd save']

    def test_old_config_edited_to_the_old_default(self):
        # written in while flint runs, flint-dark is picked, not the old default left in the file
        states = self.states(['print-appearance', *self.edit_config('[ui]', 'theme = flint-dark'),
                              'print-appearance'], config='[ui]\ntheme = zenburn\n', system='dark')
        self.assertEqual([s['shown'] for s in states], ['zenburn', 'flint-dark'])

    def test_follow_system_turned_off_in_the_file(self):
        # theme becomes the theme shown, as in Settings
        states = self.states(['print-appearance',
                              *self.edit_config('[ui]', 'follow_system = false', 'theme = flint-dark',
                                                'light_theme = rouge-light'),
                              'print-appearance'],
                             config='[ui]\nlight_theme = rouge-light\n', system='light')
        self.assertEqual([s['shown'] for s in states], ['rouge-light', 'rouge-light'])
        self.assertEqual(states[1]['theme'], 'rouge-light')
        # unless theme was changed too
        states = self.states(['print-appearance',
                              *self.edit_config('[ui]', 'follow_system = false', 'theme = zenburn'),
                              'print-appearance'],
                             config='[ui]\nlight_theme = rouge-light\n', system='light')
        self.assertEqual([s['shown'] for s in states], ['rouge-light', 'zenburn'])

    def test_saving_the_config_applies_it(self):
        lines = ['cmd open_config', 'cmd select_all', 'key BackSpace']
        for line in ('[ui]', 'follow_system = true', 'dark_theme = moonlight',
                     'light_theme = chalk', '[updates]', 'check = false'):
            lines += ['type ' + line, 'key Return']
        states = self.states(['print-appearance', *lines, 'cmd save', 'print-appearance',
                              'appearance dark', 'print-appearance'],
                             config='[ui]\nfollow_system = false\ntheme = zenburn\n', system='light')
        self.assertEqual([s['shown'] for s in states], ['zenburn', 'chalk', 'moonlight'])
        self.assertEqual(states[1]['follow'], '1')


if __name__ == '__main__':
    unittest.main(verbosity=2)
