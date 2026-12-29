#!/usr/bin/env python3
"""The hover card (docs/extensions/v1.1.md, "hover-query"): providers asked when the pointer rests
and with Show Hover, their texts in rank order after the diagnostics at the position, a v1
subscriber's answer, the grace period, the keyboard, the tooltip kept when nobody answers and nothing
lies there, and a card of diagnostics alone with a Copy button."""
import unittest

lang = __import__('langfeat-query')

RS = lang.RS     # fn main() {\n    let total = 1;\n    total + 1\n}\n


def hover(l1, c1, l2, c2, text):
    return f'{l1} {c1} {l2} {c2}\n{text}'


class Hover(lang.Lang):
    def test_fenced_code_uses_the_hover_cards_own_surface(self):
        config = self.work / 'config/flint/config'
        config.write_text(config.read_text().replace('[ui]\n',
                          '[ui]\nfollow_system = false\ntheme = turbo-pascal\n'))
        root = self.provider({'hello': 'hello 1 hover-query markdown',
                              'answers': {'hover-query': {'body': hover(0, 0, 0, 0,
                                  '```go\nfunc runCLI() int\n```\n\nRuns the command.')}}},
                             'hover = *.rs\n')
        shot = self.work / 'hover.ppm'
        out = self.run_lang(root, ['hover-at 2 10', 'wait 800', 'print-hover-card', f'shot {shot}'])
        self.assertTrue(any(line.startswith('card=shown') for line in out), out)
        self.assertFalse((0, 85, 85) in lang.host.ppm_colors(shot), 'code adds its own hover tint')

    def two(self, a='alpha text', b='beta text', extra_a=None):
        root = self.work / 'lang'
        spec_a = {'hello': 'hello 1 hover-query', 'answers': {'hover-query': {'body': hover(2, 9, 2, 14, a)}},
                  'run': {'diag': [['diagnostics 1 0 1 24', '2 9 2 14 warning unused\n']]}}
        if extra_a:
            spec_a.update(extra_a)
        self.provider(spec_a, 'hover = *.rs\n', name='alpha', root=root,
                      extra='[commands]\ndiag = Diagnose\n[subscribe]\nhover = *\n')
        self.provider({'hello': 'hello 1 hover-query', 'answers': {'hover-query': {'body': hover(0, 0, 0, 0, b)}}},
                      'hover = *.rs\n', name='beta', root=root)
        return root

    def cards(self, out):
        return [l for l in out if l.startswith('card=')]

    def sections(self, out):
        return [l for l in out if l.startswith('section ')]

    def run_two(self, root, actions):
        return self.run_editor(['wait-ext fake/alpha running', 'wait-ext fake/beta running', 'wait 200', *actions],
                               exts=root, files=('a.rs',))

    def test_diagnostics_first_then_providers_in_rank_order(self):
        root = self.two()
        out = self.run_two(root, ['cmd alpha.diag', 'wait 200', 'hover-at 2 10', 'wait 300', 'wait 400',
                                  'print-hover-card', 'print-tip'])
        card = self.cards(out)
        self.assertTrue(card and card[0].startswith('card=shown kind=pointer line=2 col=10'), out)
        self.assertEqual(self.sections(out), ['section diag: warning: unused', 'section ext fake/alpha: alpha text',
                                              'section ext fake/beta: beta text'], out)
        self.assertIn('tip=', out)              # the card took the tooltip's place
        log = self.lang_log(name='alpha')
        self.assertTrue(any(' hover-query 1 0 2 10 pointer -' in l for l in log), log)
        self.assertFalse(any(l.startswith('0 hover ') for l in log), log)   # hover-query instead of v1's event

    def test_only_text_under_the_pointer_asks(self):
        root = self.provider({'hello': 'hello 1 hover-query',
                              'answers': {'hover-query': {'body': hover(0, 0, 0, 0, 'total: i32')}}},
                             'hover = *.rs\n')
        # past line 2's end, on its indentation, below the last line: nothing asked, no card
        out = self.run_lang(root, ['hover-at 2 30', 'wait 800', 'print-hover-card',
                                   'hover-at 2 2', 'wait 800', 'print-hover-card',
                                   'hover-at 9 5', 'wait 800', 'print-hover-card'])
        cards = [l for l in out if l.startswith('card=')]
        self.assertEqual(len(cards), 3, out)
        self.assertFalse(any(l.startswith(('card=shown', 'card=asking')) for l in cards), out)
        self.assertFalse(any(' hover-query ' in l for l in self.lang_log()), self.lang_log())
        # and on the word, it does
        out = self.run_lang(root, ['hover-at 2 10', 'wait 800', 'print-hover-card'])
        self.assertTrue(any(l.startswith('card=shown kind=pointer line=2 col=10') for l in out), out)

    def test_a_slow_provider_keeps_no_elapsed_deadline(self):
        root = self.provider({'hello': 'hello 1 hover-query', 'answers': {'hover-query': {'silent': True}}},
                             'hover = *.rs\n')
        out = self.run_lang(root, ['hover-at 2 10', 'wait 700', 'wait 900', 'print-hover-card',
                                   'print-langfeat-waits'])
        self.assertTrue(any(l.startswith('card=asking') for l in out), out)
        self.assertIn(' hover=-1 ', out[-1])

    def test_a_new_rest_on_the_same_place_asks_again(self):
        root = self.two()
        out = self.run_two(root, ['hover-at 2 10', 'wait 300', 'wait 400', 'print-hover-card', 'move 500 590',
                                  'wait 300', 'wait 400', 'print-hover-card', 'hover-at 2 10', 'wait 300', 'wait 400',
                                  'print-hover-card'])
        cards = self.cards(out)
        self.assertTrue(cards[0].startswith('card=shown'), out)
        self.assertEqual(cards[1], 'card=none', out)
        self.assertTrue(cards[2].startswith('card=shown'), out)
        self.assertEqual(sum(1 for l in self.lang_log(name='alpha') if ' hover-query ' in l), 2)

    def test_a_more_exact_pattern_ranks_first(self):
        root = self.work / 'lang'
        self.provider({'hello': 'hello 1 hover-query', 'answers': {'hover-query': {'body': hover(0, 0, 0, 0, 'A')}}},
                      'hover = *\n', name='alpha', root=root)
        self.provider({'hello': 'hello 1 hover-query', 'answers': {'hover-query': {'body': hover(0, 0, 0, 0, 'Z')}}},
                      'hover = a.rs\n', name='zebra', root=root)
        out = self.run_editor(['wait-ext fake/alpha running', 'wait-ext fake/zebra running', 'wait 200', 'hover-at 2 10',
                               'wait 300', 'wait 500', 'print-hover-card'], exts=root, files=('a.rs',))
        self.assertEqual(self.sections(out), ['section ext fake/zebra: Z', 'section ext fake/alpha: A'], out)

    def test_markdown_renders_selects_and_copies(self):
        root = self.work / 'lang'
        self.provider({'hello': 'hello 1 hover-query markdown',
                       'answers': {'hover-query': {'body': hover(0, 0, 0, 0, '**bold** text')}}},
                      'hover = *.rs\n', name='alpha', root=root)
        out = self.run_editor(['wait-ext fake/alpha running', 'wait 200', 'key ctrl+i', 'wait 300', 'key ctrl+i',
                               'key ctrl+a', 'print-hover-card', 'key ctrl+c', 'key Escape', 'key ctrl+End',
                               'key ctrl+v', 'echo ===', 'print-doc'], exts=root, files=('a.rs',))
        self.assertIn('selected: bold text', out)
        doc = out[out.index('===') + 1:]
        self.assertIn('bold text', '\n'.join(doc), out)

    def test_plain_text_shows_as_it_is(self):
        root = self.work / 'lang'
        self.provider({'hello': 'hello 1 hover-query', 'answers': {'hover-query': {'body': hover(0, 0, 0, 0, '**x** [y]')}}},
                      'hover = *.rs\n', name='alpha', root=root)
        out = self.run_editor(['wait-ext fake/alpha running', 'wait 200', 'key ctrl+i', 'wait 300', 'key ctrl+i',
                               'key ctrl+a', 'print-hover-card'], exts=root, files=('a.rs',))
        self.assertIn('selected: **x** [y]', out)

    def card_actions(self, text, actions, markdown=False):
        root = self.work / 'lang'
        self.provider({'hello': 'hello 1 hover-query' + (' markdown' if markdown else ''),
                       'answers': {'hover-query': {'body': hover(0, 0, 0, 0, text)}}},
                      'hover = *.rs\n', name='alpha', root=root)
        return self.run_editor(['wait-ext fake/alpha running', 'wait 200', 'key ctrl+i', 'wait 300', 'key ctrl+i',
                                *actions], exts=root, files=('a.rs',))

    def test_a_plain_url_keeps_its_characters(self):
        out = self.card_actions('see https://example.com/a_b.c here', ['key ctrl+a', 'print-hover-card'])
        self.assertIn('selected: see https://example.com/a_b.c here', out)

    def test_copied_plain_indentation_is_ordinary_spaces(self):
        out = self.card_actions('one\n    two', ['key ctrl+a', 'key ctrl+c', 'print-hover-card', 'key Escape',
                                                 'key ctrl+End', 'key ctrl+v', 'echo ===', 'print-doc'])
        i = out.index('selected: one')
        self.assertEqual(out[i + 1], '    two', out)       # no no-break spaces
        doc = '\n'.join(out[out.index('===') + 1:])
        self.assertIn('one\n    two', doc)
        self.assertNotIn('\u00a0', doc)

    def test_a_long_code_line_wraps(self):
        # a code line wider than the card goes on in the rows under it: nothing to scroll sideways to
        out = self.card_actions('```\n' + 'x' * 300 + 'END\n```', ['print-hover-card', 'key Right', 'key Right',
                                                                    'print-hover-card'], markdown=True)
        self.assertEqual(len([l for l in out if l.startswith('card=shown')]), 2, out)
        self.assertFalse([l for l in out if l.startswith('sideways=')], out)

    def test_identical_texts_show_once_and_a_v1_answer_joins(self):
        root = self.two(a='same', b='same')
        self.provider({'hello': 'hello 1', 'hover_text': 'from v1'}, 'definition = *.go\n', name='gamma',
                      root=root, extra='[commands]\nstart = Start\n[subscribe]\nhover = *\n')
        out = self.run_editor(['wait-ext fake/alpha running', 'wait-ext fake/beta running', 'cmd gamma.start',
                               'wait 300', 'hover-at 2 10', 'wait 300', 'wait 500', 'print-hover-card'],
                              exts=root, files=('a.rs',))
        self.assertEqual(self.sections(out), ['section ext fake/alpha: same', 'section v1: from v1'], out)

    def test_the_card_stays_on_its_range_and_goes_after_the_grace(self):
        root = self.two()
        out = self.run_two(root, ['hover-at 2 10', 'wait 300', 'wait 400', 'print-hover-card', 'hover-at 2 13',
                                  'wait 600', 'print-hover-card', 'move 500 590', 'wait 100', 'print-hover-card',
                                  'wait 500', 'print-hover-card'])
        card = self.cards(out)
        self.assertTrue(card[0].startswith('card=shown'), out)
        self.assertTrue(card[1].startswith('card=shown kind=pointer line=2 col=10'), out)   # on its range
        self.assertTrue(card[2].startswith('card=shown'), out)    # leaving: the grace
        self.assertEqual(card[3], 'card=none', out)

    def test_show_hover_focuses_and_escape_closes(self):
        root = self.two()
        out = self.run_two(root, ['key ctrl+Home', 'key Down', 'key End', 'key ctrl+i', 'wait 300',
                                  'print-hover-card', 'key ctrl+i', 'print-hover-card', 'key Down',
                                  'key Escape', 'print-hover-card'])
        card = self.cards(out)
        self.assertTrue(card[0].startswith('card=shown kind=invoked line=2 col=19 focused=0'), out)
        self.assertIn('focused=1', card[1])
        self.assertEqual(card[2], 'card=none')
        log = self.lang_log(name='beta')
        self.assertTrue(any(' hover-query 1 0 2 19 invoked -' in l for l in log), log)

    def test_typing_closes_and_nothing_to_show_says_so(self):
        root = self.provider({'hello': 'hello 1 hover-query', 'answers': {'hover-query': {'body': ''}}},
                             'hover = *.rs\n')
        out = self.run_lang(root, ['key ctrl+i', 'wait 300', 'print-hover-card', 'print-toast'])
        self.assertIn('card=none', out)
        self.assertIn('No hover information here', out[-1])
        root2 = self.two()
        out = self.run_two(root2, ['key ctrl+i', 'wait 300', 'print-hover-card', 'type x', 'print-hover-card'])
        card = self.cards(out)
        self.assertTrue(card[0].startswith('card=shown'), out)
        self.assertEqual(card[1], 'card=none')

    def test_next_problem_moves_and_shows_the_card(self):
        diag = '2 9 2 14 warning unused\n3 5 3 10 error bad\n'
        root = self.provider({'hello': 'hello 1', 'run': {'diag': [[f'diagnostics 1 0 2 {len(diag)}', diag]]}},
                             'definition = *.rs\n', extra='[commands]\ndiag = Diagnose\n')
        out = self.run_lang(root, ['cmd lang.diag', 'wait 200', 'key F8', 'wait 100', 'print-state', 'print-hover-card',
                                   'key Escape', 'key F8', 'print-state', 'key Escape', 'key F8', 'print-state',
                                   'key Escape', 'key shift+F8', 'print-state'])
        states = [l for l in out if l.startswith('tabs=')]
        self.assertIn('line=2 col=9', states[0])
        self.assertIn('section diag: warning: unused', out)
        self.assertIn('line=3 col=5', states[1])
        self.assertIn('line=2 col=9', states[2])       # around
        self.assertIn('line=3 col=5', states[3])

    def test_a_diagnostic_alone_shows_a_card_whose_copy_button_copies_it(self):
        diag = '2 9 2 14 error Cannot resolve module `x` (searched in /src)\n'
        root = self.provider({'hello': 'hello 1 hover-query', 'answers': {'hover-query': {'body': ''}},
                              'run': {'diag': [[f'diagnostics 1 0 1 {len(diag.encode())}', diag]]}},
                             'hover = *.rs\n', extra='[commands]\ndiag = Diagnose\n')
        out = self.run_lang(root, ['cmd lang.diag', 'wait 200', 'hover-at 2 10', 'wait 300', 'wait 900',
                                   'print-hover-card', 'print-tip'])
        card = self.cards(out)
        self.assertTrue(card and card[0].startswith('card=shown kind=pointer line=2 col=10'), out)
        self.assertEqual(self.sections(out)[:1], ['section diag: error: Cannot resolve module `x` (searched in /src)'], out)
        self.assertIn('tip=', out)              # the card, not the plain tooltip
        x, y = next(l for l in out if l.startswith('copy=')).split('=')[1].split()
        out = self.run_lang(root, ['cmd lang.diag', 'wait 200', 'hover-at 2 10', 'wait 300', 'wait 900',
                                   f'click {x} {y}', 'wait 100', 'key Escape', 'key ctrl+End', 'key ctrl+v',
                                   'echo ===', 'print-doc'])
        doc = '\n'.join(out[out.index('===') + 1:])
        self.assertIn('\nCannot resolve module `x` (searched in /src)', doc, out)
        self.assertNotIn('error: Cannot', doc, out)

    def test_a_short_code_block_keeps_its_line_whole(self):
        root = self.provider({'hello': 'hello 1 hover-query markdown',
                              'answers': {'hover-query': {'body': hover(0, 0, 0, 0, '```python\nUnknown\n```')}}},
                             'hover = *.rs\n')
        out = self.run_lang(root, ['key ctrl+i', 'wait 300', 'key ctrl+i', 'key ctrl+a', 'print-hover-card'])
        self.assertIn('selected: Unknown', out)       # the card as wide as the line: not "Unknow" and "n"

    def test_a_card_without_diagnostics_has_no_copy_button(self):
        root = self.provider({'hello': 'hello 1 hover-query', 'answers': {'hover-query': {'body': hover(0, 0, 0, 0, 'plain')}}},
                             'hover = *.rs\n')
        out = self.run_lang(root, ['hover-at 2 10', 'wait 300', 'wait 400', 'print-hover-card'])
        self.assertTrue(any(l.startswith('card=shown') for l in out), out)
        self.assertFalse(any(l.startswith('copy=') for l in out), out)


