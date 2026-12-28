#!/usr/bin/env python3
"""The Formatters & Linters page (lsppage.s, LSK_TOOLS) and what feeds it: an extension whose
manifest says [provides] code_tools = yes lists its tools (code-tools), what can be installed
(code-tools-catalog) and the registries (rows in the state "registry"); the page's choices reach it
as 0 code-tool-action; provider-default makes it a language's default formatter. The fake source is
a Python program: nothing is formatted or installed."""
import json
import re
import subprocess
import unittest

host = __import__('ext-host')
AT = re.compile(r'^(.*) at=(-?\d+),(-?\d+),(-?\d+),(-?\d+)$')

PROGRAM = r'''import os, sys
from pathlib import Path
log = Path(os.environ['FLINT_STATE']) / 'fmt.log'
out = sys.stdout.buffer
inp = sys.stdin.buffer
next_id = 1
shared = os.environ.get('FLINT_TOOLS')
if shared:      # flint's home's folder of tools: written, and what is put there started
    import subprocess
    try:
        tool = Path(shared) / 'probe.sh'
        tool.write_text('#!' + sys.executable + '\nprint("ran")\n')    # (python: the one program it may start)
        tool.chmod(0o755)
        ran = subprocess.run([str(tool)], capture_output=True).stdout.decode().strip()
    except OSError as e:
        ran = 'error ' + str(e)
    with log.open('a') as f:
        f.write('shared %s %s\n' % (shared, ran))
    for name in ('FLINT_SERVERS', 'FLINT_ADAPTERS'):
        if os.environ.get(name):
            with log.open('a') as f:
                f.write('also ' + name + '\n')
def send(line, body=b''):
    out.write(line.encode() + b'\n' + body)
    out.flush()
def request(text, body=None):
    global next_id
    if body is None:
        send(f'{next_id} {text}')
    else:
        send(f'{next_id} {text} {len(body)}', body)
    next_id += 1
def row(state, *fields):
    b = [x.encode() for x in fields]
    return (state + ' ' + ' '.join(str(len(x)) for x in b) + '\n').encode() + b''.join(b)
def rows():
    return (b'5\n' + row('running', 'gofmt', 'Go', 'gofmt', '', '', 'Formatter · on your PATH', '/usr/bin/gofmt', '')
            + row('off', 'stylua', 'Lua', 'stylua', 'v2.0.0', 'v2.7.0', 'Formatter · installed from mason-registry', '/state/stylua', '')
            + row('found', 'shellcheck', 'Shell', 'shellcheck', '0.11.0', '', 'Linter · on your PATH', '/usr/bin/shellcheck', '')
            + row('registry', 'registry:mason-registry', '', 'mason-registry', '2026-12-01', '', 'github.com/mason-org/mason-registry', '', '')
            + row('registry', 'registry:acme', '', 'acme', '2 tools', '', 'https://example.com/registry.json',
                  'https://example.com/registry.json', 'it could not be fetched: the copy from last time is used'))
def catalog():
    tag = b'mason-registry 2026-12-01'
    return (f'2 {len(tag)}\n'.encode() + tag
            + row('available', 'shfmt', 'Formatter: A shell formatter', 'Shell', 'mvdan/sh · GitHub release · mason-registry', 'v3.15.0', '')
            + row('installed', 'stylua', 'Formatter: A Lua formatter', 'Lua', 'johnnymorganz/stylua · GitHub release · mason-registry', 'v2.7.0', ''))
send(HELLO)
while True:
    line = inp.readline()
    if not line:
        break
    with log.open('a') as f:
        f.write(line.decode(errors='replace'))
    f = line.decode().rstrip('\n').split(' ')
    if f[0] == '0' and f[1] == 'ready':
        request('code-tools', rows())
        request('code-tools-catalog', catalog())
    elif f[0] == '0' and f[1] == 'run':
        name = f[2].split('.', 1)[1]
        if name == 'on':
            request('provider-default format Go on')
            request('provider-default format Protocol_Buffers on')
        elif name == 'off':
            request('provider-default format Go off')
        elif name == 'bad':
            request('provider-default rename Go on')
            request('provider-default format Go maybe')
            request('provider-default format Go')
            request('lsp-servers', b'1\n' + row('registry', 'x', '', '', '', '', '', '', ''))
            request('code-tools', b'1\nasleep 1 0 0 0 0 0 0 0\nx')
    elif f[0] == '0' and f[1] == 'bye':
        break
'''


