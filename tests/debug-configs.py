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

    def run_changing(self, actions, change):
        """the editor run with the script; change() is called once its first status= line is out (a
        change made on disk by something else than flint while it runs)"""
        import subprocess
        script = self.work / 'actions.rsc'
        opens = ['open ' + (self.proj / 'a.c').as_posix()]
        script.write_text('\n'.join(['wait 100', *opens, *actions, 'quit']) + '\n', encoding='utf-8')
        args = [str(debughost.EXE), self.proj.as_posix(), '--headless', '1000x600', '--scale', '1',
                '--extensions', str(debughost.EXTS), '--script', script.as_posix()]
        p = subprocess.Popen(args, env=self.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        out = []
        try:
            while True:
                line = p.stdout.readline().decode('utf-8', errors='replace')
                if not line:
                    break
                out.append(line.rstrip('\n'))
                if line.startswith('status='):
                    change()
                    break
            rest, _ = p.communicate(timeout=60)
            out += rest.decode('utf-8', errors='replace').splitlines()
        finally:
            if p.poll() is None:
                p.kill()
                p.communicate()
        return out

    def test_the_status_bar_follows_launch_ini_changed_on_disk(self):
        # launch.ini rewritten by something else than flint (git checkout, an agent, another editor)
        # was listed again only after a file was saved in flint
        self.scenario()
        ini = self.launch_ini('[First]\ntype = fake\nprogram = scenario.json\n')
        out = self.run_changing(['wait 300', 'print-configs', 'wait 1500', 'print-configs'],
                                lambda: ini.write_text('[Renamed]\ntype = fake\nprogram = scenario.json\n'))
        status = [l for l in out if l.startswith('status=')]
        self.assertEqual(status, ['status=\u25b6 First', 'status=\u25b6 Renamed'], out)
        self.assertIn('config=Renamed', out)

    def test_a_flint_folder_made_later_is_watched(self):
        # no .flint when the project opened: the folder and its launch.ini come later
        self.scenario()
        flint = self.proj / '.flint'
        if flint.exists():
            import shutil
            shutil.rmtree(flint)

        def make():
            flint.mkdir()
            (flint / 'launch.ini').write_text('[Late]\ntype = fake\nprogram = scenario.json\n')

        out = self.run_changing(['wait 300', 'print-configs', 'wait 1500', 'print-configs'], make)
        status = [l for l in out if l.startswith('status=')]
        self.assertEqual(status[-1], 'status=\u25b6 Late', out)


if __name__ == '__main__':
    unittest.main()
