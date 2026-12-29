#!/usr/bin/env python3
"""The explorer's keys for its selection: ctrl+Backspace (Cmd+Delete on macOS) asks to delete it as Delete
does, and a key bound to rename_file (alt+r here) renames it."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()


class Keys(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-expkeys-')
        self.work = Path(self.tmp.name).resolve()
        self.proj = self.work / 'proj'
        self.proj.mkdir()
        (self.proj / 'a.txt').write_text('one\n', encoding='utf-8')
        (self.work / 'config/flint').mkdir(parents=True)
        (self.work / 'config/flint/config').write_text('[git]\nenabled = false\n[keys]\nalt+r = rename_file\n',
                                                         encoding='utf-8')
        self.env = dict(os.environ, HOME=self.work.as_posix(),
                        XDG_CONFIG_HOME=(self.work / 'config').as_posix(),
                        XDG_STATE_HOME=(self.work / 'state').as_posix())

    def tearDown(self):
        self.tmp.cleanup()

    def run_editor(self, actions):
        script = self.work / 'actions.rsc'
        script.write_text('\n'.join(['wait 100', 'cmd focus_explorer', 'key Down', *actions, 'quit']) + '\n',
                          encoding='utf-8')
        result = subprocess.run([str(EXE), self.proj.as_posix(), '--headless', '1000x700', '--scale', '1',
                                 '--script', script.as_posix()], env=self.env, capture_output=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors='replace'))
        return result.stdout.decode('utf-8', errors='replace').splitlines()

    def test_ctrl_backspace_asks_and_deletes_the_selected_file(self):
        out = self.run_editor(['key ctrl+BackSpace', 'print-state', 'key Escape'])
        self.assertIn('focus=5 ', out[-1])                 # the confirmation
        self.assertTrue((self.proj / 'a.txt').exists())
        self.run_editor(['key ctrl+BackSpace', 'key Return', 'wait 200'])
        self.assertFalse((self.proj / 'a.txt').exists())

    def test_alt_r_renames_the_selected_file(self):
        out = self.run_editor(['key alt+r', 'print-palette', 'key ctrl+a', 'type b.txt', 'key Return', 'wait 200'])
        self.assertIn('prompt=Rename', out)
        self.assertTrue((self.proj / 'b.txt').exists() and not (self.proj / 'a.txt').exists())


    def test_new_file_from_the_keys_is_named_in_the_tree(self):
        (self.proj / 'dir').mkdir()
        (self.proj / 'dir/in.txt').write_text('x\n', encoding='utf-8')
        # the cursor on dir (first row): the file goes in it, the folder opened
        out = self.run_editor(['key Up', 'cmd new_file_in_folder', 'print-palette', 'print-explorer',
                               'type notes.md', 'key Return', 'wait 200', 'print-state'])
        self.assertIn('none', out)                                  # no prompt
        self.assertTrue((self.proj / 'dir/notes.md').is_file(), out)
        self.assertIn('active=notes.md', [l for l in out if l.startswith('tabs=')][-1])

    def test_new_folder_from_the_keys_nested_names_and_escape(self):
        self.run_editor(['cmd new_folder', 'type a/b', 'key Return', 'wait 200'])     # the cursor on a.txt: the top
        self.assertTrue((self.proj / 'a/b').is_dir())
        self.run_editor(['cmd new_folder', 'type gone', 'key Escape', 'wait 100'])
        self.assertFalse((self.proj / 'gone').exists())

    def test_a_press_elsewhere_makes_it_and_no_name_makes_nothing(self):
        self.run_editor(['cmd new_file_in_folder', 'type made.txt', 'click 600 400', 'wait 200'])
        self.assertTrue((self.proj / 'made.txt').is_file())
        before = sorted(p.name for p in self.proj.iterdir())
        self.run_editor(['cmd new_file_in_folder', 'click 600 400', 'wait 200'])
        self.assertEqual(sorted(p.name for p in self.proj.iterdir()), before)


    def test_a_click_on_a_file_opens_it_with_the_keys_still_in_the_tree(self):
        out = self.run_editor(['click 120 80', 'wait 100', 'print-state', 'type zz', 'key Down', 'print-state'])
        states = [l for l in out if l.startswith('tabs=')]
        self.assertIn('active=a.txt', states[0], out)
        self.assertIn('focus=3 ', states[0])
        self.assertIn('dirty=0', states[1])
        self.assertEqual((self.proj / 'a.txt').read_text(), 'one\n')


    def test_the_new_row_is_last_in_its_folder(self):
        (self.proj / 'dir').mkdir()
        (self.proj / 'dir/in.txt').write_text('x\n', encoding='utf-8')
        (self.proj / 'dir/sub').mkdir()
        out = self.run_editor(['key Up', 'cmd new_file_in_folder', 'print-explorer', 'key Escape'])
        rows = out[out.index('dir/'):]
        # the field's row (no name yet) comes after what is in dir, before what follows it
        self.assertEqual(rows[:5], ['dir/', '  sub/', '  in.txt', '  ', 'a.txt'], out)


if __name__ == '__main__':
    unittest.main()
