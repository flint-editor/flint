#!/usr/bin/env python3
"""Language servers an extension reports (feature lsp-servers): the list kept per extension, replaced
whole, refused when malformed or not provided, gone with its extension, and lsp-action sent back.
The fake source is a Python program; nothing starts a real language server."""
import json
import unittest

host = __import__('ext-host')

PROGRAM = r'''import os, sys
from pathlib import Path
log = Path(os.environ['FLINT_STATE']) / 'lsp.log'
out = sys.stdout.buffer
inp = sys.stdin.buffer
next_id = 1
def send(line, body=b''):
    out.write(line.encode() + b'\n' + body)
    out.flush()
def request(text, body):
    global next_id
    send(f'{next_id} {text} {len(body)}', body)
    next_id += 1
def row(state, *fields):
    b = [x.encode() for x in fields]
    return (state + ' ' + ' '.join(str(len(x)) for x in b) + '\n').encode() + b''.join(b)
def prow(state, pid, log, types, *fields):
    b = [x.encode() for x in fields] + [log.encode(), types.encode()]
    lens = [str(len(x)) for x in b]
    return (state + ' ' + ' '.join(lens[:8]) + f' {pid} ' + ' '.join(lens[8:]) + '\n').encode() + b''.join(b)
def procs():
    glog = Path(os.environ['FLINT_STATE']) / 'logs' / 'gopls.log'
    glog.parent.mkdir(exist_ok=True)
    glog.write_text('gopls: serving\n')
    return (b'2\n' + prow('running', os.getpid(), str(glog), '', 'gopls', 'Go', 'gopls', 'v0.17.1', '', 'golang/tools',
                          '/go/bin/gopls', '')
            + prow('off', 0, '', '', 'tsls', 'TypeScript', 'typescript-language-server', '4.3.3', '', 'npm', '', ''))
def rows():
    return (b'3\n' + row('running', 'gopls', 'Go', 'gopls', 'v0.17.1', 'v0.18.0', 'golang/tools', '/go/bin/gopls', '')
            + row('failed', 'tsls', 'TypeScript', 'typescript-language-server', '4.3.3', '', 'npm', '/bin/tsls',
                  'Could not find a valid TypeScript installation.')
            + row('found', 'pyright', 'Python', 'pyright', '1.1.390', '', '', '/opt/homebrew/bin/pyright-langserver', ''))
def entry(state, *fields):
    b = [x.encode() for x in fields]
    return (state + ' ' + ' '.join(str(len(x)) for x in b) + '\n').encode() + b''.join(b)
def catalog():
    tag = b'2026-12-09-top-helmet'
    return (f'2 {len(tag)}\n'.encode() + tag
            + entry('available', 'zls', 'Zig language server', 'Zig', 'zigtools/zls · GitHub release', '0.17.0', '')
            + entry('unsupported', 'marksman', 'Markdown', 'Markdown', 'artempyanykh/marksman · GitHub release', '2026-02-08',
                    'flint would not let the extension start marksman'))
send(HELLO)
while True:
    line = inp.readline()
    if not line:
        break
    with log.open('a') as f:
        f.write(line.decode(errors='replace'))
    f = line.decode().rstrip('\n').split(' ')
    if f[0] == '0' and f[1] == 'ready':
        request('lsp-servers', rows())
        if CATALOG:
            request('lsp-catalog', catalog())
        if DAP:
            request('dap-adapters', b'2\n' + row('idle', 'delve', 'Go', 'dlv', '1.22.0', '1.25.1', 'go-delve/delve', '/go/bin/dlv', '')
                    + row('missing', 'js-debug', 'JavaScript, TypeScript', 'js-debug', '', '1.104.0', 'microsoft/vscode-js-debug', '',
                          'js-debug is not installed'))
            tag = b'mason-registry dap'
            request('dap-catalog', f'1 {len(tag)}\n'.encode() + tag
                    + entry('available', 'codelldb', 'LLDB for C, C++ and Rust', 'C, C++, Rust', 'vadimcn/codelldb', '1.11.0', ''))
    elif f[0] == '0' and f[1] == 'run':
        name = f[2].split('.', 1)[1]
        if name == 'installing':
            request('lsp-servers', b'3\n' + row('installing', 'gopls', 'Go', 'gopls', 'v0.17.1', 'v0.18.0', 'golang/tools', '/go/bin/gopls', '')
                    + row('idle', 'clangd', 'C', 'clangd', '17.0.0', '23.1.0', 'llvm', '/usr/bin/clangd', '')
                    + row('missing', 'ty', 'Python', 'ty', '', '1.2.0', 'astral-sh/ty', '', 'ty is not on the PATH'))
        elif name == 'procs':
            request('lsp-servers', procs())
        elif name == 'badproc':
            request('lsp-catalog', b'1 0\navailable 1 0 0 0 0 0 0 0 0\nx')
            request('lsp-servers', b'1\nrunning 1 0 0 0 0 0 0 0 1\nx')
            request('lsp-servers', b'1\nrunning 1 0 0 0 0 0 0 0 99999999999 0 0\nx')
            request('lsp-servers', b'1\n' + prow('running', 1, 'a\nb', '', 'x', '', '', '', '', '', '', ''))
        elif name == 'shrink':
            request('lsp-servers', b'1\n' + row('off', 'gopls', 'Go', 'gopls', 'v0.18.0', '', 'golang/tools', '', ''))
        elif name == 'badcat':
            request('lsp-catalog', b'1 3\nab')
            request('lsp-catalog', b'1 0\nsleepy 1 0 0 0 0 0\nx')
        elif name == 'bad':
            request('lsp-servers', b'1\nrunning 1 0 0 0 0 0 0 0\n')
            request('lsp-servers', b'1\nasleep 1 0 0 0 0 0 0 0\nx')
            request('lsp-servers', b'2\n' + row('idle', 'x', '', '', '', '', '', '', '') + row('idle', 'x', '', '', '', '', '', '', ''))
            request('lsp-servers', b'1\n' + row('idle', 'a b', '', '', '', '', '', '', ''))
            request('lsp-servers', b'1\n' + row('idle', 'x', '', '', '', '', '', '', 'two\nlines'))
            request('lsp-servers', b'257\n')
    elif f[0] == '0' and f[1] == 'bye':
        break
'''


