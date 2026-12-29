#!/usr/bin/env python3
"""The debug view (src/app/debugview.s): the Variables, Watch, Call Stack and Breakpoints sidebar
sections and the Debug Console panel tab (views' places and tree widget), driven with the keyboard
as a user would, and the debugger's keys (F5, F9, F10, Shift+F5, Ctrl+Shift+Y) and prompts."""
import re
import unittest
import debughost


def ppm_pixels(path):
    """The (r, g, b) pixels of a binary PPM screenshot."""
    data = path.read_bytes()
    fields, pos = [], 0
    while len(fields) < 4:
        while data[pos:pos + 1].isspace():
            pos += 1
        start = pos
        while not data[pos:pos + 1].isspace():
            pos += 1
        fields.append(data[start:pos])
    pixels = data[pos + 1:]
    return [tuple(pixels[i:i + 3]) for i in range(0, len(pixels) - 2, 3)]

IC = {m.group(1): int(m.group(2)) for m in
      re.finditer(r'^\.equ IC_(\w+), (\d+)$', (debughost.ROOT / 'src/flint.inc').read_text(), re.M)}


class View(debughost.DebugHost):
    def paused(self, extra, mode=None, line=3, files=('a.c',)):
        self.launch_ini()
        return self.run_editor(['bp %s %d' % (self.src, line), *self.start(), 'wait-debug paused', *extra],
                               mode=mode, files=files)

    def test_a_debug_sessions_tab_is_not_in_runs_strip(self):
        # a task started while the Debugger tab shows a debug session: the strip is Run's, with the
        # task's tab alone; the session's tab is under Debug
        self.toolwindow()
        (self.proj / '.flint').mkdir(exist_ok=True)
        (self.proj / '.flint/tasks.ini').write_text('[gen]\ncmd = sleep 5\ngroup = build\ndefault = yes\n')
        out = self.paused(['wait 300', 'print-debug-toolbar', 'echo --', 'cmd run_build_task', 'wait 300',
                           'dialog yes', 'wait 800', 'print-debug-toolbar'])
        first, second = out[:out.index('--')], out[out.index('--') + 1:]
        self.assertTrue(self.pbar(first)['debug'][1], first)
        self.assertEqual(len(self.chips(first)), 1, first)
        self.assertTrue(self.pbar(second)['run'][1], second)
        self.assertEqual(self.chips(second), [], second)

    def rows(self, out, prefix='row '):
        return [l for l in out if l.startswith(prefix)]

    def test_places_appear_with_a_session(self):
        out = self.paused(['print-sidebar', 'print-panel-tabs'])
        names = [l.split(' ')[0] for l in out]
        for name in ('debug.variables', 'debug.watch', 'debug.callstack', 'debug.breakpoints', 'debug.console'):
            self.assertIn(name, names)
        console = [l for l in out if l.startswith('debug.console')][0]
        self.assertIn('chosen', console)

    def test_hide_and_show(self):
        out = self.paused(['key ctrl+shift+y', 'print-sidebar', 'echo --', 'key ctrl+shift+y', 'print-sidebar'])
        first = out[:out.index('--')]
        self.assertFalse([l for l in first if l.startswith('debug.variables') and 'visible' in l], first)
        second = out[out.index('--'):]
        self.assertTrue([l for l in second if l.startswith('debug.variables') and 'visible' in l], second)

    def test_variables_tree(self):
        out = self.paused(['print-debug-tree variables'], line=9)
        rows = self.rows(out)
        self.assertIn('id=Locals label=Locals', rows[0])
        self.assertTrue(any('id=Locals/total label=total = 3 desc=int' in r for r in rows), rows)
        p = [r for r in rows if 'id=Locals/p ' in r][0]
        self.assertIn(' closed ', p)
        self.assertTrue(any('id=Globals' in r and ' closed ' in r for r in rows), rows)

    def test_a_variable_with_members_is_its_name_and_a_short_type(self):
        # no "= value" beside an expander, and the type without its packages' paths
        self.env['FAKEDAP_DICT_TYPE'] = 'map[string]installer/internal/types.Release'
        out = self.paused(['print-debug-tree variables'], line=9)
        p = [r for r in self.rows(out) if 'id=Locals/p ' in r][0]
        self.assertIn('label=p desc=map[string]types.Release', p)

    def test_opening_a_variable_with_the_keyboard(self):
        out = self.paused(['view-focus debug.variables', 'key Down', 'key Down', 'key Down', 'key Right',
                           'wait 300', 'print-debug-tree variables', 'print-vars'], line=9)
        rows = self.rows(out)
        self.assertTrue(any('id=Locals/p/x label=x = 1 desc=int' in r for r in rows), rows)
        self.assertIn('    x = 1 : int', out)

    def test_watch_section(self):
        out = self.paused(['debug-watch add total', 'debug-watch add nosuch', 'wait 300',
                           'print-debug-tree watch', 'view-focus debug.watch', 'key Down', 'key Down', 'key Delete',
                           'wait 200', 'print-debug-tree watch', 'print-watch'], line=9)
        rows = self.rows(out)
        self.assertIn('id=watch:total label=total = 3 desc=int', rows[0])
        self.assertIn("id=watch:nosuch label=nosuch = name 'nosuch' is not defined", rows[1])
        self.assertEqual(len(rows), 3, rows)               # nosuch removed by Delete
        self.assertIn('id=watch:total', rows[2])
        self.assertNotIn('nosuch', rows[2])
        self.assertEqual(out[-1], 'total = 3 : int')

    def test_watch_without_a_session(self):
        out = self.run_editor(['debug-watch add total', 'cmd debug_show', 'print-debug-tree watch'])
        self.assertEqual(self.rows(out), ['row 0 y=%s d=0 leaf id=watch:total label=total desc=not available'
                                          % self.rows(out)[0].split('y=')[1].split(' ')[0]])

    def test_call_stack_focus_frame(self):
        out = self.paused(['print-debug-tree stack', 'view-focus debug.callstack', 'key Down', 'key Down',
                           'key Down', 'key Down', 'key Return', 'wait 300', 'print-debug', 'print-vars'])
        rows = self.rows(out)
        self.assertIn('id=s1 label=Run desc=paused on breakpoint', rows[0])
        self.assertIn('id=s1/t1 label=main', rows[1])
        self.assertIn('id=s1/f0 label=add desc=a.c:3', rows[2])
        self.assertIn('id=s1/f1 label=main desc=a.c:8', rows[3])
        session = self.debug_lines(out)[0]
        self.assertEqual(self.field(session, 'frame'), '1')
        self.assertTrue(self.field(session, 'at').endswith('a.c:8'), session)
        self.assertIn('  total = 0 : int', out)             # main's locals now

    def test_breakpoints_section(self):
        out = self.paused(['bp-function add', 'print-debug-tree breakpoints', 'view-focus debug.breakpoints',
                           'key Down', 'key space', 'print-bps'])
        rows = self.rows(out)
        self.assertIn('check=1 id=b1 label=a.c:3 icon=14', rows[0])
        self.assertIn('check=1 id=b2 label=add()', rows[1])
        self.assertIn('%s 3 enabled=0 ' % self.src, out[-2])

    def test_breakpoints_section_menu(self):
        # the menu key on a line breakpoint in the list: the gutter's menu for it
        out = self.paused(['view-focus debug.breakpoints', 'key Down', 'key shift+F10', 'print-menu',
                           'menu-pick Edit Hit Count...', 'type 4', 'key Return', 'print-bps'])
        self.assertIn('Edit Condition...', out)
        self.assertIn('Edit Log Message...', out)
        self.assertIn('Remove Breakpoint', out)
        self.assertTrue(any(' hits=4 ' in l for l in out), out)

    def test_exception_filters_in_the_breakpoints_section(self):
        out = self.paused(['print-debug-tree breakpoints'], mode='exceptions')
        rows = self.rows(out)
        self.assertTrue(any('check=0 id=x:raised label=Raised Exceptions' in r for r in rows), rows)
        self.assertTrue(any('check=1 id=x:uncaught label=Uncaught Exceptions' in r for r in rows), rows)

    def test_console_input_and_history(self):
        out = self.paused(['view-focus debug.console', 'type a', 'key Return', 'wait 200', 'type b', 'key Return',
                           'wait 200', 'key Up', 'key Up', 'key Return', 'wait 300', 'print-console'])
        self.assertEqual([l for l in out if l.startswith('input') or l.startswith('result')],
                         ['input a', 'result 0', 'input b', 'result 0', 'input a', 'result 0'])

    def test_keys(self):
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        out = self.run_editor(['key ctrl+Home', 'key Down', 'key Down', 'key F9', 'print-bps',
                               'key F5', 'dialog yes', 'wait-debug paused', 'print-debug',
                               'key F10', 'wait-debug paused', 'print-debug',
                               'key F5', 'wait-debug paused', 'print-debug',
                               'key shift+F5', 'wait-debug ended', 'print-debug'])
        self.assertEqual(out[0], '%s 3 enabled=1 cond= hits= log= verified=- line=0 msg=' % self.src)
        sessions = self.debug_lines(out)
        self.assertEqual([self.field(l, 'reason') for l in sessions[:3]], ['entry', 'step', 'breakpoint'])
        self.assertEqual(self.field(sessions[3], 'state'), 'ended')

    def test_condition_prompt(self):
        self.launch_ini()
        out = self.run_editor(['key ctrl+Home', 'key Down', 'key Down', 'cmd debug_condition', 'print-palette',
                               'type b == 1', 'key Return', 'print-bps', 'cmd debug_condition',
                               'key ctrl+a', 'key BackSpace', 'key Return', 'print-bps'])
        self.assertIn('%s 3 enabled=1 cond=b == 1 hits= log=' % self.src, ' '.join(out))
        self.assertEqual(out[-1], '%s 3 enabled=1 cond= hits= log= verified=- line=0 msg=' % self.src)

    def test_add_watch_and_function_prompts(self):
        out = self.run_editor(['cmd debug_add_watch', 'type p.x', 'key Return',
                               'cmd debug_add_function_breakpoint', 'type main', 'key Return',
                               'print-bps', 'cmd debug_show', 'print-debug-tree watch'])
        self.assertIn('function main enabled=1 cond=', out)
        self.assertTrue(any('id=watch:p.x' in l for l in out), out)

    def test_open_configurations(self):
        out = self.run_editor(['cmd debug_open_configurations', 'print-tabs'])
        self.assertIn('launch.ini', [l for l in out if l.startswith('tabs=')][0])
        self.assertTrue((self.proj / '.flint/launch.ini').read_text().startswith('# Launch configurations'))

    def toolbar(self, out):
        return {int(l.split()[1]): (int(l.split()[2]), int(l.split()[3]), int(l.split()[4]))
                for l in out if l.startswith('button ')}

    def test_toolbar(self):
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        out = self.run_editor([*self.start(), 'wait-debug paused', 'print-debug-toolbar'])
        buttons = self.toolbar(out)
        self.assertEqual(sorted(buttons), sorted(IC[n] for n in ('DBG_RERUN', 'DBG_RESUME', 'DBG_STEP_OVER',
                                                                 'DBG_STEP_INTO', 'DBG_STEP_OUT', 'DBG_STOP2')))
        x, y, size = buttons[IC['DBG_STEP_OVER']]
        sx, sy, _ = buttons[IC['DBG_STOP2']]
        out = self.run_editor([*self.start(), 'wait-debug paused', 'print-debug-toolbar',
                               'click %d %d' % (x + size // 2, y + size // 2), 'wait-debug paused', 'print-debug',
                               'click %d %d' % (sx + size // 2, sy + size // 2), 'wait-debug ended', 'print-debug'])
        sessions = self.debug_lines(out)
        self.assertEqual(self.field(sessions[0], 'reason'), 'step', out)
        self.assertEqual(self.field(sessions[1], 'state'), 'ended', out)

    def test_toolbar_without_debugging(self):
        steps = self.steps()
        steps[3]['block'] = True
        self.scenario(steps)
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\n')
        out = self.run_editor([*self.start(run=True), 'wait-debug running', 'wait 100', 'print-debug-toolbar'])
        self.assertEqual(sorted(self.toolbar(out)), sorted([IC['DBG_RERUN'], IC['DBG_STOP2']]))

    def widget(self, out):
        return {int(l.split()[1]): tuple(int(v) for v in l.split()[2:5]) for l in out if l.startswith('widget ')}

    def test_run_widget(self):
        # the title bar's run widget: the configuration, Run, Debug and More; Stop joins them while a session
        # lives
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n'
                        '[Other]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        out = self.run_editor(['wait 100', 'print-debug-toolbar'])
        parts = self.widget(out)
        self.assertEqual(sorted(parts), sorted([0, IC['RUN_OUTLINE'], IC['DBG_BUG'], IC['MORE']]), out)
        self.assertLess(parts[0][0], parts[IC['RUN_OUTLINE']][0])
        self.assertLess(parts[IC['RUN_OUTLINE']][0], parts[IC['DBG_BUG']][0])
        self.assertLess(parts[IC['DBG_BUG']][0], parts[IC['MORE']][0])
        x, y, w = parts[IC['DBG_BUG']]
        cx, cy, cw = parts[0]
        out = self.run_editor(['wait 100', 'print-debug-toolbar',
                               'click %d %d' % (cx + cw // 2, cy + 4), 'print-menu',
                               'menu-pick Run  \u2713', 'echo --',
                               'click %d %d' % (cx + cw // 2, cy + 4), 'menu-pick Other',
                               'click %d %d' % (x + w // 2, y + w // 2), 'dialog yes', 'wait-debug paused',
                               'wait 100', 'print-debug', 'print-debug-toolbar'])
        first = out[:out.index('--')]
        self.assertIn('Run  \u2713', first)
        self.assertIn('Other', first)
        self.assertIn('Edit Configurations\u2026', first)
        self.assertIn('Add Configuration\u2026', first)
        sessions = self.debug_lines(out)
        self.assertEqual(self.field(sessions[-1], 'state'), 'paused', out)
        self.assertIn('Other', sessions[-1], out)
        second = out[out.index('--'):]
        self.assertIn(IC['DBG_STOP2'], self.widget(second), second)

    def lit(self, out):
        return sorted(int(l.split()[1]) for l in out if l.startswith('widget ') and l.endswith(' lit'))

    def test_run_widget_lights_the_shown_configuration(self):
        # Run or Debug is on the green ground only while a session of the configuration the widget shows
        # runs that way: another configuration's session does not light it, and picking another one
        # turns it off
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n'
                        '[Other]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        out = self.run_editor(['wait 100', 'print-debug-toolbar'])
        cx, cy, cw = self.widget(out)[0]
        menu = 'click %d %d' % (cx + cw // 2, cy + 4)
        out = self.run_editor([*self.start('Other'), 'wait-debug paused', 'wait 100', 'print-debug-toolbar',
                               'echo --', menu, 'menu-pick Other', 'wait 100', 'print-debug-toolbar',
                               'echo --', menu, 'menu-pick Run', 'wait 100', 'print-debug-toolbar'])
        first = out[:out.index('--')]
        rest = out[out.index('--') + 1:]
        second, third = rest[:rest.index('--')], rest[rest.index('--'):]
        self.assertEqual(self.lit(first), [], first)                        # Run shown, Other debugged
        self.assertEqual(self.lit(second), [IC['DBG_BUG']], second)         # Other shown: Debug lit
        self.assertEqual(self.lit(third), [], third)                        # back to Run: off

    def test_run_widget_stop_is_the_shown_configurations(self):
        # Stop shows only while the configuration the widget shows lives, and stops that one
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n'
                        '[Other]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        out = self.run_editor(['wait 100', 'print-debug-toolbar'])
        cx, cy, cw = self.widget(out)[0]
        menu = 'click %d %d' % (cx + cw // 2, cy + 4)
        out = self.run_editor([*self.start('Other'), 'wait-debug paused', 'wait 100', 'print-debug-toolbar',
                               'echo --', menu, 'menu-pick Other', 'wait 100', 'print-debug-toolbar'])
        first, second = out[:out.index('--')], out[out.index('--'):]
        self.assertNotIn(IC['DBG_STOP2'], self.widget(first), first)
        x, y, w = self.widget(second)[IC['DBG_STOP2']]
        out = self.run_editor([*self.start('Other'), 'wait-debug paused', 'wait 100', menu, 'menu-pick Other',
                               'wait 100', 'click %d %d' % (x + w // 2, y + w // 2), 'wait-debug ended',
                               'print-debug'])
        sessions = self.debug_lines(out)
        self.assertEqual(self.field(sessions[-1], 'state'), 'ended', out)

    def test_run_widget_runs_a_task(self):
        # launch.ini's tasks are in the configuration menu after a line, with Add Task...: a task picked runs
        # in its tab from Run (or Debug), Run green while it runs, Stop stopping it
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\n\n'
                        '[Slow]\ntask = shell\ncommand = echo started > started.txt; sleep 30\n')
        out = self.run_editor(['wait 100', 'print-debug-toolbar'])
        cx, cy, cw = self.widget(out)[0]
        menu = 'click %d %d' % (cx + cw // 2, cy + 4)
        out = self.run_editor(['wait 100', menu, 'print-menu', 'key Escape', 'echo --',
                               menu, 'menu-pick Slow', 'wait 100', 'print-debug-toolbar'])
        first, second = out[:out.index('--')], out[out.index('--'):]
        items = [l.strip() for l in first]
        self.assertIn('Slow', items, first)
        self.assertIn('Add Task\u2026', items, first)
        self.assertLess(items.index('Run  \u2713'), items.index('Slow'))
        parts = self.widget(second)
        rx, ry, rw = parts[IC['RUN_OUTLINE']]
        run = 'click %d %d' % (rx + rw // 2, ry + rw // 2)
        out = self.run_editor(['wait 100', menu, 'menu-pick Slow', 'wait 100', run, 'wait 800',
                               'print-terminals', 'print-debug-toolbar', 'echo --'])
        self.assertEqual((self.proj / 'started.txt').read_text().strip(), 'started')
        tabs = [l for l in out if 'title=Slow' in l]
        self.assertEqual(len(tabs), 1, out)
        self.assertIn('state=running', tabs[0], out)
        self.assertEqual(self.lit(out), [IC['RUN_OUTLINE']], out)
        sx, sy, sw = self.widget(out)[IC['DBG_STOP2']]
        out = self.run_editor(['wait 100', menu, 'menu-pick Slow', 'wait 100', run, 'wait 800',
                               'click %d %d' % (sx + sw // 2, sy + sw // 2), 'wait 1500', 'print-terminals',
                               'print-debug-toolbar'])
        tabs = [l for l in out if 'title=Slow' in l]
        self.assertNotIn('state=running', tabs[0], out)
        self.assertNotIn(IC['DBG_STOP2'], self.widget(out), out)
        self.assertEqual(self.lit(out), [], out)

    def test_run_widget_add_task(self):
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\n')
        out = self.run_editor(['wait 100', 'print-debug-toolbar'])
        cx, cy, cw = self.widget(out)[0]
        out = self.run_editor(['wait 100', 'click %d %d' % (cx + cw // 2, cy + 4), 'menu-pick Add Task\u2026',
                               'wait 100', 'print-cfg-dialog'])
        self.assertTrue(any('New task' in l for l in out), out)

    def pbar(self, out):
        return {l.split()[2]: ([int(v) for v in l.split()[3:7]], l.endswith(' active'))
                for l in out if l.startswith('pbar ')}

    def chips(self, out):
        return [int(l.split()[1]) for l in out if l.startswith('chip ')]

    def test_panel_bar_parts_run_from_debug(self):
        # the panel's bar: Debug, Run, Terminal, then its other view tabs; a run without the debugger is
        # under Run (the Debugger tab named Run, its chip alone), a debug session under Debug, and a click
        # on an entry goes to its sessions
        self.toolwindow()
        steps = self.steps()
        steps[3]['block'] = True
        self.scenario(steps)
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\n'
                        '[Other]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        out = self.run_editor([*self.start(run=True), 'wait-debug running', 'wait 300', 'print-debug-toolbar',
                               'print-panel-tabs', 'echo --', 'debug-start Other', 'wait-debug paused', 'wait 300',
                               'print-debug-toolbar', 'echo --'])
        first, second = out[:out.index('--')], out[out.index('--') + 1:]
        bar = self.pbar(first)
        self.assertEqual(list(bar)[:3], ['debug', 'run', 'terminal'], first)
        self.assertTrue(bar['run'][1], first)
        self.assertEqual(self.chips(first), [0], first)
        self.assertTrue([l for l in first if l.startswith('debug.debugger ') and 'title=Debug' in l], first)
        bar = self.pbar(second)
        self.assertTrue(bar['debug'][1], second)
        self.assertEqual(self.chips(second), [1], second)               # Other's alone
        x, y, w, h = bar['run'][0]
        out = self.run_editor([*self.start(run=True), 'wait-debug running', 'wait 300', 'debug-start Other',
                               'wait-debug paused', 'wait 300', 'click %d %d' % (x + w // 2, y + h // 2), 'wait 200',
                               'print-debug-toolbar', 'print-debug'])
        bar = self.pbar(out)
        self.assertTrue(bar['run'][1], out)
        self.assertEqual(self.chips(out), [0], out)                     # Run's again

    def test_a_run_without_the_debugger_shows_its_output_alone(self):
        # Run (Ctrl+F5) is a program's output, as a terminal tab: Rerun and Stop, no stepping buttons;
        # Debug has them all
        self.toolwindow()
        steps = self.steps()
        steps[3]['block'] = True
        self.scenario(steps)
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\n'
                        '[Other]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        out = self.run_editor([*self.start(run=True), 'wait-debug running', 'wait 300', 'print-debug-toolbar',
                               'echo --', 'debug-start Other', 'wait-debug paused', 'wait 300',
                               'print-debug-toolbar'])
        first, second = out[:out.index('--')], out[out.index('--') + 1:]
        icons = lambda part: [int(l.split()[1]) for l in part if l.startswith('twbutton ')]
        self.assertEqual(icons(first)[:2], [IC['DBG_RERUN'], IC['DBG_STOP2']], first)
        for name in ('DBG_RESUME', 'DBG_PAUSE2', 'DBG_STEP_OVER', 'DBG_STEP_INTO', 'DBG_STEP_OUT'):
            self.assertNotIn(IC[name], icons(first), first)
            self.assertIn(IC[name], icons(second), second)

    def test_show_or_hide_is_the_panel_alone_with_the_tool_window(self):
        # Debug: Show or Hide (Ctrl+Shift+Y, a user's own key) with the tool window: the panel opens on
        # Debug, closes when it shows it (it used to stay open on a terminal), and from a focused
        # terminal the key is flint's: the panel goes to Debug, then closes
        self.toolwindow()
        cfg = self.work / 'config/flint/config'
        cfg.write_text(cfg.read_text() + '[keys]\nalt+d = debug_show\n', encoding='utf-8')
        state = ['wait 100', 'print-panels', 'print-debug-toolbar', 'echo --']
        out = self.run_editor(['wait 200', 'key alt+d', *state, 'key alt+d', *state,
                               'cmd toggle_terminal', 'wait 300', 'key alt+d', *state, 'key alt+d', *state])
        parts = '\n'.join(out).split('\n--')[:4]
        lit = lambda part: [l.split()[2] for l in part.splitlines() if l.startswith('pbar ') and l.endswith(' active')]
        term = lambda part: next(l for l in part.splitlines() if l.startswith('explorer=')).split()[-1]
        self.assertEqual([term(p) for p in parts], ['term=1', 'term=0', 'term=1', 'term=0'], out)
        self.assertEqual([lit(p) for p in parts], [['debug'], [], ['debug'], []], out)

    def test_a_new_terminal_stays_beside_the_tasks_tabs(self):
        # New Terminal while the strip lists Run's tabs: the shell joins them, the strip stays Run's
        self.toolwindow()
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\n\n'
                        '[Slow]\ntask = shell\ncommand = sleep 30\n')
        out = self.run_editor(['wait 100', 'cmd new_terminal', 'wait 300', 'print-debug-toolbar'])
        cx, cy, cw = self.widget(out)[0]
        px, py, pw = self.widget(out)[IC['RUN_OUTLINE']]
        tx, ty, tw_, th = self.pbar(out)['terminal'][0]
        out = self.run_editor(['wait 100', 'click %d %d' % (cx + cw // 2, cy + 4), 'menu-pick Slow', 'wait 100',
                               'click %d %d' % (px + pw // 2, py + pw // 2), 'wait 500', 'cmd new_terminal',
                               'wait 300', 'print-debug-toolbar', 'print-terminals', 'echo --',
                               'click %d %d' % (tx + tw_ // 2, ty + th // 2), 'wait 300', 'print-debug-toolbar',
                               'print-terminals'])
        first, second = out[:out.index('--')], out[out.index('--') + 1:]
        current = lambda p: [l for l in p if l.startswith('*term=')][0]
        self.assertTrue(self.pbar(first)['run'][1], first)
        self.assertIn('kind=shell', current(first), first)
        self.assertEqual(len([l for l in first if 'term=' in l and 'kind=' in l]), 2, first)
        self.assertTrue(self.pbar(second)['terminal'][1], second)      # Terminal: a shell of its own
        self.assertEqual(len([l for l in second if 'term=' in l and 'kind=' in l]), 3, second)

    def test_the_widget_counts_the_runs_and_more_stops_them_all(self):
        # two runs that live: More has Stop All (2), which ends both; the count is the status bar's
        self.toolwindow()
        steps = self.steps()
        steps[3]['block'] = True
        self.scenario(steps)
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\n'
                        '[Other]\ntype = fake\nprogram = scenario.json\n')
        one = [*self.start(run=True), 'wait-debug running', 'wait 300']
        two = [*one, 'debug-run Other', 'wait 500']
        out = self.run_editor([*one, 'print-debug-toolbar', 'echo --', 'debug-run Other', 'wait 500',
                               'print-debug-toolbar'])
        first, second = out[:out.index('--')], out[out.index('--') + 1:]
        self.assertEqual(self.widget(second)[0][2], self.widget(first)[0][2], out)   # not in the widget
        x, y, w = self.widget(second)[IC['MORE']]
        more = 'click %d %d' % (x + w // 2, y + w // 2)
        out = self.run_editor([*one, more, 'wait 200', 'print-menu', 'key Escape', 'echo --', *two[len(one):],
                               more, 'wait 200', 'print-menu', 'menu-pick Stop All (2)', 'wait 1500',
                               'print-debug'])
        first, second = out[:out.index('--')], out[out.index('--') + 1:]
        self.assertIn('Stop All (1)', first, first)
        self.assertIn('Stop All (2)', second, second)
        self.assertEqual([self.field(l, 'state') for l in self.debug_lines(second)], ['ended', 'ended'], second)

    def test_each_run_shows_its_own_lines(self):
        # two runs: the console holds the focused one's lines, not both; Rerun and Stop lead its strip
        self.toolwindow()
        steps = self.steps()
        steps[3]['block'] = True
        self.scenario(steps)
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\n'
                        '[Other]\ntype = fake\nprogram = scenario.json\n')
        out = self.run_editor([*self.start(run=True), 'wait-debug running', 'wait 300', 'debug-run Other',
                               'wait 500', 'print-debug-toolbar'])
        self.assertEqual(len([l for l in out if l.startswith('line ') and 'Running without debugging' in l]), 1, out)
        buttons = [[int(v) for v in l.split()[1:4]] for l in out if l.startswith('twbutton ')]
        self.assertEqual([b[0] for b in buttons[:2]], [IC['DBG_RERUN'], IC['DBG_STOP2']], out)
        self.assertEqual(len({b[1] for b in buttons}), 1, out)          # one column: the strip

    def test_panel_bar_terminal_and_tasks(self):
        # Terminal lists the shells, Run the tasks' tabs: a task run is under Run, Terminal goes back to the
        # shell, Run to the task
        self.toolwindow()
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\n\n'
                        '[Slow]\ntask = shell\ncommand = sleep 30\n')
        out = self.run_editor(['wait 100', 'cmd new_terminal', 'wait 300', 'print-debug-toolbar'])
        bar = self.pbar(out)
        self.assertTrue(bar['terminal'][1], out)
        tx, ty, tw_, th = bar['terminal'][0]
        rx, ry, rw, rh = bar['run'][0]
        cx, cy, cw = self.widget(out)[0]
        px, py, pw = self.widget(out)[IC['RUN_OUTLINE']]
        task = ['click %d %d' % (cx + cw // 2, cy + 4), 'menu-pick Slow', 'wait 100',
                'click %d %d' % (px + pw // 2, py + pw // 2)]
        out = self.run_editor(['wait 100', 'cmd new_terminal', 'wait 300', *task, 'wait 500',
                               'print-debug-toolbar', 'print-terminals', 'echo --',
                               'click %d %d' % (tx + tw_ // 2, ty + th // 2), 'wait 200', 'print-debug-toolbar',
                               'print-terminals', 'echo --',
                               'click %d %d' % (rx + rw // 2, ry + rh // 2), 'wait 200', 'print-debug-toolbar',
                               'print-terminals'])
        parts = [[]]
        for l in out:
            if l == '--':
                parts.append([])
            else:
                parts[-1].append(l)
        current = lambda p: [l for l in p if l.startswith('*term=')][0]
        self.assertTrue(self.pbar(parts[0])['run'][1], parts[0])
        self.assertIn('title=Slow', current(parts[0]), parts[0])
        self.assertTrue(self.pbar(parts[1])['terminal'][1], parts[1])
        self.assertIn('kind=shell', current(parts[1]), parts[1])
        self.assertTrue(self.pbar(parts[2])['run'][1], parts[2])
        self.assertIn('title=Slow', current(parts[2]), parts[2])

    def test_run_widget_lights_run_without_debugging(self):
        steps = self.steps()
        steps[3]['block'] = True
        self.scenario(steps)
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\n')
        out = self.run_editor([*self.start(run=True), 'wait-debug running', 'wait 100', 'print-debug-toolbar'])
        self.assertEqual(self.lit(out), [IC['RUN_OUTLINE']], out)

    def test_run_widget_environment(self):
        # launch.ini's environments: picked from the configuration's menu, named after it in the widget
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nurl = ${API_URL}\n\n'
                        '[env: Local]\nAPI_URL = http://localhost\n\n[env: Staging]\nAPI_URL = https://staging\n')
        out = self.run_editor(['wait 100', 'print-debug-toolbar'])
        cx, cy, cw = self.widget(out)[0]
        click = 'click %d %d' % (cx + 10, cy + 4)
        out = self.run_editor(['wait 100', click, 'print-menu', 'menu-pick Environment: Staging', 'wait 50',
                               'echo --', 'print-debug-toolbar', click, 'print-menu', 'key Escape',
                               'debug-start Run', 'dialog yes', 'wait-debug ended'])
        first, second = out[:out.index('--')], out[out.index('--'):]
        self.assertIn('Environment: Local', [l.strip() for l in first])
        self.assertIn('No environment  \u2713', [l.strip() for l in first])
        self.assertIn('Environment: Staging  \u2713', [l.strip() for l in second])
        self.assertGreater(self.widget(second)[0][2], cw)             # " · Staging" after the name
        self.assertEqual(self.args_sent()['url'], 'https://staging')

    def test_run_widget_more_and_spinner(self):
        # More: Run and Debug naming the configuration, Edit and Add Configuration, View Breakpoints; while a
        # session gets ready Debug is a spinner and the status bar says so, with x to stop it
        self.launch_ini()
        out = self.run_editor(['wait 100', 'print-debug-toolbar'])
        x, y, w = self.widget(out)[IC['MORE']]
        out = self.run_editor(['wait 100', 'click %d %d' % (x + w // 2, y + w // 2), 'print-menu'])
        for item in ("Run 'Run'", "Debug 'Run'", 'Edit Configurations\u2026', 'Add Configuration\u2026',
                     'View Breakpoints\u2026', 'View Language Servers\u2026', 'View Debuggers\u2026',
                     'View Formatters and Linters\u2026', 'Edit Color Scheme\u2026'):
            self.assertIn(item, out)
        out = self.run_editor([*self.start(), 'wait 300', 'print-debug', 'print-tips', 'print-status'],
                              mode='no-init-response')
        self.assertTrue(any('state=initializing' in l or 'state=starting' in l for l in self.debug_lines(out)), out)

    def test_run_widget_needs_configurations(self):
        out = self.run_editor(['wait 100', 'print-debug-toolbar'])
        self.assertEqual(self.widget(out), {}, out)

    def toolwindow(self):
        cfg = self.work / 'config/flint/config'
        cfg.write_text(cfg.read_text() + '\n[debug]\nlayout = toolwindow\n', encoding='utf-8')

    def tw(self, out):
        buttons = {int(l.split()[1]): tuple(int(v) for v in l.split()[2:5]) for l in out if l.startswith('twbutton ')}
        panes = {int(l.split()[1]): tuple(int(v) for v in l.split()[2:6]) for l in out if l.startswith('pane ')}
        return buttons, panes

    def test_tool_window_inline_values_button(self):
        # the eye after Mute Breakpoints turns the editor's inline values off and on again
        self.toolwindow()
        out = self.paused(['print-debug-toolbar', 'print-inline-values', 'echo --'], line=9)
        self.assertTrue([l for l in out if l.startswith('inline ')], out)
        x, y, size = [[int(v) for v in l.split()[2:5]] for l in out if l.startswith('twbutton %d ' % IC['EYE'])][0]
        click = 'click %d %d' % (x + size // 2, y + size // 2)
        out = self.paused([click, 'wait 100', 'print-inline-values', 'echo --', click, 'wait 100',
                           'print-inline-values'], line=9)
        cut = out.index('--')
        self.assertFalse([l for l in out[:cut] if l.startswith('inline ')], out)
        self.assertTrue([l for l in out[cut:] if l.startswith('inline ')], out)

    def test_tool_window(self):
        # [debug] layout = toolwindow: the Debug tab in the panel (the console one of its tabs) instead of the
        # sidebar's sections, and the title bar keeps only the run widget
        self.toolwindow()
        out = self.paused(['debug-watch add total', 'wait 200', 'print-panel-tabs', 'print-sidebar',
                           'print-debug-toolbar'], line=9)
        tab = [l for l in out if l.startswith('debug.debugger ')][0]
        self.assertIn('title=Debug ', tab)
        self.assertIn('visible', tab)
        self.assertIn('chosen', tab)
        for name in ('debug.variables', 'debug.watch', 'debug.callstack', 'debug.breakpoints'):
            self.assertIn('hidden', [l for l in out if l.startswith(name + ' ')][0])
        self.assertNotIn('visible', [l for l in out if l.startswith('debug.console ')][0])
        self.assertEqual(self.toolbar(out), {}, out)
        buttons, panes = self.tw(out)
        self.assertEqual([b for b in self.bar(out)], [IC[n] for n in (
            'DBG_RERUN', 'DBG_STOP2', 'DBG_RESUME', 'DBG_PAUSE2', 'DBG_STEP_OVER', 'DBG_STEP_INTO', 'DBG_STEP_OUT',
            'DBG_RUN_CURSOR', 'DBG_BPS', 'DBG_MUTE', 'EYE')], out)
        self.assertEqual([l.split()[1] for l in out if l.startswith('chip ')], ['0'], out)
        frames, field, watches, values = (panes[i] for i in range(4))
        self.assertLess(frames[0], field[0])
        self.assertEqual(field[0], watches[0])
        self.assertLess(field[1], watches[1])
        self.assertLess(watches[1], values[1])
        rows = self.rows(self.run_editor(['bp %s 9' % self.src, *self.start(), 'wait-debug paused', 'wait 100',
                                          'print-debug-tree stack'], ))
        self.assertTrue(rows)

    def bar(self, out):
        return [int(l.split()[1]) for l in out if l.startswith('twbutton ')]

    def test_tool_window_buttons_and_panes(self):
        self.toolwindow()
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        out = self.run_editor([*self.start(), 'wait-debug paused', 'debug-watch add total', 'wait 200',
                               'print-debug-toolbar'])
        buttons, panes = self.tw(out)
        x, y, size = buttons[IC['DBG_STEP_OVER']]
        vx, vy, vw, vh = panes[3]
        sx, sy, _ = buttons[IC['DBG_STOP2']]
        out = self.run_editor([*self.start(), 'wait-debug paused', 'debug-watch add total', 'wait 200',
                               'click %d %d' % (x + size // 2, y + size // 2), 'wait-debug paused', 'print-debug',
                               'click %d %d' % (vx + vw // 2, vy + vh - 4), 'wait 100', 'print-debug-toolbar',
                               'key Tab', 'wait 50', 'print-debug-toolbar', 'key Tab', 'wait 50', 'print-debug-toolbar',
                               'key shift+Tab', 'wait 50', 'print-debug-toolbar',
                               'click %d %d' % (sx + size // 2, sy + size // 2), 'wait-debug ended', 'print-debug'])
        sessions = self.debug_lines(out)
        self.assertEqual(self.field(sessions[0], 'reason'), 'step', out)
        self.assertEqual(self.field(sessions[1], 'state'), 'ended', out)
        self.assertEqual([l for l in out if l.startswith('twpane=')], ['twpane=3', 'twpane=0', 'twpane=1', 'twpane=0'])

    def test_tool_window_console_and_session_chip(self):
        self.toolwindow()
        out = self.paused(['wait 200', 'print-debug-toolbar'], line=9)
        sub = {int(l.split()[1]): [int(v) for v in l.split()[2:5]] for l in out if l.startswith('sub ')}
        chip = [[int(v) for v in l.split()[2:5]] for l in out if l.startswith('chip ')][0]
        x, y, w = sub[1]
        out = self.paused(['wait 200', 'click %d %d' % (x + w // 2, y + 8), 'wait 100', 'type 1+1', 'key Return',
                           'wait 300', 'print-console', 'print-debug-toolbar'], line=9)
        self.assertIn('twsub=1', out)
        self.assertTrue(any('1+1' in l for l in out), out)
        cx, cy, cw = chip
        size = 16
        out = self.paused(['wait 200', 'click %d %d' % (cx + cw - 6 - size // 2, cy + 12), 'wait-debug ended',
                           'wait 100', 'print-debug-toolbar', 'print-debug'], line=9)
        self.assertFalse([l for l in out if l.startswith('chip ')], out)

    def test_tool_window_one_chip_for_a_launcher_and_its_child(self):
        # a session that started a child (startDebugging) shares the child's chip, also once both are over
        self.toolwindow()
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        out = self.run_editor([*self.start(), 'wait-debug paused', 'wait 800', 'print-debug-toolbar', 'echo --',
                               'debug-stop', 'wait-debug ended', 'wait 800', 'print-debug-toolbar', 'print-debug'],
                              mode='child')
        first, second = out[:out.index('--')], out[out.index('--') + 1:]
        self.assertEqual(len([l for l in first if l.startswith('chip ')]), 1, first)
        self.assertEqual([self.field(l, 'state') for l in self.debug_lines(second)], ['ended', 'ended'], second)
        self.assertEqual(len([l for l in second if l.startswith('chip ')]), 1, second)

    def test_stop_on_a_child_session_stops_its_run(self):
        # the chip of a launcher with a child focuses the child: Stop ends the run (launcher and child), so
        # no launcher is left running under the chip and a second Stop does not reach another session
        self.toolwindow()
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        prep = [*self.start(), 'wait-debug paused', 'wait 800']
        out = self.run_editor([*prep, 'print-debug-toolbar'], mode='child')
        slot, x, y, w = [[int(v) for v in l.split()[1:5]] for l in out if l.startswith('chip ')][0]
        self.assertEqual(slot, 1, out)                                  # the child's
        out = self.run_editor([*prep, 'click %d %d' % (x + 20, y + 12), 'wait 200', 'cmd debug_stop',
                               'wait 1500', 'print-debug'], mode='child')
        self.assertEqual([self.field(l, 'state') for l in self.debug_lines(out)], ['ended', 'ended'], out)

    def test_tool_window_one_chip_for_a_run_of_several_children(self):
        # a run whose launcher starts several children (js-debug: a session for each node process) is one
        # chip, named as its configuration, while it runs and once it is over; its x puts the run away
        self.toolwindow()
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        out = self.run_editor([*self.start(), 'wait-debug paused', 'wait 1200', 'print-debug', 'print-debug-toolbar',
                               'echo --', 'debug-stop', 'wait-debug ended', 'wait 1200', 'print-debug-toolbar',
                               'print-debug'], mode='children')
        first, second = out[:out.index('--')], out[out.index('--') + 1:]
        self.assertEqual(len(self.debug_lines(first)), 3, first)
        self.assertEqual(len([l for l in first if l.startswith('chip ')]), 1, first)
        self.assertEqual(len([l for l in second if l.startswith('chip ')]), 1, second)
        cx, cy, cw = [[int(v) for v in l.split()[2:5]] for l in second if l.startswith('chip ')][0]
        out = self.run_editor([*self.start(), 'wait-debug paused', 'wait 1200', 'debug-stop', 'wait-debug ended',
                               'wait 1200', 'click %d %d' % (cx + cw - 6 - 8, cy + 12), 'wait 200',
                               'print-debug-toolbar'], mode='children')
        self.assertFalse([l for l in out if l.startswith('chip ')], out)       # the whole run went

    def test_tool_window_console_long_lines_and_clear(self):
        # a line longer than the console is read to its end by scrolling sideways; a run's start and
        # end are said once though it had two sessions; Clear sits right after the tabs
        self.toolwindow()
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        prep = [*self.start(), 'wait-debug paused', 'wait 800']
        out = self.run_editor([*prep, 'print-debug-toolbar'], mode='child')
        sub = {int(l.split()[1]): [int(v) for v in l.split()[2:5]] for l in out if l.startswith('sub ')}
        x, y, w = sub[1]
        out = self.run_editor([*prep, 'click %d %d' % (x + w // 2, y + 8), 'wait 100', 'type ' + 'x' * 400,
                               'key Return', 'wait 300', 'print-debug-toolbar'], mode='child')
        cx, cy, cw, ch = [[int(v) for v in l.split()[1:5]] for l in out if l.startswith('conrect ')][0]
        clear = [int(l.split()[2]) for l in out if l.startswith('twbutton %d ' % IC['DBG_TRASH'])]
        self.assertTrue(clear and clear[0] < cx, out)                   # in the bar left of its lines
        self.assertTrue([l for l in out if l.startswith('conhscroll=0 ')], out)
        out = self.run_editor([*prep, 'click %d %d' % (x + w // 2, y + 8), 'wait 100', 'type ' + 'x' * 400,
                               'key Return', 'wait 300', 'move %d %d' % (cx + cw // 2, cy + ch // 2),
                               'scroll-x 100000', 'wait 100', 'print-debug-toolbar', 'echo --',
                               'scroll-x -100000', 'wait 100', 'print-debug-toolbar', 'echo --',
                               'debug-stop', 'wait-debug ended', 'wait 800', 'print-console'], mode='child')
        first, rest = out[:out.index('--')], out[out.index('--') + 1:]
        second, console = rest[:rest.index('--')], rest[rest.index('--') + 1:]
        far = [int(l.split()[0].split('=')[1]) for l in first if l.startswith('conhscroll=')][0]
        self.assertGreater(far, 400, first)          # past the view's width, to the line's end
        self.assertTrue([l for l in second if l.startswith('conhscroll=0 ')], second)
        self.assertEqual(len([l for l in console if l.endswith('Debug session ended')]), 1, console)
        self.assertEqual(len([l for l in console if l.endswith('Starting the debugger')]), 1, console)

    def test_tool_window_console_soft_wrap(self):
        # Soft Wrap, the button after Clear: a long line takes the rows it needs and nothing scrolls
        # sideways; pressed again, it is one row
        self.toolwindow()
        prep = ['wait 200']
        out = self.paused([*prep, 'print-debug-toolbar'], line=9)
        sub = {int(l.split()[1]): [int(v) for v in l.split()[2:5]] for l in out if l.startswith('sub ')}
        x, y, w = sub[1]
        console = [*prep, 'click %d %d' % (x + w // 2, y + 8), 'wait 100', 'type ' + 'x' * 400, 'key Return',
                   'wait 300', 'print-debug-toolbar']
        out = self.paused(console, line=9)
        wrap = [[int(v) for v in l.split()[2:5]] for l in out if l.startswith('twbutton %d ' % IC['DBG_WRAP'])][0]
        cx, cy, cw, ch = [[int(v) for v in l.split()[1:5]] for l in out if l.startswith('conrect ')][0]
        rows = [int(l.split('conrows=')[1]) for l in out if l.startswith('conhscroll=')][0]
        click = 'click %d %d' % (wrap[0] + wrap[2] // 2, wrap[1] + wrap[2] // 2)
        out = self.paused([*console, 'echo --', click, 'wait 100', 'move %d %d' % (cx + cw // 2, cy + ch // 2),
                           'scroll-x 100000', 'wait 100', 'print-debug-toolbar', 'echo --', click, 'wait 100',
                           'print-debug-toolbar'], line=9)
        rest = out[out.index('--') + 1:]
        wrapped, back = rest[:rest.index('--')], rest[rest.index('--') + 1:]
        state = [l for l in wrapped if l.startswith('conhscroll=')][0]
        self.assertTrue(state.startswith('conhscroll=0 '), wrapped)
        self.assertGreaterEqual(int(state.split('conrows=')[1]), rows + 2, wrapped)
        self.assertEqual([int(l.split('conrows=')[1]) for l in back if l.startswith('conhscroll=')], [rows], back)

    def test_tool_window_console_drag_selects_characters(self):
        # dragging in the console selects characters, from the one pressed on to the pointer's, over
        # lines. A click alone selects its line, as before
        self.toolwindow()
        self.scenario([{'output': l + '\n'} for l in ('first line of output', 'second line here', 'third one')], exit_code=0)
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\n')
        start = [*self.start(), 'wait-debug ended', 'wait 300']
        out = self.run_editor([*start, 'print-debug-toolbar'])
        sub = {int(l.split()[1]): [int(v) for v in l.split()[2:5]] for l in out if l.startswith('sub ')}
        x, y, w = sub[1]
        console = [*start, 'click %d %d' % (x + w // 2, y + 8), 'wait 200']
        out = self.run_editor([*console, 'print-debug-toolbar'])
        cx, cy, cw, ch = [int(v) for v in [l for l in out if l.startswith('conrect ')][0].split()[1:]]
        out = self.run_editor([*console, 'click %d %d' % (cx + 80, cy + 30), 'wait 100', 'print-debug-toolbar'])
        self.assertFalse([l for l in out if l.startswith('sel ')])
        self.assertTrue([l for l in out if l.startswith('lines=') and ' cur=1 ' in l])
        out = self.run_editor([*console, 'move %d %d' % (cx + 8, cy + 30), 'wait 50', 'down', 'wait 50',
                               'move %d %d' % (cx + 400, cy + 52), 'wait 50', 'up', 'wait 100', 'print-debug-toolbar'])
        sel = [l for l in out if l.startswith('sel ')][0].split()[1]
        a, b = sel.split('-')
        self.assertEqual(a, '1.0')                                   # line 0 is flint's own note
        self.assertEqual(b.split('.')[0], '2')
        self.assertGreater(int(b.split('.')[1]), len('second line here'))

    def test_tool_window_console_side_bar_filter_and_scroll_to_end(self):
        # the console's buttons are down its left side: Scroll to the End, Soft Wrap, Format Logs, Clear,
        # Filter. Filter opens a field after the tabs: only the lines holding its text show; Escape
        # closes it and every line shows again
        self.toolwindow()
        self.scenario([{'output': l + '\n'} for l in ('first line of output', 'Second line here', 'third one')], exit_code=0)
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\n')
        start = [*self.start(), 'wait-debug ended', 'wait 300']
        out = self.run_editor([*start, 'print-debug-toolbar'])
        sub = {int(l.split()[1]): [int(v) for v in l.split()[2:5]] for l in out if l.startswith('sub ')}
        x, y, w = sub[1]
        console = [*start, 'click %d %d' % (x + w // 2, y + 8), 'wait 200']
        out = self.run_editor([*console, 'print-debug-toolbar'])
        at = lambda name: [[int(v) for v in l.split()[2:5]] for l in out if l.startswith('twbutton %d ' % IC[name])][0]
        side = [at(n) for n in ('DBG_END', 'DBG_WRAP', 'DBG_FORMAT', 'DBG_TRASH', 'FILTER')]
        cx = [int(v) for v in [l for l in out if l.startswith('conrect ')][0].split()[1:]][0]
        for bx, by, size in side:
            self.assertLess(bx + size, cx + 1)                      # left of the lines
            self.assertGreater(by, y + 20)                          # under the bar
        self.assertLess(side[0][1], side[1][1])
        press = lambda b: 'click %d %d' % (b[0] + b[2] // 2, b[1] + b[2] // 2)
        text = lambda o: [l.split(' ', 3)[3] for l in o if l.startswith('line ') and l.count(' ') >= 3]
        out2 = self.run_editor([*console, press(side[4]), 'wait 100', 'type SECOND', 'wait 100', 'print-debug-toolbar'])
        self.assertEqual(text(out2), ['Second line here'])
        out2 = self.run_editor([*console, press(side[4]), 'wait 100', 'type second', 'wait 100', 'key Escape', 'wait 100',
                                'print-debug-toolbar'])
        self.assertIn('first line of output', text(out2))
        self.assertIn('third one', text(out2))
        # Scroll to the End: scrolled up the console no longer follows its last line; the button brings
        # it back
        self.scenario([{'output': 'line %d\n' % k} for k in range(60)], exit_code=0)
        up = [*console, 'move %d %d' % (cx + 100, side[0][1] + 40), 'scroll -300', 'wait 100']
        out2 = self.run_editor([*up, 'print-debug-toolbar'])
        self.assertTrue([l for l in out2 if l.startswith('lines=') and ' follow=0 ' in l], out2)
        out2 = self.run_editor([*up, press(side[0]), 'wait 100', 'print-debug-toolbar'])
        self.assertTrue([l for l in out2 if l.startswith('lines=') and ' follow=1 ' in l], out2)

    def test_tool_window_console_format_logs(self):
        # Format Logs, the button after Soft Wrap: a JSON object, key=value pairs and tab or comma
        # separated lines (named by their header line) show a row for each field; prose stays as it is
        self.toolwindow()
        cfg = self.work / 'config/flint/config'
        cfg.write_text(cfg.read_text() + '\n[terminal]\nheight = 900\n', encoding='utf-8')
        # keys in the theme's type color: flint-dark with a type color nothing else has
        themes = self.work / 'config/flint/themes'
        themes.mkdir(parents=True, exist_ok=True)
        base = (debughost.ROOT / 'runtime/themes/flint-dark.theme').read_text()
        (themes / 'keys-test.theme').write_text(re.sub(r'(?m)^type\s*=.*$', 'type = #ff2d95', base)
                                                .replace('name = ', 'name = Keys ', 1))
        ui = '[ui]\nfollow_system = false\ntheme = keys-test\n'
        text = cfg.read_text()
        cfg.write_text(text.replace('[ui]\n', ui) if '[ui]\n' in text else text + '\n' + ui)
        key_color = (0xff, 0x2d, 0x95)
        shot = self.work / 'console.ppm'
        lines = ['{"level":"INFO","msg":"Queue, created","tenant":{"id":"f5","tags":["a","b"]},"n":3}',
                 'ts=12:00 level=warn msg="disk almost full" free=3%',
                 'name\tqty\tprice', 'widget-long\t2\t9.50',
                 'a,"b, c",d', '1,"x, y",3', 'Hello, world, this is prose', 'plain line']
        self.scenario([{'output': l + '\n'} for l in lines], exit_code=0)
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\n')
        start = ['resize 1000 1400', 'wait 100', *self.start(), 'wait-debug ended', 'wait 300']     # room for every row
        out = self.run_editor([*start, 'print-debug-toolbar'])
        sub = {int(l.split()[1]): [int(v) for v in l.split()[2:5]] for l in out if l.startswith('sub ')}
        x, y, w = sub[1]
        console = [*start, 'click %d %d' % (x + w // 2, y + 8), 'wait 200']
        out = self.run_editor([*console, 'print-debug-toolbar', f'shot {shot}'])
        near = lambda c: sum(abs(a - b) for a, b in zip(c, key_color)) <= 12
        before = sum(map(near, ppm_pixels(shot)))     # the editor's own types
        fmt = [[int(v) for v in l.split()[2:5]] for l in out if l.startswith('twbutton %d ' % IC['DBG_FORMAT'])][0]
        text = lambda o: [l.split(' ', 3)[3] if l.count(' ') >= 3 else '' for l in o if l.startswith('line ')]
        self.assertIn(lines[0], text(out))                  # as it came
        out = self.run_editor([*console, 'click %d %d' % (fmt[0] + fmt[2] // 2, fmt[1] + fmt[2] // 2),
                               'wait 200', 'print-debug-toolbar', f'shot {shot}'])
        self.assertGreater(sum(map(near, ppm_pixels(shot))), before + 200)     # and the keys
        got = text(out)
        for row in ['level   INFO', 'msg     Queue, created', 'tenant  {"id":"f5","tags":["a","b"]}', 'n       3',
                    'ts     12:00', 'level  warn', 'msg    disk almost full', 'free   3%',
                    'name    qty price', 'name   widget-long', 'qty    2', 'price  9.50',
                    'a,"b, c",d', 'a     1', 'b, c  x, y', 'd     3',
                    'Hello, world, this is prose', 'plain line']:
            self.assertIn(row, got)
        self.assertNotIn(lines[0], got)

    def test_inline_values_skip_prose_and_other_functions(self):
        # a variable's name in a comment or a string is prose, and one in another function (above the
        # paused line's top-level definition) is another variable: no value for it there
        text = self.src.read_text()
        lines = text.split('\n')
        lines[1] = '    int total = a + b;'
        lines[4] = 'int main(void) { const char *t = "total"; /* the total */'
        lines[6] = '    for (int i = 0; i < 3; i++) // total so far'
        self.src.write_text('\n'.join(lines))
        out = self.paused(['wait 300', 'print-inline-values'], line=9)
        self.assertIn('inline 6     total = 3', out)
        self.assertFalse([l for l in out if (l.startswith('inline 5 ') or l.startswith('inline 7 ')) and 'total' in l], out)
        self.assertFalse([l for l in out if l.startswith('inline 2 ')], out)

    def test_inline_values(self):
        # the paused frame's lines up to the paused one show the values of the variables they name
        out = self.paused(['wait 300', 'print-inline-values'], line=9)
        self.assertIn('inline 6     total = 3', out)
        self.assertIn('inline 8     total = 3', out)
        self.assertFalse([l for l in out if l.startswith('inline 9 ') or l.startswith('inline 10 ')], out)
        cfg = self.work / 'config/flint/config'
        text = cfg.read_text()
        cfg.write_text(text + '\n[debug]\ninline_values_lines = 2\n', encoding='utf-8')
        out = self.paused(['wait 300', 'print-inline-values'], line=9)
        self.assertEqual([l for l in out if l.startswith('inline ')], ['inline 8     total = 3'], out)
        cfg.write_text(text, encoding='utf-8')
        cfg = self.work / 'config/flint/config'
        cfg.write_text(cfg.read_text() + '\n[debug]\ninline_values = false\n', encoding='utf-8')
        out = self.paused(['wait 300', 'print-inline-values'], line=9)
        self.assertFalse([l for l in out if l.startswith('inline ')], out)

    def test_run_to_cursor(self):
        # a breakpoint for the time it takes, gone at the stop
        out = self.paused(['wait 200', 'key ctrl+Home', *['key Down'] * 8, 'cmd debug_run_to_cursor',
                           'wait 100', 'wait-debug paused', 'wait 100', 'print-debug', 'print-bps'], line=6)
        session = self.debug_lines(out)[-1]
        self.assertEqual(self.field(session, 'reason'), 'breakpoint', out)
        self.assertTrue(self.field(session, 'at').endswith('a.c:9'), session)
        bps = [l for l in out if l.endswith('msg=') or ' enabled=' in l]
        self.assertEqual(len(bps), 1, bps)
        self.assertIn(' 6 enabled=1', bps[0])

    def test_evaluate_expression(self):
        # the identifier at the cursor in the Debug tab's field; Enter puts its result at the top of the
        # watches, the next one replaces it, and it is not kept with the watches
        self.toolwindow()
        out = self.paused(['debug-watch add p', 'wait 200', 'key ctrl+Home', *['key Down'] * 5, *['key Right'] * 9,
                           'cmd debug_evaluate', 'print-debug-toolbar', 'key Return', 'wait 300',
                           'print-watch', 'echo --', 'cmd debug_evaluate', 'key ctrl+a', 'type total + 1',
                           'key Return', 'wait 300', 'print-watch', 'print-debug-toolbar'], line=9)
        first = out[:out.index('--')]
        self.assertIn('twpane=1', first)
        self.assertEqual([l for l in first if ' : ' in l][0], 'total = 3 : int', first)
        second = out[out.index('--'):]
        watches = [l for l in second if ' : ' in l or ' = ' in l]
        self.assertTrue(watches[0].startswith('total + 1 = '), second)
        self.assertFalse([l for l in watches if l.startswith('total = ')], second)
        self.assertIn('twpane=2', second)
        kept = [f.read_text(errors='replace') for f in self.work.rglob('*') if f.is_file() and '\tw\t' in
                ('\t' + f.read_text(errors='replace').replace('\n', '\t'))]
        self.assertEqual(len(kept), 1, kept)
        self.assertIn('w\tp\n', kept[0])
        self.assertNotIn('w\ttotal', kept[0])

    def test_add_watch_from_the_field(self):
        self.toolwindow()
        out = self.paused(['wait 200', 'cmd debug_evaluate', 'key ctrl+a', 'type total', 'key shift+ctrl+Return',
                           'wait 300', 'print-watch'], line=9)
        self.assertIn('total = 3 : int', out)
        kept = [f.read_text(errors='replace') for f in self.work.rglob('*') if f.is_file() and '\tw\t' in
                ('\t' + f.read_text(errors='replace').replace('\n', '\t'))]
        self.assertTrue(kept and 'w\ttotal\n' in kept[0], kept)

    def test_breakpoints_dialog(self):
        # View Breakpoints: the dialog; the list's cursor shows the breakpoint's options, a field applies
        # with Enter, Space turns it off, Delete removes it, Escape closes
        out = self.paused(['bp %s 3 cond=total>1' % self.src, 'wait 100', 'cmd debug_view_breakpoints', 'wait 100',
                           'key Down', 'wait 100', 'print-bp-dialog', 'key Tab', 'key Tab', 'type 2', 'key Return',
                           'wait 100', 'print-bps', 'key shift+Tab', 'key shift+Tab', 'key space', 'wait 100',
                           'print-bps', 'echo --', 'key Delete', 'wait 100', 'print-bps', 'key Escape', 'wait 50',
                           'print-bp-dialog'], line=9)
        first = out[:out.index('--')]
        self.assertIn('head=a.c:3', first)
        self.assertIn('field 1 total>1', first)
        self.assertTrue(any(l.startswith('preview 3 ') and 'return s;' in l for l in first), first)
        bp3 = [l for l in first if ' 3 enabled=' in l]
        self.assertIn('hits=2', bp3[0], bp3)
        self.assertIn('enabled=0', bp3[1], bp3)
        second = out[out.index('--'):]
        self.assertFalse([l for l in second if ' 3 enabled=' in l], second)
        self.assertTrue([l for l in second if ' 9 enabled=' in l], second)
        self.assertIn('bpdialog open=0', ' '.join(second))

    def test_breakpoints_dialog_mute_and_remove_all(self):
        # the dialog's Mute button mutes every breakpoint (nothing reaches the session) and its Remove all
        # button takes every breakpoint away
        pre = ['bp %s 3' % self.src, 'wait 100', 'cmd debug_view_breakpoints', 'wait 100']
        out = self.paused([*pre, 'print-bp-dialog'], line=9)
        part = {int(l.split()[1]): [int(v) for v in l.split()[2:6]] for l in out if l.startswith('part ')}
        mx, my, mw, mh = part[8]
        cx, cy, cw, ch = part[9]
        self.assertGreater(mw, 0, out)
        self.assertGreater(cx, mx, out)
        out = self.paused([*pre, 'click %d %d' % (mx + mw // 2, my + mh // 2), 'wait 200', 'print-dap-log', 'echo --',
                           'click %d %d' % (cx + cw // 2, cy + ch // 2), 'wait 200', 'print-bps',
                           'print-bp-dialog'], line=9)
        first = out[:out.index('--')]
        sent = [l for l in first if '"command":"setBreakpoints"' in l]
        self.assertIn('"breakpoints":[]', sent[-1], sent)
        second = out[out.index('--'):]
        self.assertFalse([l for l in second if ' enabled=' in l], second)
        self.assertIn('bpdialog open=1', ' '.join(second))

    def test_mute_breakpoints(self):
        self.toolwindow()
        out = self.paused(['wait 100', 'cmd debug_mute_breakpoints', 'wait 200', 'print-dap-log', 'echo --',
                           'cmd debug_mute_breakpoints', 'wait 200', 'print-dap-log'], line=9)
        first = out[:out.index('--')]
        sent = [l for l in first if '"command":"setBreakpoints"' in l]
        self.assertIn('"breakpoints":[]', sent[-1], sent)
        second = out[out.index('--'):]
        sent = [l for l in second if '"command":"setBreakpoints"' in l]
        self.assertIn('"breakpoints":[{"line":9}]', sent[-1], sent)

    def hover_card(self, col, extra=()):
        h = self.proj / 'h.c'
        h.write_text('int f(void) {\n    return use(cfg) + total;\n}\n')
        locals_ = {'total': 3, 'cfg': {'arch': 'arm64', 'enabled': True, 'timeout': 30,
                                       'plugin': {'apiKey': 'abcd', 'retries': 3, 'overrides': {},
                                                  'limits': {'max': {'n': 5}}}}}
        self.scenario([{'file': h.as_posix(), 'line': 2, 'function': 'f', 'locals': locals_}])
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        out = self.run_editor([*self.start(), 'wait-debug paused', 'print-xy 2 %d' % col], files=('h.c',))
        x, y = map(int, out[-1].split())
        return self.run_editor([*self.start(), 'wait-debug paused', 'wait 300', 'move %d %d' % (x + 2, y),
                                'wait 700', 'wait 600', *extra, 'print-value-card', 'print-tip'], files=('h.c',))

    def test_hover_card(self):
        # the value under the pointer as code: its type, its members four levels down
        out = self.hover_card(16)                       # cfg
        lines = [l for l in out if l.startswith('hover ')]
        self.assertEqual(lines[0], 'hover 0 dict', out)
        for line in ("hover 1   arch: \"arm64\"", 'hover 1   enabled: true', 'hover 1   timeout: 30',
                     'hover 4   plugin: dict', 'hover 1     apiKey: "abcd"', 'hover 1     retries: 3',
                     'hover 4     limits: dict', 'hover 4       max: dict', 'hover 1         n: 5'):
            self.assertIn(line, lines)
        self.assertFalse([l for l in out if l.startswith('tip=') and 'cfg' in l], out)   # no tooltip besides

    def test_hover_card_stays_under_the_pointer_and_scrolls(self):
        # the pointer moved onto the card keeps it; the wheel there scrolls a card taller than its room
        h = self.proj / 'h.c'
        h.write_text('int f(void) {\n    return use(cfg) + total;\n}\n')
        locals_ = {'total': 3, 'cfg': {'m%02d' % i: i for i in range(40)}}
        self.scenario([{'file': h.as_posix(), 'line': 2, 'function': 'f', 'locals': locals_}])
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        out = self.run_editor([*self.start(), 'wait-debug paused', 'print-xy 2 16'], files=('h.c',))
        x, y = map(int, out[-1].split())
        hover = [*self.start(), 'wait-debug paused', 'wait 300', 'move %d %d' % (x + 2, y), 'wait 700', 'wait 600']
        out = self.run_editor([*hover, 'print-value-card'], files=('h.c',))
        cx, cy, cw, ch = [int(v) for v in [l for l in out if l.startswith('card ')][0].split()[1:5]]
        out = self.run_editor([*hover, 'move %d %d' % (cx + cw // 2, cy + ch // 2), 'wait 900', 'print-value-card',
                               'echo --', 'scroll 3', 'wait 100', 'print-value-card'], files=('h.c',))
        cut = out.index('--')
        self.assertIn('hover 0 dict', out[:cut], out)
        self.assertIn('scroll=0', [l for l in out[:cut] if l.startswith('card ')][0], out)
        after = [l for l in out[cut:] if l.startswith('card ')][0]
        self.assertGreater(int(after.split('scroll=')[1]), 0, out)

    def test_hover_card_of_a_plain_value(self):
        out = self.hover_card(25)                       # total
        self.assertIn('hover 2 total = 3', out)

    def test_debug_tab_is_its_chips_and_the_bar_hides_the_panel(self):
        # the Debugger tab has no tab of its own in the panel's strip, its sessions' chips stand there; the
        # bar down the window's side stays while the panel is hidden: its lit entry hides the panel, a
        # click again opens it on the same tab
        self.toolwindow()
        out = self.paused(['wait 100', 'print-panel-tabs', 'print-debug-toolbar'], line=9)
        tab = [l for l in out if l.startswith('tab debug.debugger ')][0]
        chip = [[int(v) for v in l.split()[2:5]] for l in out if l.startswith('chip ')][0]
        self.assertEqual(int(tab.split('x=')[1].split()[0]), chip[0] - 4, out)    # the chips are the tab
        top = int([l for l in out if l.startswith('debug.debugger ')][0].split('at=')[1].split(',')[1].split()[0])
        self.assertLess(chip[1], top, out)                                      # in the strip, over the body
        bar = self.pbar(out)
        self.assertTrue(bar['debug'][1], out)
        x, y, w, h = bar['debug'][0]
        click = 'click %d %d' % (x + w // 2, y + h // 2)
        out = self.paused(['wait 100', click, 'wait 100', 'print-panels', 'print-debug-toolbar', 'echo --',
                           click, 'wait 100', 'print-panels', 'print-panel-tabs', 'print-debug-toolbar'], line=9)
        first, second = out[:out.index('--')], out[out.index('--') + 1:]
        self.assertIn('explorer=0 agents=0 term=0', first)
        self.assertEqual(self.pbar(first)['debug'][0], [x, y, w, h], first)    # still there, not lit
        self.assertFalse(self.pbar(first)['debug'][1], first)
        self.assertIn('explorer=0 agents=0 term=1', second)
        self.assertIn('chosen', [l for l in second if l.startswith('debug.debugger ')][0], second)
        self.assertTrue(self.pbar(second)['debug'][1], second)

    def test_full_width_panel(self):
        # [ui] panel_full_width: the panel spans the window, the explorer above it
        self.toolwindow()
        cfg = self.work / 'config/flint/config'
        cfg.write_text(cfg.read_text().replace('[ui]\n', '[ui]\npanel_full_width = true\n', 1), encoding='utf-8')
        out = self.paused(['cmd toggle_sidebar', 'wait 200', 'print-panel-tabs', 'print-sidebar'], line=9)
        tab = [l for l in out if l.startswith('debug.debugger ')][0]
        self.assertIn('at=40,', tab)                # right of the panel's bar (panelbar.s)
        self.assertIn('size=960x', tab)
        explorer = [l for l in out if l.startswith('explorer ')][0]
        ey, eh = int(explorer.split('at=')[1].split(',')[1].split()[0]), int(explorer.split('size=')[1].split('x')[1].split()[0])
        self.assertLessEqual(ey + eh, int(tab.split('at=40,')[1].split()[0]), out)

    def test_drag_the_frames_divider(self):
        # the line between the frames and the values is a handle: a drag sets [debug] frames_width
        self.toolwindow()
        out = self.paused(['wait 100', 'print-debug-toolbar'], line=9)
        _, panes = self.tw(out)
        fx, fy, fw, fh = panes[0]
        out = self.paused(['wait 100', 'move %d %d' % (fx + fw, fy + fh // 2), 'down', 'wait 50',
                           'move %d %d' % (fx + 480, fy + fh // 2), 'wait 50', 'up', 'wait 200', 'print-debug-toolbar'],
                          line=9)
        _, panes = self.tw(out)
        self.assertEqual(panes[0][2], 480, panes)  # half the tab: 1000 less the panel's bar
        cfg = (self.work / 'config/flint/config').read_text()
        self.assertIn('frames_width = 50', cfg)

    def test_run_spins_its_own_button(self):
        # a run without debugging that gets ready spins Run, not Debug; it opens on the Console
        self.toolwindow()
        self.launch_ini()
        out = self.run_editor([*self.start(run=True), 'wait 300', 'print-debug-toolbar'], mode='no-init-response')
        icons = [int(l.split()[1]) for l in out if l.startswith('widget ')]
        spin = range(IC['SPINA0'], IC['SPINA15'] + 1)
        self.assertTrue(any(i in spin for i in icons[1:2]), icons)          # Run
        self.assertIn(IC['DBG_BUG'], icons, icons)                          # Debug as it is
        self.assertIn('twsub=1', out)
        out = self.run_editor([*self.start(), 'wait 300', 'print-debug-toolbar'], mode='no-init-response')
        icons = [int(l.split()[1]) for l in out if l.startswith('widget ')]
        self.assertIn(IC['RUN_OUTLINE'], icons, icons)
        self.assertTrue(any(i in spin for i in icons[2:3]), icons)          # Debug
        self.assertIn('twsub=1', out)                                       # it starts on the Console

    def test_a_stop_shows_threads_and_variables_and_a_step_keeps_the_console(self):
        # a session starts on the Console; a breakpoint's stop brings Threads & Variables; with the Console
        # chosen again a step leaves it there
        self.toolwindow()
        out = self.paused(['wait 200', 'print-debug-toolbar'], line=9)
        self.assertIn('twsub=0', out)
        self.assertIn('twpane=0', out)                  # the call stack's pane
        sub = [l for l in out if l.startswith('sub 1 ')][0].split()
        x, y, w = int(sub[2]), int(sub[3]), int(sub[4])
        out = self.paused(['wait 200', 'click %d %d' % (x + w // 2, y + 10), 'wait 100', 'cmd debug_step_over',
                           'wait-debug paused', 'wait 200', 'print-debug-toolbar'], line=9)
        self.assertIn('twsub=1', out)

    def test_console_lines_select_and_copy(self):
        # the Debug Console's lines: a click selects one, Ctrl+C (Cmd+C) copies it when the field has no
        # selection
        self.toolwindow()
        out = self.paused(['wait 200', 'print-debug-toolbar'], line=9)
        sub = [l for l in out if l.startswith('sub 1 ')][0].split()
        sx, sy, sw = int(sub[2]), int(sub[3]), int(sub[4])
        tab = ['click %d %d' % (sx + sw // 2, sy + 10), 'wait 200']
        out = self.paused(['wait 200', *tab, 'print-debug-toolbar', 'print-console'], line=9)
        x, y, w, h = map(int, [l for l in out if l.startswith('conrect ')][0].split()[1:])
        out = self.paused(['wait 200', *tab, 'click %d %d' % (x + 40, y + 6), 'wait 100', 'key ctrl+c',
                           'wait 100', 'print-console', 'print-clip'], line=9)
        lines = [l for l in out if l.startswith('console ') or l.startswith('info ') or l.startswith('stdout ')]
        self.assertTrue(lines, out)
        text = lines[0].split(' ', 1)[1]                 # the clipboard holds the line and its newline
        self.assertTrue([l for l in out if l.startswith('text=%d ' % (len(text.encode()) + 1))], out)

    def test_clear_console(self):
        # Console's bin at the toolbar's right empties it; the command does too
        self.toolwindow()
        out = self.paused(['wait 200', 'print-debug-toolbar'], line=9)
        sub = {int(l.split()[1]): [int(v) for v in l.split()[2:5]] for l in out if l.startswith('sub ')}
        x, y, w = sub[1]
        out = self.paused(['wait 200', 'click %d %d' % (x + w // 2, y + 8), 'wait 100', 'print-debug-toolbar',
                           'print-console'], line=9)
        buttons, _ = self.tw(out)
        self.assertTrue([l for l in out if 'total=' in l], out)
        bx, by, size = buttons[IC['DBG_TRASH']]
        out = self.paused(['wait 200', 'click %d %d' % (x + w // 2, y + 8), 'wait 100',
                           'click %d %d' % (bx + size // 2, by + size // 2), 'wait 100', 'print-console'], line=9)
        self.assertFalse([l for l in out if 'total=' in l], out)

    def test_context_keys(self):
        out = self.paused(['print-context', 'echo --', 'debug-stop', 'wait-debug ended', 'wait 50', 'print-context'])
        first = out[:out.index('--')]
        self.assertIn('debugState=stopped', first)
        self.assertIn('inDebugMode=true', first)
        self.assertIn('debugType=fake', first)
        second = out[out.index('--'):]
        self.assertIn('debugState=inactive', second)
        self.assertIn('inDebugMode=false', second)

    def test_keys_reach_the_debugger_from_the_terminal(self):
        self.scenario()
        self.launch_ini('[Run]\ntype = fake\nprogram = scenario.json\nstopOnEntry = yes\n')
        out = self.run_editor([*self.start(), 'wait-debug paused', 'cmd toggle_terminal', 'wait 300', 'print-state',
                               'key F10', 'wait-debug paused', 'print-debug'])
        state = [l for l in out if l.startswith('tabs=')][0]
        self.assertIn(' focus=8 ', state)            # the terminal has the keyboard
        self.assertEqual(self.field(self.debug_lines(out)[0], 'reason'), 'step', out)


if __name__ == '__main__':
    unittest.main()
