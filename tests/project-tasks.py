#!/usr/bin/env python3
"""The project's own tasks: flint reads PROJECT/.flint/tasks.ini itself (projtasks.s) and keeps what it
finds where extensions publish theirs, so the task commands, dependencies, groups and a debug
configuration's before/after find them with no extension running."""
import os
import re
import unittest

host = __import__('ext-host')
WINDOWS = os.name == 'nt'

INI = '''# the project's tasks
[build]
cmd = echo building
group = build
default = yes
matcher = go

[Lint All]
cmd = echo lint-ok
detail = the linters
env.MODE = strict

[check]
cmd = echo check-done
depends = build, Lint All
group = test

[fast]
cmd = echo fast-done
depends = build, Lint All
order = parallel

[no command here]
group = build
'''


@unittest.skipIf(WINDOWS, 'POSIX shell tasks')
class ProjectTasks(unittest.TestCase):
    setUp = host.Host.setUp
    tearDown = host.Host.tearDown
    run_editor = host.Host.run_editor

    def ini(self, text=INI):
        (self.proj / '.flint').mkdir(exist_ok=True)
        (self.proj / '.flint/tasks.ini').write_text(text, encoding='utf-8')

    def go(self, actions):
        empty = self.work / 'none'
        empty.mkdir(exist_ok=True)
        return self.run_editor(drop_waits=True, exts=empty, actions=['wait 200', *actions])

    def allow(self):
        return ['wait 300', 'dialog yes', 'wait 300']

    def test_the_files_tasks_are_listed(self):
        self.ini()
        out = self.go(['print-tasks'])
        self.assertEqual(out, ['flint/project id=build group=build default=1 label=build',
                               'flint/project id=lint-all group=- default=0 label=Lint All',
                               'flint/project id=check group=test default=0 label=check',
                               'flint/project id=fast group=- default=0 label=fast'])

    def test_no_file_no_tasks(self):
        self.assertEqual(self.go(['print-tasks']), [])

    def test_the_build_task_runs_after_one_approval(self):
        self.ini()
        out = self.go(['cmd run_build_task', *self.allow(), 'wait-terminal 1 ended', 'print-terminals',
                       'print-term', 'print-allowed'])
        text = '\n'.join(out)
        self.assertIn('term=1 kind=task owner=flint/project task=build state=exited code=0', text)
        self.assertIn('building', text)
        self.assertIn('$ echo building', text)      # the tab starts with what it runs
        self.assertIn('flint/project ' + self.proj.as_posix(), out)
        saved = (self.work / 'config/flint/extensions.ini').read_text(encoding='utf-8')
        self.assertIn('[flint/project]\nallow_run = ' + self.proj.as_posix(), saved)
        # the approval is remembered: no dialog the next time
        out = self.go(['cmd run_build_task', 'wait-terminal 1 ended', 'print-terminals'])
        self.assertIn('task=build state=exited code=0', '\n'.join(out))

    def test_dependencies_run_first_by_name(self):
        self.ini()
        out = self.go(['task-prelaunch check', *self.allow(), 'wait-terminal 3 ended', 'wait 300',
                       'print-terminals', 'print-prelaunch'])
        text = '\n'.join(out)
        for task in ('build', 'lint-all', 'check'):
            self.assertIn(f'task={task} state=exited code=0', text)
        self.assertIn('prelaunch=done', out)

    def test_the_run_task_list_shows_them(self):
        self.ini()
        out = self.go(['cmd run_task', 'wait 300', 'print-palette'])
        text = '\n'.join(out)
        for label in ('build', 'Lint All', 'check', 'fast'):
            self.assertIn(label, text)

    def test_an_edit_is_read_again(self):
        # a task rewrites the file while flint runs: the next listing is the new file's
        self.ini("[rewrite]\ncmd = printf '[solo]\\ncmd = true\\n' > .flint/tasks.ini\n")
        out = self.go(['print-tasks', 'task-prelaunch rewrite', *self.allow(), 'wait-terminal 1 ended',
                       'wait 300', 'print-tasks'])
        self.assertEqual(out[0], 'flint/project id=rewrite group=- default=0 label=rewrite')
        self.assertEqual(out[-1], 'flint/project id=solo group=- default=0 label=solo')

    def test_a_bad_file_keeps_nothing_and_says_why(self):
        self.ini('[a]\ncmd = true\ndepends = nowhere\n')
        out = self.go(['print-tasks', 'print-toast'])
        self.assertFalse(any(line.startswith('flint/project id=') for line in out), out)
        self.assertTrue(any('tasks.ini' in line for line in out), out)

    # --- launch.ini's tasks, in the same list ---

    LAUNCH = ('[migrate db]\ntask = shell\ncommand = echo migrated\nargs = --all\nenv.STAGE = dev\n\n'
              '[build]\ntask = shell\ncommand = echo launch-build\n\n'
              '[Launch]\ntype = none\nprogram = x\n')

    def launch(self, text=LAUNCH):
        (self.proj / '.flint').mkdir(exist_ok=True)
        (self.proj / '.flint/launch.ini').write_text(text, encoding='utf-8')

    def test_launch_tasks_are_listed_without_a_tasks_file(self):
        self.launch()
        out = self.go(['print-tasks'])
        self.assertEqual(out, ['flint/project id=migrate-db group=- default=0 label=migrate db',
                               'flint/project id=build group=- default=0 label=build'])

    def test_a_tasks_ini_name_wins_over_launch_ini(self):
        self.ini()
        self.launch()
        out = self.go(['print-tasks'])
        self.assertEqual(out[0], 'flint/project id=build group=build default=1 label=build')
        self.assertEqual(out[-1], 'flint/project id=migrate-db group=- default=0 label=migrate db')
        self.assertEqual(len(out), 5)

    def test_a_task_depends_on_a_launch_task(self):
        self.ini('[deploy]\ncmd = echo deployed\ndepends = migrate db\n')
        self.launch()
        out = self.go(['cmd run_task', 'wait 300', 'print-palette', 'key Escape', 'wait 200',
                       'task-prelaunch deploy', *self.allow(), 'wait-terminal 2 ended', 'wait 300',
                       'print-terminals', 'term-select 1', 'print-term'])
        text = '\n'.join(out)
        self.assertIn('migrate db', text)
        self.assertIn('task=migrate-db state=exited code=0', text)
        self.assertIn('task=deploy state=exited code=0', text)
        self.assertIn('migrated --all', text)

    # --- detected tasks ---

    def test_scripts_targets_and_recipes_are_detected(self):
        (self.proj / 'package.json').write_text(
            '{"name": "x", "scripts": {"build": "tsc", "test:unit": "vitest", "bad name": "x",\n'
            '  "lint": "eslint \\"src\\""}, "dependencies": {"left": "1"}}', encoding='utf-8')
        (self.proj / 'yarn.lock').write_text('', encoding='utf-8')
        (self.proj / 'Makefile').write_text(
            'CC := gcc\nOUT = x\n.PHONY: all\nall: build\n\tcc a.c\nbuild:\n\ttrue\n%.o: %.c\n\ttrue\n'
            'clean ::\n\trm x\n', encoding='utf-8')
        (self.proj / 'go.mod').write_text('module x\n', encoding='utf-8')
        out = self.go(['print-tasks'])
        ids = [line.split()[1] for line in out]
        self.assertEqual(ids, ['id=yarn-build', 'id=yarn-test-unit', 'id=yarn-lint', 'id=make-all', 'id=make-build',
                               'id=make-clean', 'id=go-build', 'id=go-test', 'id=go-vet'])
        self.assertIn('flint/project id=go-build group=build default=0 label=go: build', out)
        self.assertIn('flint/project id=yarn-test-unit group=- default=0 label=yarn: test:unit', out)

    def test_a_justfile_and_cargo(self):
        (self.proj / 'justfile').write_text(
            'set shell := ["bash", "-c"]\nversion := "1"\nalias b := build\n\n# builds\nbuild target="x":\n'
            '    echo a: b\n@quiet:\n    true\n_private:\n    true\n[private]\nship: build\n    true\n',
            encoding='utf-8')
        (self.proj / 'Cargo.toml').write_text('[package]\nname = "x"\n', encoding='utf-8')
        out = self.go(['print-tasks'])
        ids = [line.split()[1] for line in out]
        self.assertEqual(ids, ['id=just-build', 'id=just-quiet', 'id=just-ship', 'id=cargo-build', 'id=cargo-check',
                               'id=cargo-test', 'id=cargo-run', 'id=cargo-clippy'])

    def test_a_detected_task_runs_and_a_tasks_ini_name_hides_it(self):
        (self.proj / 'Makefile').write_text('hello:\n\t@echo made-hello\nother:\n\t@true\n', encoding='utf-8')
        self.ini('[make: other]\ncmd = echo mine\n\n[all]\ncmd = echo all-done\ndepends = make: hello\n')
        out = self.go(['print-tasks', 'task-prelaunch all', *self.allow(), 'wait-terminal 2 ended', 'wait 300',
                       'print-terminals', 'term-select 1', 'print-term'])
        self.assertEqual(out[:3], ['flint/project id=make-other group=- default=0 label=make: other',
                                   'flint/project id=all group=- default=0 label=all',
                                   'flint/project id=make-hello group=- default=0 label=make: hello'])
        text = '\n'.join(out)
        self.assertIn('task=make-hello state=exited code=0', text)
        self.assertIn('made-hello', text)

    # --- the Run sidebar ---

    def rows(self, out):
        return [line for line in out if line.startswith('row ')]

    def test_the_sidebar_groups_what_can_run(self):
        self.ini()
        self.launch()
        (self.proj / 'Makefile').write_text('hello:\n\t@true\n', encoding='utf-8')
        out = self.go(['print-run'])
        self.assertIn('run items=7', out)
        labels = [(line.split(' d=')[1][0], re.split(r' (?:desc|badge|icon)=', line.split(' label=')[1])[0]) for line in self.rows(out)]
        self.assertEqual(labels, [('0', 'Project'), ('1', 'build'), ('1', 'Lint All'), ('1', 'check'), ('1', 'fast'),
                                  ('1', 'migrate db'), ('0', 'Detected'), ('1', 'make: hello'),
                                  ('0', 'Debug configurations'), ('1', 'Launch')])
        self.assertIn('desc=the linters', '\n'.join(out))
        self.assertIn('desc=make hello', '\n'.join(out))

    def test_enter_on_a_row_runs_it_and_it_shows_as_running(self):
        self.ini('[serve]\ncmd = echo up; sleep 30\n')
        out = self.go(['cmd focus_run', 'wait 300', 'print-debug-toolbar', 'key Down', 'key Down', 'key Return', *self.allow(),
                       'wait-terminal 1 running', 'wait 300', 'print-terminals', 'print-run'])
        text = '\n'.join(out)
        self.assertRegex(text, r'pbtop 2 run \d+ \d+ \d+ \d+ active')
        self.assertIn('task=serve state=running', text)
        labels = [re.split(r' (?:desc|badge|icon)=', line.split(' label=')[1])[0] for line in self.rows(out)]
        self.assertEqual(labels, ['Running', 'serve', 'Project', 'serve'])

    def test_no_tasks_no_rows(self):
        out = self.go(['print-run'])
        self.assertEqual(out, ['run items=0'])

    # --- the Run/Debug Configurations dialog writes tasks.ini ---

    def parts(self, out):
        return {int(l.split()[1]): tuple(int(v) for v in l.split()[2:6]) for l in out if l.startswith('part ')}

    def click(self, rect):
        x, y, w, h = rect
        return 'click %d %d' % (x + w // 2, y + h // 2)

    def tasks_ini(self):
        return (self.proj / '.flint/tasks.ini').read_text(encoding='utf-8')

    def test_new_task_is_written_to_tasks_ini(self):
        new = ['cmd new_task', 'wait 200', 'key ctrl+a', 'type deploy', 'wait 50']
        out = self.go([*new, 'print-cfg-dialog'])
        self.assertTrue([l for l in out if l.startswith('cfgdialog open=1 sel=0 focus=1 n=1 dirty=1')], out)
        self.assertIn('config 0 name=New task type=task', out)      # named when applied
        self.assertIn('field 0 key= kind=0 option=0 text=deploy', out)
        parts = self.parts(out)
        self.go([*new, self.click(parts[21]), 'type echo deployed', 'wait 50', self.click(parts[11]), 'wait 200'])
        self.assertEqual(self.tasks_ini(), '[deploy]\ncmd = echo deployed\n')
        self.assertFalse((self.proj / '.flint/launch.ini').exists())
        self.assertEqual(self.go(['print-tasks']), ['flint/project id=deploy group=- default=0 label=deploy'])

    def test_the_dialog_keeps_a_tasks_file_as_it_is(self):
        text = '# ours\n[build]\ncmd = go build ./...\ngroup = build\n# why\nmatcher = go\n\n[lint]\ncmd = golint\n'
        self.ini(text)
        self.launch('[Run]\ntype = none\nprogram = x\n')
        out = self.go(['cmd debug_edit_configurations', 'wait 200', 'print-cfg-dialog'])
        self.assertIn('config 1 name=build type=task', out)
        self.assertIn('config 2 name=lint type=task', out)
        parts = self.parts(out)
        self.go(['cmd debug_edit_configurations', 'wait 200', self.click(parts[12]), 'wait 200'])
        self.assertEqual(self.tasks_ini(), text)
        self.assertEqual((self.proj / '.flint/launch.ini').read_text(encoding='utf-8'),
                         '[Run]\ntype = none\nprogram = x\n')


if __name__ == '__main__':
    unittest.main()
