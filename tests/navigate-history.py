#!/usr/bin/env python3
"""Go Back and Go Forward (navhist.s): back to the file and line left, forward again, the place Back
reached kept where the cursor moved; and New File in Folder / New Folder from the explorer's keys, in
the folder of its cursor's row."""
import os
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()

with tempfile.TemporaryDirectory(prefix='flint-nav-') as temporary:
    work = Path(temporary).resolve()
    project = work / 'project'
    (project / 'docs').mkdir(parents=True)
    (project / 'src').mkdir()
    (project / 'docs' / 'readme.md').write_text('# hi\n')
    a = project / 'src' / 'a.txt'
    b = project / 'src' / 'b.txt'
    a.write_text(''.join(f'a{i}\n' for i in range(1, 21)))
    b.write_text(''.join(f'b{i}\n' for i in range(1, 21)))
    config = work / 'config/flint/config'
    config.parent.mkdir(parents=True)
    config.write_text('[files]\nrestore_session = false\nrestore_project = false\n'
                      '[updates]\ncheck = false\n[git]\nenabled = false\n[ui]\nagents_panel = false\n'
                      'tooltips = false\n[editor]\ncursor_blink = false\n')
    env = dict(os.environ, HOME=str(work), XDG_CONFIG_HOME=str(work / 'config'),
               XDG_STATE_HOME=str(work / 'state'))

    def run(lines):
        script = work / 'commands.rsc'
        script.write_text('\n'.join([*lines, 'quit']) + '\n', encoding='utf-8')
        result = subprocess.run([str(EXE), str(project), '--headless', '1000x700', '--scale', '1',
                                 '--script', str(script)], env=env, capture_output=True, timeout=20, check=True)
        return result.stdout.decode('utf-8')

    def places(output):
        return re.findall(r'active=(\S+) line=(\d+) col=(\d+)', output)

    down = lambda n: ['key Down'] * n
    output = run([f'open {a}', *down(3), 'key End', f'open {b}', *down(6),
                  'cmd navigate_back', 'print-state',
                  'cmd navigate_forward', 'print-state',
                  'cmd navigate_back', *down(2), 'cmd navigate_forward', 'cmd navigate_back', 'print-state',
                  'cmd navigate_back', 'print-state',          # nothing older: it stays
                  'cmd navigate_forward', 'cmd navigate_forward', 'print-state',
                  'cmd navigate_forward', 'print-state'])       # nothing newer: it stays
    got = places(output)
    assert got == [('a.txt', '4', '3'), ('b.txt', '7', '1'), ('a.txt', '6', '3'), ('a.txt', '6', '3'),
                   ('b.txt', '7', '1'), ('b.txt', '7', '1')], output
    print('ok   navigate/back-forward-across-files')

    # a jump inside one file (Go to Line) is a place too; a new jump drops the places Back passed
    output = run([f'open {a}', 'cmd goto_line', 'type 15', 'key Return', 'print-state',
                  'cmd navigate_back', 'print-state',
                  f'open {b}', 'cmd navigate_forward', 'print-state', 'cmd navigate_back', 'print-state'])
    got = places(output)
    assert got[0][:2] == ('a.txt', '15') and got[1][:2] == ('a.txt', '1'), output
    assert got[2][0] == 'b.txt' and got[3][:2] == ('a.txt', '1'), output
    print('ok   navigate/go-to-line-and-truncate')

    # the explorer's keys: rows are docs/, src/; the cursor on src/ makes it the folder
    output = run(['cmd focus_explorer', 'key Down', 'cmd new_file_in_folder', 'print-palette',
                  'type c.txt', 'key Return', 'print-state'])
    assert 'prompt=New file\n' in output, output
    field = [line[6:] for line in output.splitlines() if line.startswith('field=')][0]
    assert field.replace('\\', '/').endswith('/project/src/'), output
    assert (project / 'src' / 'c.txt').is_file()
    print('ok   navigate/explorer-new-file-in-row-folder')

    output = run(['cmd focus_explorer', 'cmd new_folder', 'print-palette', 'key Escape'])
    field = [line[6:] for line in output.splitlines() if line.startswith('field=')][0]
    assert field.replace('\\', '/').endswith('/project/docs/'), output
    print('ok   navigate/explorer-new-folder-in-row-folder')
