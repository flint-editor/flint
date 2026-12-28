#!/usr/bin/env python3
"""Extensions are kept in flint's own folder in the home directory, ~/.flint/extensions, beside what flint
downloads (agents, servers, adapters, tools). The folder they were in before, ~/.config/flint/extensions,
moves there the first time; a config folder the user named in XDG_CONFIG_HOME keeps them."""
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FLINT = str(ROOT / 'build' / ('flint.exe' if os.name == 'nt' else 'flint'))


@unittest.skipIf(os.name == 'nt', 'the folder is as it was on Windows')
class Home(unittest.TestCase):
    def setUp(self):
        self.work = Path(tempfile.mkdtemp(prefix='flint-exthome-')).resolve()
        (self.work / 'proj').mkdir()

    def tearDown(self):
        shutil.rmtree(self.work, ignore_errors=True)

    def extension(self, root):
        d = root / 'acme' / 'hello'
        d.mkdir(parents=True)
        (d / 'extension.ini').write_text('name = hello\nowner = acme\ntitle = Hello\nversion = 1\nprotocol = 1\n'
                                         'runtime = python3\nrun = main.py\n')
        (d / 'main.py').write_text('import sys\nfor line in sys.stdin: pass\n')

    def run_flint(self, **env):
        script = self.work / 's.txt'
        script.write_text('wait 200\nprint-extensions\nquit\n')
        e = {k: v for k, v in os.environ.items() if k != 'XDG_CONFIG_HOME'}
        e.update(HOME=str(self.work), XDG_STATE_HOME=str(self.work / 'state'), **env)
        r = subprocess.run([FLINT, str(self.work / 'proj'), '--headless', '800x500', '--script', str(script)],
                           capture_output=True, env=e, timeout=60)
        return r.stdout.decode(errors='replace')

    def test_the_old_folder_moves_once(self):
        old, new = self.work / '.config/flint/extensions', self.work / '.flint/extensions'
        self.extension(old)
        self.assertIn('acme/hello ', self.run_flint())
        self.assertTrue((new / 'acme/hello/extension.ini').exists())
        self.assertFalse(old.exists())
        self.assertIn('acme/hello ', self.run_flint())      # and is read from there after

    def test_a_new_home_reads_flints_folder(self):
        self.extension(self.work / '.flint/extensions')
        self.assertIn('acme/hello ', self.run_flint())

    def test_a_config_folder_of_the_users_own_keeps_them(self):
        cfg = self.work / 'cfg'
        self.extension(cfg / 'flint/extensions')
        self.assertIn('acme/hello ', self.run_flint(XDG_CONFIG_HOME=str(cfg)))
        self.assertTrue((cfg / 'flint/extensions/acme/hello').exists())
        self.assertFalse((self.work / '.flint/extensions').exists())


if __name__ == '__main__':
    unittest.main()
