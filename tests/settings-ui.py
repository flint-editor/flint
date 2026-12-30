#!/usr/bin/env python3
"""Click every settings control, verify saved values, cancellation and limits.

Run against the native binary on each OS. A tall offscreen window makes every
row reachable without depending on wheel timing. Normal-height scrolling is
checked separately. No real user configuration or providers are used.
"""
import configparser
import http.server
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import threading
import unittest

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()
MOD = 'cmd' if sys.platform == 'darwin' else 'ctrl'
BAR = 40    # the panel bar down the window's left side (panelbar.s): the body starts after it
MID = BAR // 2    # the page's column is centred in the body, so it moves by half the bar
ROWS = []
for line in (ROOT / 'src/app/config.s').read_text(encoding='utf-8').splitlines():
    match = re.match(r'\s+SETTING(?:_ACTION)? \.Ls_(\w+), (\w+), (\w+)', line)
    if match:
        ROWS.append(match.groups())

# These values are the public settings contract, independent of UI step logic.
BOOLS = {
    'ui': 'follow_system sidebar agents_panel agents_view panel_full_width tooltips tab_cards breadcrumbs auto_hide_scrollbars',
    'editor': ('insert_spaces line_numbers highlight_line animate_disk_changes match_brackets '
               'indent_guides word_wrap whitespace cursor_blink smooth_caret auto_pairs '
               'scroll_past_end vim_mode '
               # language features
               'autocomplete complete_replace complete_commit_characters lightbulb format_on_type format_on_paste '
               # editor presentation
               'folding inline_complete color_swatches highlight_occurrences code_lens inlay_hints '
               'semantic_highlighting'),
    'files': 'trim_trailing_whitespace final_newline format_on_save restore_session restore_project',
    'agents': ('notify_end notify_waiting notify_background_only notify_badge notify_sound notify_bounce '
               'ctrl_enter_sends scroll_on_send timestamps focus_view '
               'attach_selection attach_open_file respect_gitignore autosave continue_after_restart'),
    'ai': 'enabled inline_suggestions',
    'claude': 'ide',                    # the bridge for claude in flint's terminal
    'git': 'enabled', 'updates': 'check',
    'testing': 'gutter',
    'debug': 'show_on_start inline_values keys_in_terminal confirm_tasks console_wrap console_format',
}
INTS = {
    ('files', 'format_on_save_timeout'): (250, 30000, 250),
    ('files', 'code_actions_on_save_timeout'): (250, 30000, 250),
    ('ui', 'scale'): (.5, 3., .1), ('ui', 'font_size'): (9, 24, 1),
    ('ui', 'sidebar_width'): (140, 600, 10), ('ui', 'agents_width'): (240, 900, 10),
    ('ui', 'scroll_sensitivity'): (.1, 10., .1), ('ui', 'fast_scroll_sensitivity'): (.1, 10., .1),
    ('editor', 'font_size'): (8, 40, 1), ('editor', 'line_height'): (1., 2.5, .05),
    ('editor', 'tab_width'): (1, 16, 1), ('terminal', 'font_size'): (8, 40, 1),
    ('editor', 'inline_complete_delay'): (0, 2000, 50),
    ('terminal', 'line_height'): (1., 2.5, .05),
    ('debug', 'console_line_height'): (1., 2.5, .05), ('agents', 'line_height'): (1., 2.5, .05), ('editor', 'hover_line_height'): (1., 2.5, .05),
    ('terminal', 'scrollback'): (0, 100000, 1000), ('terminal', 'height'): (80, 2000, 10),
    ('debug', 'console_lines'): (1000, 100000, 1000),
    ('debug', 'inline_values_lines'): (1, 500, 10),
    ('debug', 'frames_width'): (10, 80, 5),
    ('agents', 'idle_stop_minutes'): (0, 240, 5),
    ('ai', 'suggest_delay'): (100, 5000, 50),
    ('agents', 'archive_after_days'): (0, 365, 1),      # phase 6: the session list's
}
# Steppers with steps of their own: (initial, direction, expected). The agents panel's size: 0
# follows the interface (13 here), + from it goes past the interface's size, - from 8 back to it.
STEPS = {
    ('agents', 'font_size'): [(0, '+', 14), (8, '-', 0), (0, '-', 0), (32, '+', 32), (20, '-', 19),
                              (20, '+', 21), (5, '+', 9)],
}
STRINGS = {
    ('ui', 'font'): 'missing font café.ttf', ('editor', 'font'): 'missing mono café.ttf',
    ('files', 'exclude'): '.git hidden café',
    ('files', 'code_actions_on_save'): 'source.organizeImports source.fixAll',
    ('terminal', 'shell'): 'missing shell café', ('terminal', 'font'): 'missing term café.ttf',
    ('debug', 'font'): 'missing debug café.ttf', ('debug', 'console_font'): 'missing console café.ttf',
    ('editor', 'complete_triggers'): '. :: café', ('editor', 'complete_language_triggers'): 'Rust: . ::, C++: . ->',
    ('ai', 'default_agent'): 'agent café',
    ('remote', 'agent_binary'): '/opt/flint café/linux/flint',
    ('agents', 'font'): 'missing agents café.ttf',
    ('agents', 'terminal_command'): 'claude --model café',
    ('agents', 'local_url'): 'http://localhost:11434/v1',
    ('agents', 'local_model'): 'qwen2.5-coder:7b',
    ('agents', 'local_key'): 'sk-local café',
    ('agents', 'auto_ask'): 'git push,rm café',
}
CHOICES = {('editor', 'multi_cursor_paste'): ('spread', 'full'),
           ('editor', 'multi_cursor_modifier'): ('alt', 'ctrl'),
           ('ui', 'decorations'): ('auto', 'client', 'server'),
           ('git', 'diff_files'): ('all', 'one'),
           ('git', 'diff_layout'): ('unified', 'split'),
           ('git', 'merge_view'): ('inline', 'panes'),
           ('editor', 'semantic_underline'): ('solid', 'double', 'dotted', 'dashed', 'squiggly'),
           ('editor', 'bracket_style'): ('filled', 'box', 'underline'),
           ('git', 'commit_ai'): ('off', 'agent'),
           ('ai', 'suggest'): ('pause', 'asked'),
           ('updates', 'extensions'): ('install', 'check', 'off'),
           ('extensions', 'secrets'): ('system', 'memory', 'file'),
           ('editor', 'preview_layout'): ('split', 'full'),
           ('editor', 'keymap'): ('flint', 'vscode', 'jetbrains', 'sublime', 'zed'),
           ('editor', 'mermaid_renderer'): ('mmdc', 'mmdr'),
           ('agents', 'location'): ('panel', 'tab'),       # phase 4 task 13
           ('debug', 'layout'): ('sidebar', 'toolwindow')}