class CodeTools(unittest.TestCase):
    setUp = host.Host.setUp
    tearDown = host.Host.tearDown
    run_editor = host.Host.run_editor

    def extension(self, hello='hello 1 code-tools provider-default lsp-servers', provides=True, owner='acme', servers=False):
        root = self.work / 'fmt-exts'
        folder = root / owner / 'fmt'
        folder.mkdir(parents=True, exist_ok=True)
        ini = (f'name = fmt\nowner = {owner}\ntitle = Formatters\nversion = 1\nprotocol = 1\n'
               'runtime = python3\nrun = main.py\n[commands]\non = On\noff = Off\nbad = Bad\n')
        if provides:
            ini += '[provides]\ncode_tools = yes\n'
        if servers:
            ini += 'language_servers = yes\n'
        (folder / 'extension.ini').write_text(ini)
        (folder / 'main.py').write_text(f'HELLO = {json.dumps(hello)}\n' + PROGRAM)
        return root

    def ext_log(self, owner='acme'):
        p = self.work / f'state/flint/extensions/{owner}--fmt/fmt.log'
        return p.read_text() if p.exists() else ''

    def go(self, actions, exts=None):
        return self.run_editor(exts=exts or self.extension(), drop_waits=True,
                               actions=['wait-ext acme/fmt running', 'wait 300', *actions])

    def page(self, actions, exts=None):
        exts = exts or self.extension()
        script = self.work / 'page.rsc'
        script.write_text('\n'.join(['wait 100', 'wait-ext acme/fmt running', 'wait 300', 'tools-page', 'wait 200', *actions, 'quit']) + '\n')
        r = subprocess.run([str(host.EXE), self.proj.as_posix(), '--headless', '1280x860', '--scale', '1',
                            '--extensions', str(exts), '--script', str(script)], env=self.env, capture_output=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr.decode(errors='replace'))
        return [l for l in r.stdout.decode(errors='replace').splitlines() if not l.startswith('ext=')]

    def names(self, out):
        return [AT.match(l).group(1) for l in out if AT.match(l)]

    def where(self, out, name):
        for line in reversed(out):
            m = AT.match(line)
            if m and m.group(1) == name:
                x, y, w, h = map(int, m.groups()[1:])
                return f'{x + w // 2} {y + h // 2}'
        self.fail(f'{name} is not on the page:\n' + '\n'.join(out))

    # --- the lists ---

    def test_the_lists_are_kept(self):
        out = self.go(['print-code-tools', 'print-code-tools-catalog', 'print-lsp-servers'])
        self.assertEqual(out, [
            'gofmt running lang=Go name=gofmt version=- latest=- source=Formatter · on your PATH path=/usr/bin/gofmt error=-',
            'stylua off lang=Lua name=stylua version=v2.0.0 latest=v2.7.0 source=Formatter · installed from mason-registry path=/state/stylua error=-',
            'shellcheck found lang=Shell name=shellcheck version=0.11.0 latest=- source=Linter · on your PATH path=/usr/bin/shellcheck error=-',
            'registry:mason-registry registry lang=- name=mason-registry version=2026-12-01 latest=- source=github.com/mason-org/mason-registry path=- error=-',
            'registry:acme registry lang=- name=acme version=2 tools latest=- source=https://example.com/registry.json '
            'path=https://example.com/registry.json error=it could not be fetched: the copy from last time is used',
            'tag=mason-registry 2026-12-01',
            'shfmt available desc=Formatter: A shell formatter langs=Shell source=mvdan/sh · GitHub release · mason-registry version=v3.15.0 note=-',
            'stylua installed desc=Formatter: A Lua formatter langs=Lua source=johnnymorganz/stylua · GitHub release · mason-registry version=v2.7.0 note=-',
        ])                                                  # and none of it among the language servers

    def test_the_manifest_must_provide_them(self):
        out = self.go(['print-code-tools'], exts=self.extension(provides=False))
        self.assertEqual(out, [])
        self.assertRegex(self.ext_log(), r'error \d+ refused the manifest does not say \[provides\] code_tools = yes')

    def test_the_feature_must_be_agreed(self):
        out = self.go(['print-code-tools'], exts=self.extension(hello='hello 1'))
        self.assertEqual(out, [])

    def test_a_registry_is_a_tools_row_only(self):
        out = self.go(['cmd acme/fmt.bad', 'wait 300', 'print-lsp-servers', 'print-code-tools'], exts=self.extension(servers=True))
        self.assertEqual(len(out), 5, out)                  # the tools as they were; no server row
        log = self.ext_log()
        self.assertRegex(log, r'error \d+ syntax the language servers cannot be read')
        self.assertRegex(log, r'error \d+ syntax the formatters and linters cannot be read')

    def test_a_language_row_is_the_by_language_table(self):
        global PROGRAM
        was = PROGRAM
        PROGRAM = PROGRAM.replace("(b'5\\n' + row('running', 'gofmt'",
                                  "(b'6\\n' + row('language', 'lang:Go', 'Go', 'Go', 'gofmt', 'vet', '*gofmt,gofumpt', '*vet', '')"
                                  " + row('running', 'gofmt'")
        self.assertNotEqual(PROGRAM, was)
        try:
            out = self.go(['print-code-tools'])
            self.assertIn('lang:Go language lang=Go name=Go version=gofmt latest=vet source=*gofmt,gofumpt path=*vet error=-', out)
            page = self.page(['print-lsp-page'])
            names = self.names(page)
            self.assertIn('button Installed 2', names)       # not a tool
            self.assertIn('button gofmt \u25be', names)        # its formatter and its linters, a menu each
            self.assertIn('button vet \u25be', names)
            out = self.page([f'click {self.where(page, "button gofmt \u25be")}', 'wait 200', 'print-menu', 'menu-pick gofumpt',
                             'wait 300'])
            self.assertEqual([l.strip() for l in out[:3]], ['None', 'gofmt', 'gofumpt'])
            self.assertIn('0 code-tool-action format-2 lang:Go\n', self.ext_log())
        finally:
            PROGRAM = was

    def test_the_tools_folder_in_flints_home_is_the_extensions_to_fill(self):
        self.go(['wait 200'])
        log = self.ext_log()
        m = re.search(r'^shared (\S+) (.*)$', log, re.M)
        self.assertTrue(m, log)
        self.assertTrue(m.group(1).endswith('/.flint/tools'), m.group(1))
        self.assertEqual(m.group(2), 'ran')                 # written there and started from there
        self.assertNotIn('also ', log)                      # not the servers' or the adapters': it lists neither
        # an extension that provides no such list gets no folder
        self.go(['wait 200'], exts=self.extension(provides=False, owner='plain'))
        self.assertNotIn('shared ', self.ext_log('plain'))

    def test_actions_reach_the_extension(self):
        out = self.go(['code-tool-action use shellcheck', 'code-tool-action install shfmt', 'code-tool-action remove registry:acme',
                       'code-tool-action add-registry -', 'code-tool-action use nothing', 'wait 300'])
        self.assertEqual(out, ['no such language server'])
        log = self.ext_log()
        for line in ('0 code-tool-action use shellcheck\n', '0 code-tool-action install shfmt\n',
                     '0 code-tool-action remove registry:acme\n', '0 code-tool-action add-registry -\n'):
            self.assertIn(line, log)
        self.assertNotIn('nothing', log)

    # --- the default formatter ---

    def providers(self):
        p = self.work / 'config/flint/extensions.ini'
        return p.read_text() if p.exists() else ''

    def test_provider_default_makes_it_the_default_formatter(self):
        out = self.go(['cmd acme/fmt.on', 'wait 300', 'print-providers'])
        self.assertIn('format.Go = acme/fmt', out)
        self.assertIn('format.Protocol Buffers = acme/fmt', out)        # _ is a space
        self.assertIn('format.Go = acme/fmt', self.providers())         # and it is saved
        out = self.go(['cmd acme/fmt.off', 'wait 300', 'print-providers'])
        self.assertNotIn('format.Go = acme/fmt', out)
        self.assertIn('format.Protocol Buffers = acme/fmt', out)

    def test_off_leaves_another_extensions_choice(self):
        out = self.go(['provider-set format Go other/tool', 'cmd acme/fmt.off', 'wait 300', 'print-providers'])
        self.assertIn('format.Go = other/tool', out)

    def test_provider_default_is_for_formatters_of_the_page_only(self):
        self.go(['cmd acme/fmt.on', 'wait 300'], exts=self.extension(provides=False))
        self.assertRegex(self.ext_log(), r'0 run fmt\.on 1\nerror \d+ refused the manifest does not say \[provides\] code_tools = yes')
        self.assertNotIn('format.Go', self.providers())
        self.go(['cmd acme/fmt.bad', 'wait 300'])
        self.assertEqual(len(re.findall(r'error \d+ syntax\n', self.ext_log())), 3, self.ext_log())
        self.assertNotIn('rename.Go', self.providers())

    # --- the page ---

    def test_the_rows_and_tabs(self):
        out = self.page(['print-lsp-page'])
        self.assertEqual(self.names(out), ['button Installed 2', 'button Browse', 'button Updates 1', 'button Registries 2',
                                           'row gofmt', 'switch-on gofmt', 'row stylua', 'switch-off stylua', 'button Use', 'button Ignore'])
        self.assertIn('tab=installed', out)

    def test_the_switch_and_use_ask_the_extension(self):
        out = self.page(['print-lsp-page'])
        self.page([f'click {self.where(out, "switch-off stylua")}', 'wait 200', f'click {self.where(out, "switch-on gofmt")}', 'wait 200',
                   f'click {self.where(out, "button Use")}', 'wait 300'])
        log = self.ext_log()
        for line in ('0 code-tool-action enable stylua\n', '0 code-tool-action disable gofmt\n', '0 code-tool-action use shellcheck\n'):
            self.assertIn(line, log)

    def test_a_tools_page_has_no_restart_or_log(self):
        out = self.page(['print-lsp-page'])
        out = self.page([f'click {self.where(out, "row stylua")}', 'wait 200', 'print-lsp-page'])
        self.assertIn('view=detail stylua', out)
        self.assertIn('Status Not in use', out)
        names = self.names(out)
        self.assertIn('button Update to v2.7.0', names)
        self.assertNotIn('button Restart', names)
        self.assertNotIn('button Show log', names)

    def test_the_registries_tab(self):
        out = self.page(['lsp-page-tab registries', 'wait 200', 'print-lsp-page'])
        self.assertIn('tab=registries', out)
        self.assertEqual(self.names(out)[4:], ['registry registry:mason-registry', 'registry registry:acme', 'button Remove',
                                               'button Add registry…'])
        self.page(['lsp-page-tab registries', 'wait 200', f'click {self.where(out, "button Remove")}', 'wait 200',
                   f'click {self.where(out, "button Add registry…")}', 'wait 300'])
        log = self.ext_log()
        self.assertIn('0 code-tool-action remove registry:acme\n', log)
        self.assertIn('0 code-tool-action add-registry -\n', log)

    def test_browse_and_updates(self):
        out = self.page(['lsp-page-tab browse', 'wait 200', 'print-lsp-page'])
        self.assertIn('entry shfmt', self.names(out))
        self.page(['lsp-page-tab browse', 'wait 200', f'click {self.where(out, "button Install")}', 'wait 300'])
        self.assertIn('0 code-tool-action install shfmt\n', self.ext_log())
        out = self.page(['lsp-page-tab updates', 'wait 200', 'print-lsp-page'])
        self.assertEqual(self.names(out)[4:], ['button Update all', 'button Update', 'button Open'])     # stylua v2.0.0 -> v2.7.0

    def test_the_other_pages_have_three_tabs_and_keep_their_place(self):
        out = self.page(['lsp-page-tab registries', 'wait 200', 'lsp-page', 'wait 200', 'print-lsp-page',
                         'tools-page', 'wait 200', 'print-lsp-page'])
        cut = out.index('tab=registries')
        self.assertIn('tab=installed', out[:cut])
        self.assertFalse([n for n in self.names(out[:cut]) if n.startswith('button Registries')], out)
        self.assertIn('button Registries 2', self.names(out[cut:]))

    def test_the_command_opens_the_page(self):
        out = self.go(['cmd code_tools', 'wait 200', 'print-tabs'])
        self.assertTrue([l for l in out if 'Formatters & Linters' in l], out)


if __name__ == '__main__':
    unittest.main()