SERVER = ('2 9 2 14\n<!--flint-hover\nname Server\nat 1 4 {project}/b.rs\nlink 2 tokc Config\n-->\n'
          '```go\ntype Server struct {\n\tConfig *Config\n}\n```\n\nServer is the HTTP server.')
CONFIG = ('<!--flint-hover\nname Config\nat 2 5 {project}/b.rs\nlink 1 tokt TLSOptions\n-->\n'
          '```go\ntype Config struct {\n\tTLS TLSOptions\n}\n```')
TLS = '<!--flint-hover\nname TLSOptions\n-->\n```go\ntype TLSOptions struct {}\n```'


class HoverLinks(lang.Lang):
    """hover-links: a hover answer names words of its code that open another card (hover-follow),
    the trail in the card's header, Back and Go to Definition."""

    def links(self, hello='hello 1 hover-query markdown hover-links'):
        (self.proj / 'b.rs').write_text('struct Server;\nstruct Config;\n', encoding='utf-8')
        return self.provider({'hello': hello, 'answers': {'hover-query': {'body': SERVER}},
                              'cards': {'tokc': CONFIG, 'tokt': TLS}}, 'hover = *.rs\n')

    def rows(self, out, word):
        return [l for l in out if l.startswith(word)]

    def test_a_link_opens_its_card_in_place_and_back_returns(self):
        out = self.run_lang(self.links(), [
            'hover-at 2 10', 'wait 800', 'print-hover-card',
            'hover-follow Config', 'wait 300', 'print-hover-card',
            'hover-follow TLSOptions', 'wait 300', 'print-hover-card',
            'hover-back', 'wait 100', 'print-hover-card',
            'hover-back', 'wait 100', 'print-hover-card'])
        self.assertEqual(self.rows(out, 'trail: '), ['trail: Server', 'trail: Server > Config',
                         'trail: Server > Config > TLSOptions', 'trail: Server > Config', 'trail: Server'], out)
        self.assertEqual(self.rows(out, 'links: '), ['links: Config', 'links: TLSOptions', 'links: TLSOptions',
                                                     'links: Config'], out)
        self.assertEqual(self.rows(out, 'level '), [
            'level 1: ```go\\ntype Config struct {\\n    TLS TLSOptions\\n}\\n```',
            'level 2: ```go\\ntype TLSOptions struct {}\\n```',
            'level 1: ```go\\ntype Config struct {\\n    TLS TLSOptions\\n}\\n```'], out)
        # the card followed into stays without the pointer on it, with the keyboard
        self.assertTrue(all(' focused=1' in l for l in self.rows(out, 'card=')[1:]), out)

    def test_go_to_definition_opens_where_the_card_says(self):
        out = self.run_lang(self.links(), ['hover-at 2 10', 'wait 800', 'hover-follow Config', 'wait 300',
                                           'hover-goto', 'wait 200', 'print-hover-card', 'print-state'])
        self.assertIn('card=none', out)
        self.assertTrue(any('b.rs' in l and ' line=2 ' in l for l in out if l.startswith('tabs=')), out)

    def test_a_link_followed_with_ctrl_opens_its_definition(self):
        out = self.run_lang(self.links(), ['hover-at 2 10', 'wait 800', 'hover-follow Config open', 'wait 300',
                                           'print-hover-card', 'print-state'])
        self.assertIn('card=none', out)
        self.assertTrue(any('b.rs' in l and ' line=2 ' in l for l in out if l.startswith('tabs=')), out)

    def test_the_keyboard_goes_back_and_to_the_definition(self):
        out = self.run_lang(self.links(), ['hover-at 2 10', 'wait 800', 'hover-follow Config', 'wait 300',
                                           'key BackSpace', 'wait 100', 'print-hover-card',
                                           'key Return', 'wait 200', 'print-state'])
        self.assertEqual(self.rows(out, 'trail: '), ['trail: Server'], out)
        self.assertTrue(any('b.rs' in l and ' line=1 ' in l for l in out if l.startswith('tabs=')), out)

    def test_without_the_feature_the_lines_are_a_hidden_comment(self):
        out = self.run_lang(self.links('hello 1 hover-query markdown'), ['hover-at 2 10', 'wait 1200',
                                                                        'print-hover-card', 'hover-follow Config'])
        self.assertTrue(self.rows(out, 'section ext'), out)
        self.assertFalse(self.rows(out, 'trail: ') + self.rows(out, 'links: '), out)


if __name__ == '__main__':
    unittest.main()
