#!/usr/bin/env python3
"""When the completion list opens by itself ([editor] autocomplete, complete_triggers,
complete_language_triggers): a file a provider serves only after a trigger of the settings, a file
no provider serves with the file's own words, and nothing at all with autocomplete off."""
import unittest

lang = __import__('langfeat-query')
host = lang.host
TEXT = 'fn main() {\n    pr\n}\n'
WORDS = 'let printer = 1;\nlet process = 2;\nlet other = printer;\n\n'
CURSOR = ['key ctrl+Home', 'key Down', 'key End']
LAST = ['key ctrl+End']


def item(label, rng=(2, 5, 2, 7)):
    l1, c1, l2, c2 = rng
    return f'{l1} {c1} {l2} {c2} function {len(label.encode())} {len(label.encode())} 0 0\n{label}{label}'


def items(col=8):
    rng = (2, col, 2, col)
    return '2 0\n' + item('print', rng) + item('process', rng)


ITEMS = items()


class Triggers(lang.Lang):
    def setUp(self):
        super().setUp()
        (self.proj / 'a.rs').write_text(TEXT, encoding='utf-8')
        (self.proj / 'b.txt').write_text(WORDS, encoding='utf-8')

    def config(self, editor):
        base = host.CONFIG.replace('complete_triggers = server\n', '')   # the other tests' lists open as before
        (self.work / 'config/flint/config').write_text(base + '[editor]\n' + editor)

    def served(self, actions, triggers='. :', editor='', col=8):
        self.config(editor)
        self.n = getattr(self, 'n', 0) + 1
        root = self.provider({'hello': 'hello 1 complete', 'answers': {'complete': {'body': items(col)}}},
                             'complete = *.rs\ncomplete.triggers = ' + triggers + '\n',
                             root=self.work / f'lang{self.n}')
        return self.run_lang(root, [*CURSOR, *actions, 'wait 400', 'print-complete'])

    def asked(self):
        return [l.split()[-2:] for l in self.lang_log() if ' complete ' in l and l[0].isdigit()]

    def state(self, out):
        return next(l for l in reversed(out) if l.startswith('complete open='))

    def test_a_word_opens_no_list_in_a_served_file(self):
        out = self.served(['type int'])
        self.assertIn('open=0', self.state(out))
        self.assertEqual(self.asked(), [])

    def test_the_default_trigger_is_a_dot(self):
        out = self.served(['type .'])
        self.assertIn('labels=print|process', self.state(out))
        self.assertEqual(self.asked(), [['trigger', '.']])

    def test_the_list_follows_the_word_after_its_trigger(self):
        out = self.served(['type .', 'wait 300', 'type pro'])
        self.assertIn('shown=1', self.state(out))
        self.assertIn('labels=process', self.state(out))

    def test_a_providers_own_trigger_is_not_one_unless_the_settings_name_it(self):
        out = self.served(['type :'])
        self.assertIn('open=0', self.state(out))
        self.assertEqual(self.asked(), [])

    def test_a_trigger_the_provider_does_not_have_is_asked_as_invoked(self):
        out = self.served(['type @'], editor='complete_triggers = . @\n')
        self.assertIn('labels=print|process', self.state(out))
        self.assertEqual(self.asked(), [['invoked', '-']])

    def test_a_trigger_of_several_characters(self):
        out = self.served(['type :'], editor='complete_triggers = . ::\n')
        self.assertIn('open=0', self.state(out))
        out = self.served(['type ::'], editor='complete_triggers = . ::\n', col=9)
        self.assertIn('labels=print|process', self.state(out))

    def test_a_language_has_its_own_triggers(self):
        editor = 'complete_language_triggers = Go: ., rust : -> ::\n'
        out = self.served(['type .'], editor=editor)
        self.assertIn('open=0', self.state(out))
        out = self.served(['type ->'], editor=editor, col=9)
        self.assertIn('labels=print|process', self.state(out))

    def test_server_opens_the_list_as_the_provider_asks(self):
        out = self.served(['type in'], editor='complete_triggers = server\n', col=5)
        self.assertIn('open=', self.state(out))
        self.assertEqual(self.asked(), [['typed', '-']])
        out = self.served(['type :'], editor='complete_triggers = server\n')
        self.assertEqual(self.asked()[-1], ['trigger', ':'])

    def test_autocomplete_off_shows_nothing(self):
        out = self.served(['type .', 'wait 300', 'cmd complete'], editor='autocomplete = no\n')
        self.assertIn('open=0', self.state(out))
        self.assertEqual(self.asked(), [])

    def words(self, actions, editor=''):
        self.config(editor)
        return self.run_editor([*LAST, *actions, 'wait 400', 'print-complete', 'echo ===', 'print-doc'],
                               files=('b.txt',))

    def test_a_file_no_provider_serves_gets_its_own_words(self):
        out = self.words(['type pr'])
        self.assertIn('labels=printer|process', self.state(out))

    def test_the_words_follow_what_is_typed_and_close_when_none_begins_so(self):
        out = self.words(['type pr', 'wait 300', 'type i'])
        self.assertIn('labels=printer', self.state(out))
        self.assertIn('shown=1', self.state(out))
        out = self.words(['type pr', 'wait 300', 'type z'])
        self.assertIn('open=0', self.state(out))

    def test_a_word_goes_in_over_what_was_typed(self):
        out = self.words(['type pr', 'wait 300', 'key Down', 'key Return'])
        text = '\n'.join(out[out.index('==='):])
        self.assertIn('let other = printer;\n\nprocess\n', text)

    def test_a_file_of_another_kind_than_the_providers_gets_words(self):
        self.config('')
        root = self.provider({'hello': 'hello 1 complete', 'answers': {'complete': {'body': ITEMS}}},
                             'complete = *.rs\n')
        out = self.run_lang(root, [*LAST, 'type pr', 'wait 400', 'print-complete'], files=('b.txt',))
        self.assertIn('labels=printer|process', self.state(out))
        self.assertEqual(self.asked(), [])

    def test_autocomplete_off_shows_no_words(self):
        out = self.words(['type pr', 'wait 300', 'cmd complete'], editor='autocomplete = no\n')
        self.assertIn('open=0', self.state(out))


if __name__ == '__main__':
    unittest.main()
