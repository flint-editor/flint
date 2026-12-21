#!/usr/bin/env python3
"""The editor MCP server's language tools (src/app/edlsp.s): goToDefinition, findReferences, hover and
documentSymbols answered by the language providers about a file no tab holds, which flint opens hidden (the
providers hear it opened, then closed), and never in a tab. Tools are called in-process with edmcp-call
(edmcp.s); the HTTP transport is tests/acp.py's EditorMcpTest."""
import json
import unittest

lang = __import__('langfeat-query')
loc = lang.loc

B_RS = 'fn helper() {\n    let total = 2;\n}\nfn main() { helper(); }\n'
SYMS = ('2\n'
        '1 4 1 10 function 0 6 5\nhelper() {}'
        '2 9 2 14 variable 1 5 0\ntotal')


class EditorMcpLang(lang.Lang):
    def setUp(self):
        super().setUp()
        self.b = self.proj / 'b.rs'
        self.b.write_text(B_RS, encoding='utf-8')

    def prov(self):
        spec = {'hello': 'hello 1 definition references symbols hover-query navigation',
                'answers': {
                    'definition': {'body': '1\n' + loc('{project}/b.rs', 1, 4, 1, 10, 'fn helper() {')},
                    'references': {'body': '2\n' + loc('{project}/b.rs', 1, 4, 1, 10, 'fn helper() {')
                                   + loc('{project}/b.rs', 4, 13, 4, 19, 'fn main() { helper(); }')},
                    'symbols': {'body': SYMS},
                    'hover-query': {'body': '1 4 1 10\nfn helper()\n\nAdds two.'}}}
        return self.provider(spec, 'definition = *.rs\nreferences = *.rs\nsymbols = *.rs\nhover = *.rs\n')

    def empty(self):
        d = self.work / 'no-exts'
        d.mkdir(exist_ok=True)
        return d

    def answers(self, out):
        return [json.loads(l)['result'] for l in out if l.startswith('{"jsonrpc"')]

    def text(self, result):
        return result['content'][0]['text']

    def test_hidden_file_answers_without_a_tab(self):
        root = self.prov()
        b = self.b.as_posix()
        out = self.run_lang(root, [
            f'edmcp-call goToDefinition {{"filePath":"{b}","line":4,"character":14}}', 'wait 500',
            'print-edmcp-last',
            f'edmcp-call findReferences {{"filePath":"{b}","line":1,"character":5}}', 'wait 500',
            'print-edmcp-last',
            f'edmcp-call documentSymbols {{"filePath":"{b}"}}', 'wait 500', 'print-edmcp-last',
            f'edmcp-call hover {{"filePath":"{b}","line":1,"character":5}}', 'wait 500', 'print-edmcp-last',
            'print-edmcp', 'print-tabs'])
        defn, refs, syms, hover = self.answers(out)
        self.assertEqual(self.text(defn), f'{self.proj}/b.rs:1:4  fn helper() {{\n')
        self.assertIn(f'{self.proj}/b.rs:4:13  fn main() {{ helper(); }}', self.text(refs))
        self.assertEqual(self.text(syms), 'helper  function  1:4  () {}\n  total  variable  2:9\n')
        self.assertIn('Adds two.', self.text(hover))
        self.assertTrue(any(' hidden=1' in l for l in out), out)
        tabs = [l for l in out if l.startswith('tabs')]
        self.assertFalse(any('b.rs' in l for l in tabs), out)
        log = self.lang_log()
        self.assertTrue(any('opened' in l and 'b.rs' in l for l in log), log)
        # the column is turned into bytes and the request is the place asked about
        self.assertTrue(any(' definition ' in l and l.endswith(' 4 14 invoked -') for l in log), log)

    def test_bad_place_and_no_provider(self):
        a = (self.proj / 'a.rs').as_posix()
        out = self.run_editor([f'edmcp-call goToDefinition {{"filePath":"{a}","line":99,"character":1}}',
                               'print-edmcp-last',
                               f'edmcp-call goToDefinition {{"filePath":"{a}","line":1,"character":1}}',
                               'print-edmcp-last'], files=(), exts=self.empty())
        bad, none = self.answers(out)
        self.assertTrue(bad['isError'])
        self.assertIn('No language extension in flint answers definition', self.text(none))


if __name__ == '__main__':
    unittest.main()
