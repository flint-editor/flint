#!/usr/bin/env python3
"""The extension in flint for real, headless: Delve on a Go test at the cursor after a prelaunch
build task (launch.ini's before), debugpy in the project's virtual environment with the program
in flint's terminal, and lldb-dap on a C program. usage: tests/real.py FLINT (tests/run.sh runs it)

Each workflow is skipped with the reason when its tool is missing: dlv (on PATH or FLINT_TEST_DLV),
a python with debugpy in FLINT_TEST_PYTHON (linked as the project's .venv), cc and lldb-dap."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
FLINT = Path(sys.argv.pop(1) if len(sys.argv) > 1 else shutil.which('flint') or 'flint').resolve()
TARGET = {'darwin': 'macos-arm64', 'linux': 'linux-x86_64'}.get(sys.platform, 'windows-x64')
CONFIG = ('[ui]\nsidebar = false\nagents_panel = false\n[editor]\ncursor_blink = false\n'
          '[files]\nrestore_session = false\nrestore_project = false\n[updates]\ncheck = false\n'
          '[git]\nenabled = false\n')

TASKS = r'''import sys
out, inp = sys.stdout.buffer, sys.stdin.buffer
cmd = b'go vet ./... && echo vetted > vetted.txt'
task = b'build shell 5 %d 0 0\nBuild' % len(cmd) + cmd
out.write(b'hello 1 terminals tasks\n'); out.flush()
for line in inp:
    if line.startswith(b'0 ready '):
        body = b'1\n' + task
        out.write(b'1 tasks-set %d\n' % len(body) + body); out.flush()
    if line.startswith(b'0 bye'):
        break
'''


def tool_dlv():
    p = os.environ.get('FLINT_TEST_DLV') or shutil.which('dlv')
    return p if p and shutil.which('go') else None


def tool_python():
    p = os.environ.get('FLINT_TEST_PYTHON', 'python3')
    ok = subprocess.run([p, '-c', 'import debugpy'], capture_output=True).returncode == 0
    return shutil.which(p) if ok else None


def tool_js_debug():
    server = Path.home() / '.local/share/flint-js-debug/js-debug/src/dapDebugServer.js'
    return server.parent.parent if server.exists() and shutil.which('node') else None


def tool_lldb():
    if sys.platform == 'darwin':
        r = subprocess.run(['xcrun', '-f', 'lldb-dap'], capture_output=True, text=True)
        return r.returncode == 0 and shutil.which('cc')
    return shutil.which('lldb-dap') and shutil.which('cc')


class Real(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='flint-debug-ext-')
        cls.exts = Path(cls.tmp.name) / 'exts'
        ext = cls.exts / 'flint-editor/debug'
        (ext / 'bin').mkdir(parents=True)
        exe = 'debug-' + TARGET + ('.exe' if TARGET.startswith('windows') else '')
        subprocess.run(['go', 'build', '-o', str(ext / 'bin' / exe), '.'], cwd=ROOT, check=True,
                       env=dict(os.environ, CGO_ENABLED='0'))
        # what the release ships: the manifest, the icon, the templates in debug/ (tests/layout.sh)
        subprocess.run(['sh', str(ROOT / 'tests/layout.sh'), str(ext)], check=True)
        driver = cls.exts / 't/tasks'
        driver.mkdir(parents=True)
        (driver / 'extension.ini').write_text('name = tasks\nowner = t\ntitle = Tasks\nversion = 1\nprotocol = 1\n'
                                              'runtime = python3\nrun = main.py\non = startup\n'
                                              '[needs]\nterminal = run\n', encoding='utf-8')
        (driver / 'main.py').write_text(TASKS, encoding='utf-8')

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def setUp(self):
        self.work = Path(tempfile.mkdtemp(prefix='w-', dir=self.tmp.name)).resolve()
        self.proj = self.work / 'proj'
        (self.proj / '.flint').mkdir(parents=True)
        (self.work / 'config/flint').mkdir(parents=True)
        (self.work / 'config/flint/config').write_text(CONFIG, encoding='utf-8')
        # flint takes its PATH from a login shell in this HOME: the one running the tests, after
        # macOS's path_helper (which puts /etc/paths.d's folders, an old Go among them, first)
        (self.work / '.zprofile').write_text('export PATH="%s"\n' % os.environ.get('PATH', ''), encoding='utf-8')
        self.env = dict(os.environ, HOME=str(self.work), XDG_CONFIG_HOME=str(self.work / 'config'),
                        XDG_STATE_HOME=str(self.work / 'state'), XDG_DATA_HOME=str(self.work / 'data'))

    def run_flint(self, files, actions, timeout=240):
        script = self.work / 'actions.rsc'
        opens = ['open ' + str(self.proj / f) for f in files]
        script.write_text('\n'.join(['wait 100', *opens, *actions, 'quit']) + '\n', encoding='utf-8')
        r = subprocess.run([str(FLINT), str(self.proj), '--headless', '1000x600', '--scale', '1', '--extensions',
                            str(self.exts), '--script', str(script)], env=self.env, capture_output=True,
                           timeout=timeout)
        self.assertEqual(r.returncode, 0, r.stderr.decode(errors='replace'))
        return r.stdout.decode(errors='replace').splitlines()

    def field(self, line, name):
        for part in line.split(' '):
            if part.startswith(name + '='):
                return part[len(name) + 1:]
        return None

    def sessions(self, out):
        return [l for l in out if l.startswith('session=')]

    @unittest.skipUnless(tool_dlv(), 'needs go and dlv')
    def test_go_test_at_cursor_after_a_build_task(self):
        dlv = Path(tool_dlv())
        cache = Path(tempfile.gettempdir()) / 'flint-test-go'
        self.env.update(PATH=str(dlv.parent) + os.pathsep + self.env['PATH'], GOCACHE=str(cache / 'cache'),
                        GOPATH=str(cache / 'path'), GOFLAGS='-p=2')
        (self.proj / 'go.mod').write_text('module example.com/calc\n\ngo 1.21\n')
        (self.proj / 'calc.go').write_text('package calc\n\nfunc Add(a, b int) int {\n\ts := a + b\n\treturn s\n}\n')
        (self.proj / 'calc_test.go').write_text(
            'package calc\n\nimport "testing"\n\nfunc TestAdd(t *testing.T) {\n\tif Add(1, 2) != 3 {\n'
            '\t\tt.Fatal("add")\n\t}\n}\n\nfunc TestOther(t *testing.T) {\n\tt.Log("other")\n}\n')
        (self.proj / '.flint/launch.ini').write_text(
            '[Test at cursor]\ntype = go\nmode = test\nprogram = ${fileDir}\ntestAtCursor = yes\n'
            'args = -test.v\nbefore = build\n')
        out = self.run_flint(['calc_test.go'], [
            # the task provider (t/tasks) has sent its build task before the launch asks for it
            'wait-ext tasks running', 'wait 500',
            'wait 300', 'key ctrl+g', 'type 6', 'key Return', 'bp %s 4' % (self.proj / 'calc.go'),
            'debug-start Test at cursor', 'wait 800', 'print-dialog', 'dialog yes',     # the task provider
            'wait 8000', 'print-dialog', 'dialog yes',                                   # the Debug extension
            'wait-debug paused 120000', 'print-debug', 'print-stack', 'print-vars', 'bp-clear', 'debug-continue',
            'wait-debug ended 60000', 'print-debug', 'print-console'])
        dialogs = [l for l in out if l.startswith('dialog=')]
        self.assertEqual(dialogs, ['dialog=Let Tasks run programs in proj?', 'dialog=Let Debug run programs in proj?'], out)
        self.assertEqual((self.proj / 'vetted.txt').read_text().strip(), 'vetted')
        s = self.sessions(out)
        self.assertTrue(self.field(s[0], 'at').endswith('calc.go:4'), out)
        self.assertTrue(any(l.startswith('  frame 1 ') and 'TestAdd' in l for l in out), out)
        self.assertIn('  a = 1 : int', out)
        self.assertEqual(self.field(s[1], 'exit'), '0', out)
        self.assertTrue(any('--- PASS: TestAdd' in l for l in out), out)
        self.assertFalse(any('TestOther' in l for l in out), out)

    @unittest.skipUnless(tool_dlv(), 'needs go and dlv')
    def test_go_outside_a_module_is_refused(self):
        (self.proj / 'main.go').write_text('package main\n\nfunc main() {}\n')
        (self.proj / '.flint/launch.ini').write_text('[Launch package]\ntype = go\nprogram = ${fileDir}\n')
        out = self.run_flint(['main.go'], ['wait 300', 'debug-start Launch package', 'wait 3000', 'print-console'])
        self.assertTrue(any(l.startswith('error no Go module (go.mod) in ') for l in out), out)

    @unittest.skipUnless(tool_python(), 'needs a python with debugpy (FLINT_TEST_PYTHON)')
    def test_python_in_the_project_venv_and_the_terminal(self):
        # the project's .venv: the debugpy interpreter's own environment, or one made on it
        python = Path(tool_python())
        home = python.parent.parent
        if (home / 'pyvenv.cfg').exists():
            (self.proj / '.venv').symlink_to(home)
        else:
            subprocess.run([str(python), '-m', 'venv', '--system-site-packages', str(self.proj / '.venv')], check=True)
        venv = self.proj / '.venv/bin'
        (self.proj / 'ask.py').write_text("import sys\nname = input('name? ')\nprint('hello', name, sys.executable)\n")
        (self.proj / '.flint/launch.ini').write_text('[Current file]\ntype = python\nprogram = ${file}\n')
        out = self.run_flint(['ask.py'], ['wait 300', 'debug-start Current file', 'wait 3000', 'dialog yes',
                                         'wait-term name?', 'type flint', 'key Return', 'wait-term hello flint',
                                         'wait-debug ended 30000', 'print-term', 'print-debug'])
        self.assertTrue(any('hello flint' in l for l in out), out)
        # the program ran in the project's environment: sys.executable is in .venv/bin, as Linux
        # prints it, or where .venv links to, as macOS resolves it (lines wrap at the terminal's
        # width)
        m = re.search(r'hello flint (\S*?/bin/)python', ''.join(out))
        self.assertTrue(m, out)
        self.assertEqual(os.path.realpath(m.group(1)), os.path.realpath(venv), out)
        self.assertEqual(self.field(self.sessions(out)[0], 'exit'), '0', out)

    @unittest.skipUnless(tool_lldb(), 'needs cc and lldb-dap')
    def test_c_program(self):
        (self.proj / 'hello.c').write_text('#include <stdio.h>\nint add(int a, int b) {\n    int s = a + b;\n'
                                           '    return s;\n}\nint main(void) {\n    printf("%d\\n", add(1, 2));\n'
                                           '    return 3;\n}\n')
        subprocess.run(['cc', '-g', '-O0', '-o', str(self.proj / 'hello'), str(self.proj / 'hello.c')], check=True)
        (self.proj / '.flint/launch.ini').write_text((ROOT / 'debug/c.ini').read_text())
        out = self.run_flint(['hello.c'], ['wait 300', 'bp %s 3' % (self.proj / 'hello.c'), 'debug-start Launch program',
                                          'dialog yes', 'wait-debug paused 60000', 'print-debug', 'print-vars',
                                          'bp-clear', 'debug-continue', 'wait-debug ended 30000', 'print-debug'])
        s = self.sessions(out)
        self.assertTrue(self.field(s[0], 'at').endswith('hello.c:3'), out)
        self.assertIn('  a = 1 : int', out)
        self.assertEqual(self.field(s[1], 'exit'), '3', out)


    @unittest.skipUnless(tool_lldb() and shutil.which('cargo'), 'needs cargo and lldb-dap')
    def test_rust_binary_and_test_at_cursor(self):
        # cargo and rustup in the HOME running the tests, whatever HOME flint has here
        home = Path.home()
        self.env.update(CARGO_HOME=os.environ.get('CARGO_HOME', str(home / '.cargo')),
                        RUSTUP_HOME=os.environ.get('RUSTUP_HOME', str(home / '.rustup')),
                        CARGO_TARGET_DIR=str(Path(tempfile.gettempdir()) / 'flint-test-rust'))
        (self.proj / 'src').mkdir()
        (self.proj / 'Cargo.toml').write_text('[package]\nname = "calc"\nversion = "0.1.0"\nedition = "2021"\n')
        (self.proj / 'src/main.rs').write_text(
            'fn add(a: i32, b: i32) -> i32 {\n    let s = a + b;\n    s\n}\n\nfn main() {\n'
            '    println!("{}", add(1, 2));\n    std::process::exit(3);\n}\n\n#[cfg(test)]\nmod tests {\n'
            '    use super::*;\n\n    #[test]\n    fn adds() {\n        assert_eq!(add(2, 2), 4);\n    }\n\n'
            '    #[test]\n    fn other() {\n        assert_eq!(add(0, 0), 0);\n    }\n}\n')
        (self.proj / '.flint/launch.ini').write_text((ROOT / 'debug/rust.ini').read_text())
        main = self.proj / 'src/main.rs'
        out = self.run_flint(['src/main.rs'], ['wait 300', 'bp %s 2' % main, 'debug-start Launch binary', 'dialog yes',
                                              'wait-debug paused 180000', 'print-debug', 'print-vars', 'bp-clear',
                                              'debug-continue', 'wait-debug ended 30000', 'print-debug'])
        s = self.sessions(out)
        self.assertTrue(self.field(s[0], 'at').endswith('main.rs:2'), out)
        self.assertTrue([l for l in out if l.strip().startswith('a = 1')], out)
        self.assertEqual(self.field(s[1], 'exit'), '3', out)
        # the cursor in adds: only it runs, stopped in it
        out = self.run_flint(['src/main.rs'], ['wait 300', 'key ctrl+g', 'type 17', 'key Return', 'bp %s 17' % main, 'debug-start Test at cursor',
                                              'dialog yes', 'wait-debug paused 180000', 'print-debug', 'bp-clear',
                                              'debug-continue', 'wait-debug ended 30000', 'print-debug', 'print-console'])
        s = self.sessions(out)
        self.assertTrue(self.field(s[0], 'at').endswith('main.rs:17'), out)
        self.assertEqual(self.field(s[1], 'exit'), '0', out)
        self.assertTrue([l for l in out if 'tests::adds' in l] and not [l for l in out if 'tests::other' in l], out)

    @unittest.skipUnless(tool_js_debug(), 'needs node and js-debug in ~/.local/share/flint-js-debug (Debug: Install js-debug)')
    def test_node_program(self):
        # type = node becomes js-debug's pwa-node, whose child session runs the program
        share = self.work / '.local/share/flint-js-debug'
        share.mkdir(parents=True)
        # a copy, not a link: the extension takes it over into its state folder (the Debug Adapters
        # page), and its sandbox reads only this HOME
        shutil.copytree(tool_js_debug(), share / 'js-debug', symlinks=True)
        (self.proj / 'add.js').write_text('function add(a, b) {\n    const s = a + b;\n    return s;\n}\n'
                                          'console.log(add(1, 2));\nprocess.exitCode = 3;\n')
        (self.proj / '.flint/launch.ini').write_text((ROOT / 'debug/node.ini').read_text())
        out = self.run_flint(['add.js'], ['wait 300', 'bp %s 3' % (self.proj / 'add.js'), 'debug-start Current file',
                                         'wait 1500', 'dialog yes', 'wait-debug paused 60000', 'wait 500', 'print-debug', 'print-vars',
                                         'bp-clear', 'debug-continue', 'wait-debug ended 30000', 'wait 300',
                                         'print-debug', 'print-console'])
        s = [l for l in self.sessions(out) if 'state=paused' in l]
        self.assertTrue(s and self.field(s[0], 'at').endswith('add.js:3'), out)
        self.assertTrue(any(l.strip().startswith('s = 3') for l in out), out)
        self.assertTrue(any('3' == l.split(' ', 1)[-1].strip() for l in out if l.startswith('stdout')), out)


if __name__ == '__main__':
    unittest.main()