# Theme shows without Follow system dark mode, the dark and light mode's themes with it.
THEME_ROWS = {('ui', 'theme'): False, ('ui', 'dark_theme'): True, ('ui', 'light_theme'): True}


class SettingsUI(unittest.TestCase):
    def setUp(self):
        self.follow = True
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-settings-')
        self.work = Path(self.tmp.name).resolve()
        self.config = self.work / 'config/flint/config'
        self.config.parent.mkdir(parents=True)
        self.env = dict(os.environ, HOME=self.work.as_posix(),
                        XDG_CONFIG_HOME=(self.work / 'config').as_posix(),
                        XDG_STATE_HOME=(self.work / 'state').as_posix())

    def tearDown(self):
        self.tmp.cleanup()

    def configure(self, section='', key='', value=''):
        data = {'ui': {'sidebar': 'false', 'agents_panel': 'false'},
                'editor': {'cursor_blink': 'false'},
                'git': {'enabled': 'false', 'commit_ai': 'off'},
                'updates': {'check': 'false'},
                'files': {'restore_session': 'false', 'restore_project': 'false'}}
        if section:
            data.setdefault(section, {})[key] = str(value)
        self.follow = data['ui'].get('follow_system', 'true') == 'true'
        self.ai_off = data.get('ai', {}).get('enabled', 'true') == 'false'
        self.config.write_text(''.join('[' + s + ']\n' + ''.join(
            k + ' = ' + v + '\n' for k, v in values.items()) for s, values in data.items()),
            encoding='utf-8')

    def run_editor(self, actions, height=10800, width=1400):   # the whole page: every row (the merged lines' rows)
        script = self.work / 'actions.rsc'
        script.write_text('\n'.join(['cmd settings', *actions, 'quit']) + '\n', encoding='utf-8')
        result = subprocess.run([str(EXE), self.work.as_posix(), '--headless', f'{width}x{height}',
                                 '--scale', '1', '--script', script.as_posix()],
                                env=self.env, capture_output=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors='replace'))
        self.assertNotIn(b'unknown', result.stdout)
        return result.stdout.decode('utf-8')

    def value(self, section, key):
        config = configparser.ConfigParser(interpolation=None, strict=False)
        config.read(self.config, encoding='utf-8')
        return config.get(section, key)

    def shown(self, section, key):
        # [ai] enabled off: of everything AI only that switch is on the page
        if getattr(self, 'ai_off', False) and (
                section in ('agents', 'claude') or (section == 'ai' and key != 'enabled')
                or (section, key) in (('ui', 'agents_panel'), ('ui', 'agents_width'), ('ui', 'agents_view'),
                                      ('git', 'commit_ai'))):
            return False
        return THEME_ROWS.get((section, key), self.follow) == self.follow

    def row_y(self, section, key):
        y, previous = 268, None
        for sec, name, _ in ROWS:
            if not self.shown(sec, name):
                continue
            if sec != previous:
                y += 48
                previous = sec
            if (sec, name) == (section, key):
                return y + 32
            y += 72
        self.fail(f'unknown row {section}.{key}')

    def compact_row_y(self, section, key):
        y, previous = 268, None
        for sec, name, kind in ROWS:
            if not self.shown(sec, name):
                continue
            if sec != previous:
                y += 48
                previous = sec
            if (sec, name) == (section, key):
                return y + 88
            y += (80 + 32 * len(CHOICES[(sec, name)]) if kind == 'ST_CHOICE' else 112) + 8
        self.fail(f'unknown row {section}.{key}')

    def test_compact_rows_keep_strings_and_every_choice_reachable(self):
        for (section, key), value in STRINGS.items():
            with self.subTest(setting=f'{section}.{key}'):
                self.configure(section, key, 'original')
                y = self.compact_row_y(section, key)
                self.run_editor([f'click {240 + BAR} {y}', f'key {MOD}+a', 'type ' + value,
                                 'key Return'], width=480, height=18100)
                self.assertEqual(self.value(section, key), value)
        for (section, key), choices in CHOICES.items():
            for index, value in enumerate(choices):
                with self.subTest(setting=f'{section}.{key}', value=value):
                    self.configure()
                    y = self.compact_row_y(section, key) + index * 32
                    self.run_editor([f'click {240 + BAR} {y}'], width=480, height=18100)
                    self.assertEqual(self.value(section, key), value)

    def test_inventory_requires_cases_for_every_setting(self):
        expected = {(s, k) for s, names in BOOLS.items() for k in names.split()}
        expected |= set(INTS) | set(STEPS) | set(STRINGS) | set(CHOICES)
        expected |= set(THEME_ROWS) | {('ui', 'file_icons'), ('updates', 'check_now'),
                                       ('updates', 'check_extensions')}
        self.assertEqual(expected, {(s, k) for s, k, _ in ROWS})

    def test_every_boolean_toggles_both_ways(self):
        for section, names in BOOLS.items():
            for key in names.split():
                for initial in ('false', 'true'):
                    with self.subTest(setting=f'{section}.{key}', initial=initial):
                        # Keep panels closed when locating other controls.
                        self.configure(section, key, initial)
                        x = 1027 + MID
                        if section == 'ui' and key == 'sidebar' and initial == 'true':
                            x += 120
                        if section == 'ui' and key == 'agents_panel' and initial == 'true':
                            x -= 190
                        self.run_editor([f'click {x} {self.row_y(section, key)}'])
                        self.assertEqual(self.value(section, key),
                                         'true' if initial == 'false' else 'false')

    def test_every_stepper_increases_decreases_and_clamps(self):
        cases = {setting: [(minimum, '+', minimum + step), (maximum, '-', maximum - step),
                           (minimum, '-', minimum), (maximum, '+', maximum)]
                 for setting, (minimum, maximum, step) in INTS.items()}
        cases.update(STEPS)
        for (section, key), steps in cases.items():
            for initial, direction, expected in steps:
                with self.subTest(setting=f'{section}.{key}', value=initial, direction=direction):
                    self.configure(section, key, initial)
                    # Scale changes geometry before the first click.
                    scale = float(initial) if (section, key) == ('ui', 'scale') else 1.
                    bar = round(BAR * scale)
                    body = 1400 - bar
                    column = min(round(720 * scale), body - round(64 * scale))
                    compact = column < round(640 * scale)
                    if compact:
                        column = body - round(16 * scale)
                    right = bar + (body + column) // 2 - round(16 * scale)
                    x = right - round((14 if direction == '+' else 106) * scale)
                    y = round((self.compact_row_y(section, key) if compact else
                               self.row_y(section, key)) * scale)
                    self.run_editor([f'click {x} {y}'])
                    self.assertAlmostEqual(float(self.value(section, key)), expected, places=2)

    def test_every_string_commits_enter_cancels_escape_and_commits_blur(self):
        for (section, key), value in STRINGS.items():
            for finish, expected in [('key Return', value), ('key Escape', 'original'),
                                     (f'click {350 + MID} 90', value)]:
                with self.subTest(setting=f'{section}.{key}', finish=finish):
                    self.configure(section, key, 'original')
                    self.run_editor([f'click {900 + MID} {self.row_y(section, key)}', f'key {MOD}+a',
                                     'type ' + value, finish])
                    self.assertEqual(self.value(section, key), expected)

    def test_every_choice_segment(self):
        # Control widths place each click well inside its segment.
        widths = {('editor', 'multi_cursor_paste'): (108, 86),
                  ('editor', 'multi_cursor_modifier'): (42, 49),
                  ('ui', 'decorations'): (55, 55, 78),
                  ('git', 'diff_files'): (79, 73),       # "All files", "One file"
                  ('git', 'diff_layout'): (67, 96),      # "Unified", "Side by side"
                  ('git', 'merge_view'): (60, 100),      # "Inline", "Three panes"
                  ('editor', 'semantic_underline'): (52, 62, 60, 66, 76),
                  ('editor', 'bracket_style'): (56, 42, 84),     # "Filled", "Box", "Underline"
                  ('git', 'commit_ai'): (45, 109),
                  ('ai', 'suggest'): (108, 124),          # "After a pause", "Only when asked"         # "Off", "Default agent"
                  ('updates', 'extensions'): (67, 84, 45),
                  ('extensions', 'secrets'): (76, 70, 44),
                  ('editor', 'preview_layout'): (122, 154),      # "Beside the text", "In place of the text"
                  ('editor', 'keymap'): (46, 72, 84, 100, 44),   # "flint", "VS Code", "JetBrains", ...
                  ('editor', 'mermaid_renderer'): (136, 108),    # "mmdc (mermaid.js)", "mmdr (native)"
                  ('agents', 'location'): (78, 76),      # "Side panel", "Editor tab"
                  ('debug', 'layout'): (67, 90)}         # "Sidebar", "Tool window"
        for (section, key), options in CHOICES.items():
            for index, option in enumerate(options):
                with self.subTest(setting=f'{section}.{key}', option=option):
                    self.configure(section, key, options[(index + 1) % len(options)])
                    parts = widths[section, key]
                    x = 1044 + MID - sum(parts) + sum(parts[:index]) + parts[index] // 2
                    self.run_editor([f'click {x} {self.row_y(section, key)}'])
                    self.assertEqual(self.value(section, key), option)

    def test_multi_cursor_paste_survives_reload(self):
        self.configure('editor', 'multi_cursor_paste', 'full')
        y = self.row_y('editor', 'multi_cursor_paste')
        for x, value in ((900 + MID, 'spread'), (1001 + MID, 'full'), (900 + MID, 'spread')):
            self.run_editor([f'click {x} {y}'])
            self.assertEqual(self.value('editor', 'multi_cursor_paste'), value)

    def test_theme_button_preview_cancel_and_accept(self):
        self.configure('ui', 'follow_system', 'false')
        y = self.row_y('ui', 'theme')
        output = self.run_editor([f'click {1000 + MID} {y}', 'type rouge', 'key Down', 'print-state',
                                  'key Escape', 'print-state', f'click {1000 + MID} {y}',
                                  'type rouge light', 'key Return', 'print-state'])
        states = [line for line in output.splitlines() if line.startswith('tabs=')]
        self.assertIn('theme=rouge-light', states[0])
        self.assertIn('theme=flint-dark', states[1])
        self.assertIn('theme=rouge-light', states[2])
        self.assertEqual(self.value('ui', 'theme'), 'rouge-light')

    def test_file_icons_button_opens_the_icon_theme_list(self):
        y = self.row_y('ui', 'file_icons')
        output = self.run_editor([f'click {915 + MID} {y}', 'wait 50', 'print-palette', 'type none', 'key Return'])
        self.assertIn('Default (flint)', output)
        self.assertIn('None', output)
        self.assertEqual(self.value('ui', 'file_icons'), 'none')

    def test_dark_and_light_theme_buttons_pick_for_their_mode(self):
        # The system is dark: confirming a light mode pick keeps it as the fixed theme.
        self.configure()
        self.env['FLINT_APPEARANCE'] = 'dark'
        y = self.row_y('ui', 'light_theme')
        output = self.run_editor([f'click {1000 + MID} {y}', 'print-state', 'type rouge', 'key Down',
                                  'print-state', 'key Return', 'print-state'])
        states = [line for line in output.splitlines() if line.startswith('tabs=')]
        self.assertIn('theme=flint-light', states[0])
        self.assertIn('theme=rouge-light', states[1])
        self.assertIn('theme=rouge-light', states[2])
        self.assertEqual(self.value('ui', 'light_theme'), 'rouge-light')
        self.assertEqual(self.value('ui', 'dark_theme'), 'flint-dark')
        self.assertEqual(self.value('ui', 'theme'), 'rouge-light')
        self.assertEqual(self.value('ui', 'follow_system'), 'false')
        self.configure()
        output = self.run_editor([f'click {1000 + MID} {self.row_y("ui", "dark_theme")}', 'type zenburn',
                                  'key Return', 'print-state'])
        self.assertIn('theme=zenburn', output)
        self.assertEqual(self.value('ui', 'dark_theme'), 'zenburn')
        self.assertEqual(self.value('ui', 'light_theme'), 'flint-light')

    def test_follow_off_keeps_the_theme_shown(self):
        self.configure()
        self.env['FLINT_APPEARANCE'] = 'light'
        output = self.run_editor([f'click {1027 + MID} {self.row_y("ui", "follow_system")}', 'print-state',
                                  'print-appearance'])
        self.assertIn('theme=flint-light', output)
        self.assertEqual(self.value('ui', 'follow_system'), 'false')
        self.assertEqual(self.value('ui', 'theme'), 'flint-light')
        # the Theme row is back where the dark mode's theme was
        self.follow = False
        output = self.run_editor([f'click {1000 + MID} {self.row_y("ui", "theme")}', 'type zenburn',
                                  'key Return', 'print-state'])
        self.assertIn('theme=zenburn', output)
        self.assertEqual(self.value('ui', 'theme'), 'zenburn')

    def test_open_settings_file_button(self):
        self.configure()
        output = self.run_editor([f'click {995 + MID} 162', 'print-state', 'print-doc'])
        self.assertIn('active=config ', output)
        self.assertIn('[editor]', output)

    def test_scroll_reaches_last_row_and_returns_to_top(self):
        self.configure()
        shot = self.work / 'bottom.ppm'
        top = self.work / 'top.ppm'
        returned = self.work / 'returned.ppm'
        output = self.run_editor([f'move {900 + MID} 400', f'shot {top.as_posix()}',
                                  'scroll 10000', f'shot {shot.as_posix()}',
                                  'scroll -10000', 'wait 900', f'shot {returned.as_posix()}',
                                  f'click {995 + MID} 162', 'print-state'], height=700)
        self.assertNotEqual(top.read_bytes(), shot.read_bytes(), 'scroll never reached lower rows')
        self.assertEqual(top.read_bytes(), returned.read_bytes(), 'scroll never returned to top')
        self.assertIn('active=config ', output)

    def test_check_now_button_uses_local_release_fixture(self):
        self.configure()
        requests = []
        version = (ROOT / 'VERSION').read_bytes()
        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                requests.append(self.path)
                self.send_response(200)
                self.send_header('Content-Length', str(len(version)))
                self.end_headers()
                self.wfile.write(version)
            def log_message(self, *args):
                pass
        server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        self.env['FLINT_RELEASES_URL'] = f'http://127.0.0.1:{server.server_port}'
        try:
            output = self.run_editor([f'click {1000 + MID} {self.row_y("updates", "check_now")}',
                                      'wait-update', 'print-update'])
            self.assertIn('/latest/download/VERSION', requests)
            self.assertIn('desc=The latest version (checked just now)', output)
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


if __name__ == '__main__':
    unittest.main(verbosity=2)
