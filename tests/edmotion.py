#!/usr/bin/env python3
"""Editor motions as commands (edmotion.s): by words and to the line's ends, bound to keys in the
config as on macOS (Option+arrows, Option+Backspace, Command+arrows selecting to the line's ends);
Duplicate Line Up; Expand Selection to Quotes and to Brackets, a press at a time outward.

Runs the real editor headless with --script, as multicursor.py does.
"""
import unittest

import multicursor

DOC = multicursor.DOC

LINE = 'x := f("ab cd", [1, (2, 3)])\n'


class EdMotion(unittest.TestCase):
    setUp = multicursor.MultiCursor.setUp
    tearDown = multicursor.MultiCursor.tearDown
    configure = multicursor.MultiCursor.configure
    run_editor = multicursor.MultiCursor.run_editor
    selections = staticmethod(multicursor.MultiCursor.selections)
    docs = staticmethod(multicursor.MultiCursor.docs)

    def at(self, col):
        return ['key ctrl+Home', *['key Right'] * (col - 1)]

    def test_expand_to_quotes(self):
        out = self.run_editor(LINE, [*self.at(10), 'cmd expand_to_quotes', 'print-selections',
                                     'cmd expand_to_quotes', 'print-selections',
                                     'cmd expand_to_quotes', 'print-selections'])
        sels = self.selections(out)
        self.assertEqual(sels[0], [((1, 9), (1, 14))])     # ab cd
        self.assertEqual(sels[1], [((1, 8), (1, 15))])     # "ab cd"
        self.assertEqual(sels[2], [((1, 8), (1, 15))])     # nothing more on the line

    def test_expand_to_quotes_backtick_over_lines(self):
        text = 'a := `one\ntwo`\nb := 1\n'
        out = self.run_editor(text, ['key ctrl+Home', 'key Down', 'key Right', 'cmd expand_to_quotes',
                                     'print-selections', 'cmd expand_to_quotes', 'print-selections',
                                     'key ctrl+End', 'key Up', 'cmd expand_to_quotes', 'print-selections'])
        sels = self.selections(out)
        self.assertEqual(sels[0], [((1, 7), (2, 4))])
        self.assertEqual(sels[1], [((1, 6), (2, 5))])
        self.assertEqual(sels[2][0][0], sels[2][0][1])      # outside any string: no selection

    def test_expand_to_brackets(self):
        cmds = []
        for _ in range(6):
            cmds += ['cmd expand_to_brackets', 'print-selections']
        sels = self.selections(self.run_editor(LINE, [*self.at(25), *cmds]))
        self.assertEqual(sels[0], [((1, 22), (1, 26))])    # 2, 3
        self.assertEqual(sels[1], [((1, 21), (1, 27))])    # (2, 3)
        self.assertEqual(sels[2], [((1, 18), (1, 27))])    # 1, (2, 3)
        self.assertEqual(sels[3], [((1, 17), (1, 28))])    # [1, (2, 3)]
        self.assertEqual(sels[4], [((1, 8), (1, 28))])     # "ab cd", [1, (2, 3)]
        self.assertEqual(sels[5], [((1, 7), (1, 29))])     # (...)

    def test_duplicate_line_up(self):
        out = self.run_editor('a\nb\n', ['key ctrl+Home', 'key Right', 'cmd duplicate_line_up', *DOC,
                                         'print-selections'])
        self.assertEqual(self.docs(out)[0], 'a\na\nb\n')
        self.assertEqual(self.selections(out)[0], [((1, 2), (1, 2))])

    def test_mac_keys_bound_to_the_commands(self):
        self.configure('[keys]\nalt+Left = cursor_word_left when editorFocus\n'
                       'alt+Right = cursor_word_right when editorFocus\n'
                       'alt+Backspace = delete_word_left when editorFocus\n'
                       'ctrl+Left = select_to_line_start when editorFocus\n'
                       'ctrl+Right = select_to_line_end when editorFocus\n')
        out = self.run_editor('    hello world\n', [
            'key ctrl+Home', 'key alt+Right', 'print-selections', 'key ctrl+Right', 'print-selections',
            'key End', 'key ctrl+Left', 'print-selections', 'key End', 'key alt+Left', 'print-selections',
            'key End', 'key alt+BackSpace', *DOC])
        sels = self.selections(out)
        self.assertEqual(sels[0], [((1, 10), (1, 10))])    # after "hello"
        self.assertEqual(sels[1], [((1, 10), (1, 16))])    # to the line's end
        self.assertEqual(sels[2], [((1, 16), (1, 5))])     # to its first letter
        self.assertEqual(sels[3], [((1, 11), (1, 11))])    # before "world"
        self.assertEqual(self.docs(out)[0], '    hello \n')

    def test_the_users_config_bindings_parse(self):
        # every binding in the settings repo's flint/config names a command and keys flint takes
        import pathlib
        cfg = pathlib.Path.home() / 'Desktop/text-editor-settings/flint/config'
        if not cfg.exists():
            self.skipTest('no settings repo')
        keys = cfg.read_text().split('[keys]', 1)[1]
        lines = [l for l in keys.splitlines() if '=' in l and not l.lstrip().startswith('#')
                 and ('alt+' in l or 'cmd+Left' in l or 'cmd+Right' in l or 'cmd+shift+L' in l or 'cmd+shift+R' in l)]
        self.configure('[keys]\n' + '\n'.join(lines) + '\n')
        out = self.run_editor(LINE, [*self.at(10), "key alt+apostrophe", 'print-selections',
                                     'key alt+bracketleft', 'print-selections', 'print-keys'])
        sels = self.selections(out)
        self.assertEqual(sels[0], [((1, 9), (1, 14))], out)
        self.assertEqual(sels[1], [((1, 8), (1, 28))], out)       # inside f(...)
        bound = [l for l in out.splitlines() if 'source=user' in l]
        self.assertEqual(len(bound), len(lines), out)
        self.assertFalse([l for l in bound if 'state=active' not in l], out)


if __name__ == '__main__':
    unittest.main()