class LspServers(unittest.TestCase):
    setUp = host.Host.setUp
    tearDown = host.Host.tearDown
    run_editor = host.Host.run_editor

    def extension(self, hello='hello 1 lsp-servers', provides=True, catalog=True, dap=False):
        root = self.work / 'lsp-exts'
        folder = root / 'acme' / 'lsp'
        folder.mkdir(parents=True, exist_ok=True)
        ini = ('name = lsp\nowner = acme\ntitle = Language Server\nversion = 1\nprotocol = 1\n'
               'runtime = python3\nrun = main.py\n[commands]\nshrink = Shrink\nbad = Bad\nbadcat = Bad catalog\n'
               'procs = Processes\nbadproc = Bad processes\ninstalling = Installing\n')
        if provides:
            ini += '[provides]\nlanguage_servers = yes\n'
        if dap:
            ini += 'debug_adapters = yes\n' if provides else '[provides]\ndebug_adapters = yes\n'
        (folder / 'extension.ini').write_text(ini)
        (folder / 'main.py').write_text(f'HELLO = {json.dumps(hello)}\nCATALOG = {catalog}\nDAP = {dap}\n' + PROGRAM)
        return root

    def ext_log(self):
        p = self.work / 'state/flint/extensions/acme--lsp/lsp.log'
        return p.read_text() if p.exists() else ''

    def servers(self, out):
        return [l for l in out if l.split(' ', 1)[0] in ('gopls', 'tsls', 'pyright', 'x')]

    def test_the_list_is_kept(self):
        out = self.run_editor(exts=self.extension(), drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'print-lsp-servers'])
        self.assertEqual(self.servers(out), [
            'gopls running lang=Go name=gopls version=v0.17.1 latest=v0.18.0 source=golang/tools path=/go/bin/gopls error=-',
            'tsls failed lang=TypeScript name=typescript-language-server version=4.3.3 latest=- source=npm path=/bin/tsls '
            'error=Could not find a valid TypeScript installation.',
            'pyright found lang=Python name=pyright version=1.1.390 latest=- source=- '
            'path=/opt/homebrew/bin/pyright-langserver error=-'])
        self.assertIn('0 features lsp-servers\n', self.ext_log())

    def test_the_catalog_is_kept_and_installs_ask_the_extension(self):
        out = self.run_editor(exts=self.extension(), drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'print-lsp-catalog', 'lsp-action install zls', 'wait 300'])
        i = out.index('tag=2026-12-09-top-helmet')
        self.assertEqual(out[i + 1:i + 3], [
            'zls available desc=Zig language server langs=Zig source=zigtools/zls · GitHub release version=0.17.0 note=-',
            'marksman unsupported desc=Markdown langs=Markdown source=artempyanykh/marksman · GitHub release '
            'version=2026-02-08 note=flint would not let the extension start marksman'])
        self.assertIn('0 lsp-action install zls\n', self.ext_log())

    def test_a_malformed_catalog_changes_nothing(self):
        out = self.run_editor(exts=self.extension(), drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'cmd acme/lsp.badcat', 'wait 300', 'print-lsp-catalog'])
        self.assertIn('tag=2026-12-09-top-helmet', out)
        errors = [l for l in self.ext_log().splitlines() if l.startswith('error ')]
        self.assertEqual(errors, ['error 3 syntax the catalog cannot be read', 'error 4 syntax the catalog cannot be read'])

    def test_debug_adapters_are_a_list_of_their_own(self):
        out = self.run_editor(exts=self.extension(hello='hello 1 lsp-servers dap-adapters', dap=True), drop_waits=True,
                              actions=['wait-ext acme/lsp running', 'wait 300', 'print-dap-adapters', 'print-dap-catalog',
                                       'print-lsp-servers', 'dap-action update delve', 'dap-action install codelldb',
                                       'dap-action update gopls', 'wait 300'])
        self.assertIn('delve idle lang=Go name=dlv version=1.22.0 latest=1.25.1 source=go-delve/delve path=/go/bin/dlv error=-', out)
        self.assertIn('tag=mason-registry dap', out)
        self.assertIn('codelldb available desc=LLDB for C, C++ and Rust langs=C, C++, Rust source=vadimcn/codelldb version=1.11.0 note=-', out)
        self.assertEqual(len(self.servers(out)), 3)  # the servers stay apart
        self.assertIn('no such language server', out)  # gopls is no adapter
        log = self.ext_log()
        self.assertIn('0 dap-action update delve\n', log)
        self.assertIn('0 dap-action install codelldb\n', log)

    def debugger(self, section, hello='hello 1 lsp-servers dap-adapters'):
        exts = self.extension(hello=hello, dap=True)
        with (exts / 'acme/lsp/extension.ini').open('a') as f:
            f.write('[needs]\ndebug = yes\n' + section)
        (self.proj / '.flint').mkdir(exist_ok=True)
        (self.proj / '.flint/launch.ini').write_text('[Run]\ntype = fakepy\nprogram = a.txt\n')
        return exts

    def test_a_run_whose_adapter_is_missing_asks_to_download_it(self):
        # needs: what the adapter's install leaves; its program, sh, is there
        exts = self.debugger('[debugger.fakepy]\ntitle = Fake (debugpy)\nprogram = sh\n'
                             'args = ${adapters}/debugpy/adapter\nneeds = ${adapters}/debugpy/adapter/__main__.py\n'
                             'adapter = debugpy\n')
        out = self.run_editor(exts=exts, drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'debug-start Run', 'wait 500', 'print-dialog', 'print-debug',
            'print-console', 'dialog yes', 'wait 300', 'print-dialog'])
        self.assertIn('dialog=Fake (debugpy) is not installed.', out)
        self.assertTrue(any('Download' in l for l in out), out)
        self.assertFalse(any(l.startswith('session=') for l in out), out)  # nothing was started
        self.assertEqual(out[-1], 'dialog=none')
        # Download is the page's install, for an adapter with no row and no catalog entry
        self.assertIn('0 dap-action install debugpy\n', self.ext_log())

    def test_cancel_downloads_nothing_and_an_installed_adapter_is_not_asked_about(self):
        exts = self.debugger('[debugger.fakepy]\ntitle = Fake (debugpy)\nprogram = sh\nargs = ${adapters}/x\n'
                             'needs = ${adapters}/x\nadapter = debugpy\n')
        out = self.run_editor(exts=exts, drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'debug-start Run', 'wait 500', 'dialog no', 'wait 300'])
        self.assertNotIn('dap-action install', self.ext_log())
        home = self.work / '.flint/adapters'
        self.assertTrue(home.is_dir())  # flint made the folder for the extension
        (home / 'x').write_text('exit 0\n')
        out = self.run_editor(exts=exts, drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'debug-start Run', 'wait 500', 'print-dialog'])
        self.assertFalse(any('is not installed' in l for l in out), out)

    def test_a_missing_program_is_only_the_pages_when_the_debugger_has_no_needs(self):
        # no needs: the program is the adapter (dlv), and the page installs it
        exts = self.debugger('[debugger.fakepy]\ntitle = Fake\nprogram = no-such-adapter-program\nadapter = delve\n')
        out = self.run_editor(exts=exts, drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'debug-start Run', 'wait 500', 'print-dialog', 'dialog yes', 'wait 300'])
        self.assertIn('dialog=Fake (no-such-adapter-program) is not installed.', out)
        self.assertIn('0 dap-action install delve\n', self.ext_log())
        # with needs, a missing program (node, python) is not what the page installs: said, not asked
        exts = self.debugger('[debugger.fakepy]\ntitle = Fake\nprogram = no-such-adapter-program\nneeds = ${adapters}/x\n'
                             'adapter = js-debug\n')
        out = self.run_editor(exts=exts, drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'debug-start Run', 'wait 500', 'print-dialog'])
        self.assertIn('dialog=none', out)
        # an extension that lists no adapters is not asked to install one
        exts = self.debugger('[debugger.fakepy]\ntitle = Fake\nprogram = no-such-adapter-program\nadapter = delve\n',
                             hello='hello 1 lsp-servers')
        out = self.run_editor(exts=exts, drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'debug-start Run', 'wait 500', 'print-dialog'])
        self.assertIn('dialog=none', out)

    def test_debug_adapters_need_their_feature_and_provides(self):
        self.run_editor(exts=self.extension(dap=True), actions=['wait-ext acme/lsp running', 'wait 300'])
        self.assertIn('unknown no such request', self.ext_log())

    def test_a_new_list_replaces_the_old(self):
        out = self.run_editor(exts=self.extension(), drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'cmd acme/lsp.shrink', 'wait 300', 'wait 300',
            'print-lsp-servers'])
        self.assertEqual(self.servers(out), [
            'gopls off lang=Go name=gopls version=v0.18.0 latest=- source=golang/tools path=- error=-'])

    def test_malformed_lists_change_nothing(self):
        out = self.run_editor(exts=self.extension(), drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'cmd acme/lsp.bad', 'wait 300', 'wait 300',
            'print-lsp-servers'])
        self.assertEqual(len(self.servers(out)), 3)
        errors = [l for l in self.ext_log().splitlines() if l.startswith('error ')]
        self.assertEqual(errors, [f'error {i} syntax the language servers cannot be read' for i in range(3, 8)]
                         + ['error 8 toobig more than 256 language servers'])  # 1 the list, 2 the catalog)

    def test_a_row_may_name_its_process_and_log(self):
        out = self.run_editor(exts=self.extension(), drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'cmd acme/lsp.procs', 'wait 300', 'wait 300',
            'print-lsp-servers'])
        rows = self.servers(out)
        self.assertEqual(len(rows), 2, out)
        self.assertRegex(rows[0], r'^gopls running lang=Go name=gopls version=v0\.17\.1 latest=- source=golang/tools '
                                  r'path=/go/bin/gopls error=- pid=[1-9]\d* log=/\S+/logs/gopls\.log types=-$')
        self.assertEqual(rows[1], 'tsls off lang=TypeScript name=typescript-language-server version=4.3.3 latest=- '
                                  'source=npm path=- error=-')  # pid 0 and no log: as a row without them

    def test_malformed_processes_change_nothing(self):
        out = self.run_editor(exts=self.extension(), drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'cmd acme/lsp.badproc', 'wait 300', 'wait 300',
            'print-lsp-servers'])
        self.assertEqual(len(self.servers(out)), 3)
        errors = [l for l in self.ext_log().splitlines() if l.startswith('error ')]
        self.assertEqual(errors, ['error 3 syntax the catalog cannot be read']
                         + [f'error {i} syntax the language servers cannot be read' for i in range(4, 7)])

    def test_rows_go_with_their_extension(self):
        out = self.run_editor(exts=self.extension(), drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'ext-set acme/lsp stop', 'wait 1500', 'print-lsp-servers'])
        self.assertEqual(self.servers(out), [])

    def test_an_action_goes_to_the_extension(self):
        out = self.run_editor(exts=self.extension(), drop_waits=True, actions=[
            'wait-ext acme/lsp running', 'wait 300', 'lsp-action update gopls', 'lsp-action disable tsls',
            'lsp-action enable nosuch', 'wait 300'])
        self.assertIn('no such language server', out)
        log = self.ext_log()
        self.assertIn('0 lsp-action update gopls\n', log)
        self.assertIn('0 lsp-action disable tsls\n', log)

    def test_without_provides_or_feature_the_list_is_refused(self):
        self.run_editor(exts=self.extension(provides=False), actions=['wait-ext acme/lsp running', 'wait 300'])
        self.assertIn('error 1 refused the manifest does not say [provides] language_servers = yes', self.ext_log())
        import shutil
        (self.work / 'state/flint/extensions/acme--lsp/lsp.log').unlink()
        shutil.rmtree(self.work / 'lsp-exts')
        self.run_editor(exts=self.extension(hello='hello 1'), actions=['wait-ext acme/lsp running', 'wait 300'])
        self.assertIn('error 1 unknown no such request', self.ext_log())


if __name__ == '__main__':
    unittest.main()
