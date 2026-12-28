#!/usr/bin/env python3
"""The Language Servers page (lsppage.s): the rows a fake extension lists (feature lsp-servers), the
switch, a server's page with Update, Found on your PATH, Browse with its search and Install, Updates
with Update all. Each click must reach the extension as 0 lsp-action; the page draws what the
extension lists, so nothing changes on it by itself."""
import re
import subprocess
import unittest

servers = __import__('ext-lsp-servers')
host = servers.host

AT = re.compile(r'^(.*) at=(-?\d+),(-?\d+),(-?\d+),(-?\d+)$')


class LspPage(servers.LspServers):
    def page(self, actions, catalog=True, exts=None):
        """runs the editor at 1280x860 on the page and returns its output"""
        exts = exts or self.extension(catalog=catalog)
        script = self.work / 'page.rsc'
        script.write_text('\n'.join(['wait 100', 'wait-ext acme/lsp running', 'wait 300', 'lsp-page', 'wait 200',
                                     *actions, 'quit']) + '\n')
        r = subprocess.run([str(host.EXE), self.proj.as_posix(), '--headless', '1280x860', '--scale', '1',
                            '--extensions', str(exts), '--script', str(script)], env=self.env,
                           capture_output=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr.decode(errors='replace'))
        return [l for l in r.stdout.decode(errors='replace').splitlines() if not l.startswith('ext=')]

    def where(self, out, name):
        """the center of the last drawn element of that name (as print-lsp-page names it)"""
        for line in reversed(out):
            m = AT.match(line)
            if m and m.group(1) == name:
                x, y, w, h = map(int, m.groups()[1:])
                return f'{x + w // 2} {y + h // 2}'
        self.fail(f'{name} is not on the page:\n' + '\n'.join(out))

    def first_look(self):
        return self.page(['print-lsp-page'])

    def test_the_rows_and_tabs(self):
        out = self.first_look()
        names = [AT.match(l).group(1) for l in out if AT.match(l)]
        self.assertEqual(names, ['button Installed 2', 'button Browse', 'button Updates 1', 'row gopls',
                                 'switch-on gopls', 'row tsls', 'switch-on tsls', 'button Use', 'button Ignore'])
        self.assertIn('tab=installed', out)

    def test_the_switch_asks_the_extension(self):
        out = self.first_look()
        self.page([f'click {self.where(out, "switch-on gopls")}', 'wait 300'])
        self.assertIn('0 lsp-action disable gopls\n', self.ext_log())

    def test_a_row_opens_its_page_and_update_asks_for_it(self):
        listed = self.first_look()
        row = self.where(listed, "row gopls")
        page = self.page([f'click {row}', 'wait 200', 'print-lsp-page'])
        self.assertIn('view=detail gopls', page)
        self.assertIn('Newer version v0.18.0', page)
        self.assertIn('Status Running', page)
        out = self.page([f'click {row}', 'wait 200',
                         f'click {self.where(page, "button Update to v0.18.0")}', 'wait 300',
                         f'click {self.where(page, "button Restart")}', 'wait 300',
                         f'click {self.where(page, "back")}', 'wait 200', 'print-lsp-page'])
        log = self.ext_log()
        self.assertIn('0 lsp-action update gopls\n', log)
        self.assertIn('0 lsp-action restart gopls\n', log)
        self.assertEqual(out[-1].split(' at=')[0], 'button Ignore')  # back on the list

    def test_a_found_server_can_be_used_or_ignored(self):
        out = self.first_look()
        self.page([f'click {self.where(out, "button Use")}', f'click {self.where(out, "button Ignore")}', 'wait 300'])
        log = self.ext_log()
        self.assertIn('0 lsp-action use pyright\n', log)
        self.assertIn('0 lsp-action ignore pyright\n', log)

    def test_browse_searches_and_installs(self):
        out = self.page(['lsp-page-tab browse', 'wait 200', 'print-lsp-page'])
        self.assertIn('tab=browse', out)
        self.assertTrue(any(l.startswith('entry zls at=') for l in out))
        self.assertTrue(any(l.startswith('entry marksman at=') for l in out))
        self.assertEqual(sum(l.startswith('button Install at=') for l in out), 1)  # marksman is unsupported
        out = self.page(['lsp-page-tab browse', 'lsp-page-search MARK', 'wait 200', 'print-lsp-page'])
        self.assertFalse(any(l.startswith('entry zls') for l in out))
        self.assertTrue(any(l.startswith('entry marksman') for l in out))
        out = self.page(['lsp-page-tab browse', 'wait 200', 'print-lsp-page'])
        self.page(['lsp-page-tab browse', 'wait 200', f'click {self.where(out, "button Install")}', 'wait 300'])
        self.assertIn('0 lsp-action install zls\n', self.ext_log())

    def test_updates_lists_them_and_updates_all(self):
        out = self.page(['lsp-page-tab updates', 'wait 200', 'print-lsp-page'])
        self.assertTrue(any(l.startswith('button Open at=') for l in out))
        self.page(['lsp-page-tab updates', 'wait 200', f'click {self.where(out, "button Update all")}', 'wait 300'])
        log = self.ext_log()
        self.assertIn('0 lsp-action update gopls\n', log)
        self.assertNotIn('0 lsp-action update tsls\n', log)

    def test_an_update_rows_own_button_updates_it(self):
        out = self.page(['lsp-page-tab updates', 'wait 200', 'print-lsp-page'])
        self.page(['lsp-page-tab updates', 'wait 200', f'click {self.where(out, "button Update")}', 'wait 300'])
        self.assertIn('0 lsp-action update gopls\n', self.ext_log())

    def test_updates_leave_out_what_is_not_installed_and_what_installs(self):
        out = self.page(['cmd acme/lsp.installing', 'wait 400', 'lsp-page-tab updates', 'wait 200', 'print-lsp-page'])
        names = [AT.match(l).group(1) for l in out if AT.match(l)]
        self.assertIn('button Updates 2', names)            # gopls and clangd; ty is not installed
        self.assertEqual(names.count('button Open'), 2, out)
        self.assertIn('installing gopls', out)               # "Installing… · v0.17.1 -> v0.18.0"
        self.page(['cmd acme/lsp.installing', 'wait 400', 'lsp-page-tab updates', 'wait 200',
                   f'click {self.where(out, "button Update all")}', 'wait 300'])
        log = self.ext_log()
        self.assertIn('0 lsp-action update clangd\n', log)
        self.assertNotIn('0 lsp-action update gopls\n', log)  # on its way already
        self.assertNotIn('0 lsp-action update ty\n', log)
        # its page offers no second update while it installs
        out = self.page(['cmd acme/lsp.installing', 'wait 400', 'print-lsp-page'])
        page = self.page(['cmd acme/lsp.installing', 'wait 400', f'click {self.where(out, "row gopls")}', 'wait 200',
                          'print-lsp-page'])
        self.assertIn('Status Installing\u2026', page)
        self.assertFalse(any(l.startswith('button Update to') for l in page), page)

    def test_a_new_list_shows_at_once(self):
        out = self.page(['cmd acme/lsp.shrink', 'wait 400', 'print-lsp-page'])
        self.assertIn('switch-off gopls', ' '.join(out))
        self.assertNotIn('row tsls', ' '.join(out))

    def test_the_status_bar_names_the_files_server_and_opens_its_page(self):
        go = self.proj / 'main.go'
        go.write_text('package main\n')
        out = self.page([f'open {go.as_posix()}', 'wait 300', 'print-lsp-status'])
        line = [l for l in out if l.startswith('status ')][-1]
        self.assertTrue(line.startswith('status gopls at='), line)
        x, y, w, h = map(int, AT.match(line).groups()[1:])
        out = self.page([f'open {go.as_posix()}', 'wait 300', f'click {x + w // 2} {y + h // 2}', 'wait 300',
                         'print-lsp-page'])
        self.assertIn('view=detail gopls', out)
        out = self.page(['print-lsp-status'])  # a text file: no server for it
        self.assertIn('status none', out)

    def test_the_debug_adapters_page(self):
        exts = self.extension(hello='hello 1 lsp-servers dap-adapters', dap=True)
        out = self.page(['dap-page', 'wait 200', 'print-lsp-page'], exts=exts)
        names = [AT.match(l).group(1) for l in out if AT.match(l)]
        self.assertEqual(names, ['button Installed 2', 'button Browse', 'button Updates 1', 'row delve',
                                 'switch-on delve', 'row js-debug', 'switch-on js-debug'])
        row = self.where(out, "row delve")
        out = self.page(['dap-page', 'wait 200', f'click {row}', 'wait 200', 'print-lsp-page'], exts=exts)
        self.assertIn('view=detail delve', out)
        self.assertIn('Status Ready', out)
        self.page(['dap-page', 'wait 200', f'click {row}', 'wait 200',
                   f'click {self.where(out, "button Update to 1.25.1")}', 'wait 300',
                   'lsp-page', 'wait 200', 'print-lsp-page'], exts=exts)
        self.assertIn('0 dap-action update delve\n', self.ext_log())
        # each page keeps its own place: the servers' list is still the list
        out = self.page(['dap-page', 'lsp-page-tab browse', 'wait 200', 'lsp-page', 'wait 200', 'print-lsp-page',
                         'dap-page', 'wait 200', 'print-lsp-page'], exts=exts)
        tabs = [l for l in out if l.startswith('tab=')]
        self.assertEqual(tabs[-2:], ['tab=installed', 'tab=browse'])

    def test_a_running_servers_process_memory_and_log(self):
        out = self.page(['cmd acme/lsp.procs', 'wait 400', 'print-lsp-page'])
        proc = [l for l in out if l.startswith('proc ')]
        self.assertEqual(len(proc), 1, out)  # gopls runs; tsls is off: nothing for it
        self.assertRegex(proc[0], r'^proc pid [1-9]\d* · \d+(\.\d)? (KB|MB|GB)$')
        row = self.where(out, 'row gopls')
        page = self.page(['cmd acme/lsp.procs', 'wait 400', f'click {row}', 'wait 200', 'print-lsp-page'])
        self.assertTrue(any(re.match(r'^Process [1-9]\d*$', l) for l in page), page)
        self.assertTrue(any(re.match(r'^Memory \d+(\.\d)? (KB|MB|GB)$', l) for l in page), page)
        log = [l for l in page if l.startswith('Log ')]
        self.assertEqual(len(log), 1, page)
        self.assertTrue(log[0].endswith('/logs/gopls.log'), log)
        out = self.page(['cmd acme/lsp.procs', 'wait 400', f'click {row}', 'wait 200',
                         f'click {self.where(page, "button Show log")}', 'wait 300', 'print-tabs'])
        self.assertTrue(any('gopls.log' in l for l in out), out)
        self.assertNotIn('0 lsp-action log gopls\n', self.ext_log())  # opened by flint, not asked for
        # the one that is off: no process, no memory, no log
        listed = self.page(['cmd acme/lsp.procs', 'wait 400', 'print-lsp-page'])
        page = self.page(['cmd acme/lsp.procs', 'wait 400', f'click {self.where(listed, "row tsls")}', 'wait 200',
                          'print-lsp-page'])
        self.assertIn('view=detail tsls', page)
        self.assertFalse(any(l.startswith(('Process ', 'Memory ', 'Log ')) for l in page), page)

    def debug_extension(self):
        """an extension that declares the fake debugger (tests/dap/fakedap.py) and lists it on the Debug
        Adapters page with its type, so flint names the adapter's process while a session runs it"""
        root = self.work / 'dap-exts'
        folder = root / 'acme' / 'lsp'
        folder.mkdir(parents=True, exist_ok=True)
        fakedap = (host.ROOT / 'tests/dap/fakedap.py').as_posix()
        (folder / 'extension.ini').write_text(
            'name = lsp\nowner = acme\ntitle = Debug\nversion = 1\nprotocol = 1\nruntime = python3\nrun = main.py\n'
            '[needs]\ndebug = yes\n[provides]\ndebug_adapters = yes\n'
            f'[debugger.fake]\ntitle = Fake\nprogram = python3\nargs = -I {fakedap} --mode stderr\n'
            'attr.program = path\n')
        (folder / 'main.py').write_text(
            'HELLO = "hello 1 dap-adapters"\nCATALOG = False\nDAP = False\n' + servers.PROGRAM.replace(
                "request('lsp-servers', rows())",
                "request('dap-adapters', b'1\\n' + prow('idle', 0, '', 'fake', 'fake', 'C', 'fakedap', '1.0', '', '', '', ''))"))
        return root

    def test_a_running_adapters_process_memory_and_log(self):
        import json
        src = self.proj / 'a.c'
        src.write_text('int main(void) {\n    return 3;\n}\n')
        (self.proj / 'scenario.json').write_text(json.dumps({'steps': [
            {'file': src.as_posix(), 'line': 1, 'function': 'main', 'locals': {}},
            {'file': src.as_posix(), 'line': 2, 'function': 'main', 'locals': {}}], 'exitCode': 3}))
        (self.proj / '.flint').mkdir(exist_ok=True)
        (self.proj / '.flint/launch.ini').write_text('[Run]\ntype = fake\nprogram = scenario.json\n')
        exts = self.debug_extension()
        start = [f'open {src.as_posix()}', f'bp {src.as_posix()} 2', 'debug-start Run', 'dialog yes', 'wait-debug paused',
                 'dap-page', 'wait 300']
        # before a session: Ready, nothing about a process
        out = self.page(['dap-page', 'wait 300', 'print-dap-adapters', 'print-lsp-page'], exts=exts)
        self.assertIn('fake idle lang=C name=fakedap version=1.0 latest=- source=- path=- error=- pid=0 log=- types=fake',
                      out)
        self.assertFalse(any(l.startswith('proc ') for l in out), out)
        out = self.page([*start, 'print-dap-adapters', 'print-lsp-page'], exts=exts)
        row = [l for l in out if l.startswith('fake ')][-1]
        self.assertRegex(row, r'^fake running .* pid=[1-9]\d* log=- types=fake$')
        proc = [l for l in out if l.startswith('proc ')]
        self.assertEqual(len(proc), 1, out)
        self.assertRegex(proc[0], r'^proc pid [1-9]\d* · ')
        page = self.page([*start, f'click {self.where(out, "row fake")}', 'wait 200', 'print-lsp-page'], exts=exts)
        self.assertIn('Status In use', page)
        self.assertTrue(any(re.match(r'^Process [1-9]\d*$', l) for l in page), page)
        self.assertTrue(any(l.startswith('Memory ') for l in page), page)
        log = [l for l in page if l.startswith('Log ')]
        self.assertEqual(len(log), 1, page)
        self.assertTrue(log[0].endswith('/extensions/acme--lsp/logs/adapter-1.log'), log)
        path = log[0][4:]
        out = self.page([*start, f'click {self.where(out, "row fake")}', 'wait 200',
                         f'click {self.where(page, "button Show log")}', 'wait 300', 'print-tabs'], exts=exts)
        self.assertTrue(any('adapter-1.log' in l for l in out), out)
        from pathlib import Path
        self.assertIn('fakedap: started', Path(path).read_text())  # the adapter's error output

    def test_without_the_extension_the_page_says_what_to_install(self):
        import shutil
        out = self.page(['print-lsp-page'], exts=self.extension(provides=False))
        self.assertIn('view=list', out)
        self.assertFalse(any(AT.match(l) for l in out))
        shutil.rmtree(self.work / 'lsp-exts')

    # the protocol tests of ext-lsp-servers.py run with that file
    test_the_list_is_kept = test_a_new_list_replaces_the_old = test_malformed_lists_change_nothing = None
    test_rows_go_with_their_extension = test_an_action_goes_to_the_extension = None
    test_without_provides_or_feature_the_list_is_refused = None
    test_the_catalog_is_kept_and_installs_ask_the_extension = test_a_malformed_catalog_changes_nothing = None
    test_debug_adapters_are_a_list_of_their_own = test_debug_adapters_need_their_feature_and_provides = None


if __name__ == '__main__':
    unittest.main()
