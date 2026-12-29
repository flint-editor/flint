#!/usr/bin/env python3
"""Another editor's keys ([editor] keymap; Keyboard Shortcuts: Import from ...): every line of the four
keymaps names a command and makes a binding, a keymap's key runs its command over flint's own, the
user's [keys] win over the keymap's, and the commands change the setting and the bindings at once.

Runs the real editor headless with --script, as multicursor.py does.
"""
import unittest

import multicursor

DOC = multicursor.DOC


class KeymapImport(unittest.TestCase):
    setUp = multicursor.MultiCursor.setUp
    tearDown = multicursor.MultiCursor.tearDown
    configure = multicursor.MultiCursor.configure
    run_editor = multicursor.MultiCursor.run_editor
    docs = staticmethod(multicursor.MultiCursor.docs)

    def lines(self, text, actions):
        return self.run_editor(text, actions).splitlines()

    def keymap(self, name, keys=''):
        self.configure('keymap = %s\n' % name)
        if keys:
            config = self.work / 'config/flint/config'
            config.write_text(config.read_text(encoding='utf-8') + '[keys]\n' + keys, encoding='utf-8')

    def test_every_line_of_every_keymap_is_a_binding(self):
        for name in ('vscode', 'jetbrains', 'sublime', 'zed'):
            self.keymap(name)
            lines = [l for l in self.lines('a\n', ['print-keys']) if ' source=keymap ' in l]
            self.assertGreater(len(lines), 25, name)
            self.assertEqual([l for l in lines if 'refused' in l], [], name)
            self.assertTrue(all(' rank=3 ' in l for l in lines), name)

    def test_no_keymap_no_bindings(self):
        out = self.lines('a\n', ['print-keys'])
        self.assertEqual([l for l in out if ' source=keymap ' in l], [])

    def test_a_keymaps_key_runs_its_command(self):
        self.keymap('jetbrains')                         # Shift+Alt+Down: Move Line Down (flint: a cursor below)
        out = self.run_editor('a\nb\n', ['key ctrl+Home', 'key shift+alt+Down', *DOC])
        self.assertEqual(self.docs(out)[0], 'b\na\n')

    def test_the_users_keys_win_over_the_keymaps(self):
        self.keymap('jetbrains', 'shift+alt+Down = delete_line\n')
        out = self.run_editor('a\nb\n', ['key ctrl+Home', 'key shift+alt+Down', *DOC])
        self.assertEqual(self.docs(out)[0], 'b\n')

    def test_the_commands_import_and_drop_a_keymap(self):
        out = self.run_editor('a\nb\n', ['key ctrl+Home', 'cmd import_keys_jetbrains', 'key shift+alt+Down',
                                         *DOC, 'cmd import_keys_none', 'print-keys'])
        self.assertEqual(self.docs(out)[0], 'b\na\n')
        self.assertEqual([l for l in out.splitlines() if ' source=keymap ' in l], [])
        config = (self.work / 'config/flint/config').read_text(encoding='utf-8')
        self.assertIn('keymap = flint', config)

    def test_the_command_saves_the_setting(self):
        self.run_editor('a\n', ['cmd import_keys_zed'])
        self.assertIn('keymap = zed', (self.work / 'config/flint/config').read_text(encoding='utf-8'))

    def test_the_agents_panel_is_on_alt_t(self):
        out = self.lines('a\n', ['print-panels', 'key alt+t', 'print-panels', 'key alt+t', 'print-panels'])
        panels = [l for l in out if l.startswith('explorer=')]
        self.assertEqual([('agents=1' in l) for l in panels], [False, True, False])


if __name__ == '__main__':
    unittest.main()
