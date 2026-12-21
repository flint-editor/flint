#!/usr/bin/env python3
"""Choosing a launch configuration (Debug: Select Configuration, then F5 starts it) and adding one from
a debugger's templates (Debug: Add Configuration appends the section to launch.ini and opens it)."""
import unittest
import debughost


class Configs(debughost.DebugHost):
    def test_select_configuration(self):
        self.scenario()
        self.launch_ini('[A]\ntype = fake\nprogram = scenario.json\n[B]\ntype = fake\nprogram = scenario.json\n')
        out = self.run_editor(['cmd debug_select_configuration', 'print-palette', 'type B', 'key Return',
                               'key F5', 'dialog yes', 'wait-debug ended', 'print-debug'])
        self.assertIn('choose=Debug configuration', out)
        self.assertEqual([l for l in out if l.strip() in ('A', 'B', '> A', '> B')], ['> A', '  B'])
        self.assertEqual(self.field(self.debug_lines(out)[-1], 'name'), 'B', out)

    def test_add_configuration_from_a_template(self):
        self.scenario()
        out = self.run_editor(['cmd debug_add_configuration', 'print-palette', 'type attach', 'key Return',
                               'wait 200', 'print-tabs'])
        items = [l.strip().lstrip('> ') for l in out if 'Fake' in l and ':' in l]
        self.assertIn('Fake Debugger: Fake launch', items)
        self.assertIn('Fake Debugger: Fake attach', items)
        ini = (self.proj / '.flint/launch.ini').read_text()
        self.assertTrue(ini.startswith('# Launch configurations'), ini)
        self.assertIn('[Fake attach]\ntype = fake\nrequest = attach\nprogram = ${project}/scenario.json\n', ini)
        self.assertNotIn('[Fake launch]', ini)
        self.assertIn('launch.ini', [l for l in out if l.startswith('tabs=')][0])

    def test_add_configuration_appends(self):
        self.scenario()
        self.launch_ini('[Mine]\ntype = fake\nprogram = scenario.json')       # no final newline
        out = self.run_editor(['cmd debug_add_configuration', 'type launch', 'key Return', 'wait 200',
                               'print-configs'])
        ini = (self.proj / '.flint/launch.ini').read_text()
        self.assertTrue(ini.startswith('[Mine]\ntype = fake\nprogram = scenario.json\n\n[Fake launch]\n'), ini)
        self.assertEqual([l for l in out if l.startswith('config=')], ['config=Mine', 'config=Fake launch'])

    def test_add_configuration_leaves_an_unreadable_file_alone(self):
        # review: a launch.ini over 1 MiB was replaced by the header and the new section
        self.scenario()
        text = '[Mine]\ntype = fake\nprogram = scenario.json\n' + '# padding\n' * 120000
        ini = self.launch_ini(text)
        out = self.run_editor(['cmd debug_add_configuration', 'type launch', 'key Return', 'wait 200',
                               'print-console'])
        self.assertEqual(ini.read_text(), text)
        self.assertTrue([l for l in out if 'could not be read' in l], out)

    def test_the_status_bar_follows_a_save_not_the_clock(self):
        self.scenario()
        ini = self.launch_ini('[First]\ntype = fake\nprogram = scenario.json\n')
        out = self.run_editor(['wait 200', 'print-configs', 'open %s' % ini, 'key ctrl+Home', 'type [Zero]',
                               'key Return', 'type type = fake', 'key Return', 'key Return', 'key ctrl+s',
                               'wait 200', 'print-configs'])
        status = [l for l in out if l.startswith('status=')]
        self.assertEqual(status, ['status=\u25b6 First', 'status=\u25b6 Zero'], out)

    def test_the_run_widget_follows_the_folder_opened(self):
        # the folder opened in a window that had another (or none: flint started from the Dock) showed
        # no run widget: its path took the block the last one was freed from, and the names were
        # read again only for another pointer
        other = self.proj.with_name(self.proj.name[:-1] + 'X')
        (other / '.flint').mkdir(parents=True)
        (other / '.flint/launch.ini').write_text('[There]\ntype = fake\nprogram = scenario.json\n')
        out = self.run_editor(['wait 100', 'print-debug-toolbar', 'echo --',
                               'cmd open_folder', 'key ctrl+a', 'type ' + other.as_posix(), 'key ctrl+Return',
                               'wait 100', 'dialog alt', 'wait 400', 'print-project', 'print-debug-toolbar'],
                              files=())
        cut = out.index('--')
        self.assertEqual([l for l in out[:cut] if l.startswith('widget ')], [], out)
        self.assertEqual(len([l for l in out[cut:] if l.startswith('widget ')]), 4, out)


if __name__ == '__main__':
    unittest.main()
