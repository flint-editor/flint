#!/usr/bin/env python3
"""Headless performance baseline: times flint on fixed workloads, so a version can be compared with
the last. Standard library only. Every run has its own HOME and XDG folders; fixtures are made in a
temporary folder from fixed seeds.

    python3 tools/perf-baseline.py                       # build/flint
    python3 tools/perf-baseline.py --binary OLD --binary NEW
    python3 tools/perf-baseline.py --json results.json   # medians, for a later comparison
    python3 tools/perf-baseline.py --samples all.json    # every round's value

Times are medians of --runs rounds (default 5); each round times every build once, in turns, so
caches and the machine's load treat them alike. A time is a whole headless process, less a run of
the same setup without the measured steps where that makes sense; it includes the scripted
commands' own frames, not putting frames on a screen. The idle counts (frames, main loop passes)
are counts, not times.
"""
import argparse
import json
import os
from pathlib import Path
import random
import shutil
import socket
import statistics
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ('[ui]\nagents_panel = {agents}\nsidebar = {sidebar}\n[editor]\ncursor_blink = false\n'
          '[terminal]\nshell = /bin/sh\n[files]\nrestore_session = false\nrestore_project = false\n'
          '[updates]\ncheck = false\n[git]\nenabled = false\n')


class Bench:
    def __init__(self, exe, work, runs):
        self.exe, self.work, self.runs = exe, work, runs

    def environment(self, home, agents, sidebar):
        """the environment of a run with its own HOME and XDG folders, the config written afresh"""
        (home / 'config/flint').mkdir(parents=True, exist_ok=True)
        (home / 'config/flint/config').write_text(
            CONFIG.format(agents=str(agents).lower(), sidebar=str(sidebar).lower()),
            encoding='utf-8')
        shutil.rmtree(home / 'state', ignore_errors=True)
        env = dict(os.environ, HOME=home.as_posix(), XDG_CONFIG_HOME=(home / 'config').as_posix(),
                   XDG_STATE_HOME=(home / 'state').as_posix())
        return env

    def run(self, target, actions=(), size='1280x800', scale='1', agents=False, sidebar=True, home=None):
        """seconds for one run of flint TARGET with the script's actions, then quit"""
        env = self.environment(home or self.work / 'home', agents, sidebar)
        script = self.work / 'actions.rsc'
        script.write_text('\n'.join([*actions, 'quit']) + '\n', encoding='utf-8')
        start = time.perf_counter()
        result = subprocess.run([self.exe, *[t.as_posix() for t in target], '--headless', size, '--scale', scale,
                                 '--script', script.as_posix()], env=env, capture_output=True, timeout=300)
        elapsed = time.perf_counter() - start
        if result.returncode:
            raise RuntimeError(result.stderr.decode(errors='replace'))
        self.out = result.stdout.decode('utf-8', errors='replace')
        return elapsed

    def median(self, *args, **kwargs):
        return statistics.median(self.run(*args, **kwargs) for _ in range(self.runs))

    def per_step(self, target, setup, step, n, **kwargs):
        """ms per step: (setup + n steps) less setup alone"""
        return (self.median(target, setup + step * n, **kwargs) - self.median(target, setup, **kwargs)) / n * 1000

    def controlled(self, target, home, agents, body, env=None):
        """body(command) on a window on TARGET driven through the control socket; command(line) sends one
        command and returns its output (an error answer raises). The window is quit at the end. env: more
        variables (the fake's knobs)."""
        env = dict(self.environment(home, agents, True), **(env or {}))
        # a socket's path is short (104 bytes on macOS): its own folder under /tmp
        with tempfile.TemporaryDirectory(prefix='flint-perf-', dir='/tmp') as sockets:
            control = Path(sockets) / 'control'
            process = subprocess.Popen([self.exe, *[t.as_posix() for t in target], '--headless', '1280x800',
                                        '--scale', '1', '--control', control.as_posix()], env=env,
                                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            try:
                client.settimeout(60)
                deadline = time.monotonic() + 30
                while True:
                    try:
                        client.connect(control.as_posix())
                        break
                    except (FileNotFoundError, ConnectionRefusedError):
                        if process.poll() is not None or time.monotonic() > deadline:
                            raise RuntimeError('flint did not start')
                        time.sleep(0.01)
                reader = client.makefile('r', encoding='utf-8')

                def command(line):
                    client.sendall((line + '\n').encode('utf-8'))
                    output = []
                    while True:
                        reply = reader.readline()
                        if reply == 'ok\n':
                            return ''.join(output)
                        if reply in ('', 'error\n'):
                            raise RuntimeError('%s: %r' % (line, ''.join(output) + reply))
                        output.append(reply)

                value = body(command)
                client.sendall(b'quit\n')
                process.wait(timeout=30)
                reader.close()
            finally:
                client.close()
                if process.poll() is None:
                    process.kill()
                    process.wait()
        return value

    def idle_passes(self, target, home, agents, settle=3, seconds=10, setup=()):
        """main loop passes in SECONDS of an idle window on TARGET, SETTLE seconds after it started (and
        after the SETUP commands), run through the control socket (a script's waits poll on their own,
        not in the main loop). The pass the second print-loop-stats wakes is not counted: a window that
        never woke shows 0. setup may be a function of command."""
        def body(command):
            def passes():
                reply = command('print-loop-stats')
                if not reply.startswith('passes='):
                    raise RuntimeError('print-loop-stats: %r' % reply)
                return int(reply.split()[0].split('=')[1])
            if callable(setup):
                setup(command)
            else:
                for line in setup:
                    command(line)
            time.sleep(settle)
            before = passes()
            time.sleep(seconds)
            return passes() - before - 1
        return self.controlled(target, home, agents, body)



def fixtures(work):
    rng = random.Random(7)
    empty = work / 'empty'
    empty.mkdir()
    folder = work / 'folder'
    folder.mkdir()
    for i in range(20000):
        (folder / ('f%.12f' % rng.random())).write_bytes(b'')
    big = work / 'big.txt'
    big.write_text(''.join('x' * rng.randint(0, 80) + '\n' for _ in range(250000)), encoding='utf-8')
    code = work / 'code.c'
    code.write_text(''.join('static int value_%d(int a) { return a * %d + 1; } // %s\n' % (i, i, 'x' * (i % 40))
                            for i in range(50000)), encoding='utf-8')
    line = work / 'line.json'
    line.write_text('{' + ','.join('"k%d":[%d,"v%d",true]' % (i, i, i) for i in range(90000)) + '}\n',
                    encoding='utf-8')
    lines = work / 'lines.txt'
    lines.write_text(''.join('line %d needle text\n' % i for i in range(1000000)), encoding='utf-8')
    matches = work / 'matches.txt'
    matches.write_text('needle xyz\n' * 80000, encoding='utf-8')
    nested = work / 'nested.rs'           # editor presentation: 20,000 foldable blocks
    nested.write_text(''.join('fn f%d() {\n    let a = %d;\n    if a > 1 {\n        a + 1;\n    }\n}\n' % (i, i)
                              for i in range(20000)), encoding='utf-8')
    output = work / 'output.txt'
    output.write_text(''.join('line %d of the output, some text to fill it\n' % i for i in range(400000)),
                      encoding='utf-8')
    return locals()


def measure(exe, work):
    """one sample of every workload"""
    f = FIXTURES
    b = Bench(exe, work, 1)
    moves = lambda n: ['move %d 600' % (500 + i % 2) for i in range(n)]
    results = {}
    # startups after one not timed, so the file cache holds what they read
    for name, target in (('startup, empty folder (ms)', f['empty']), ('startup, folder of 20,000 files (ms)',
                         f['folder']), ('open a 20 MB file (ms)', f['big'])):
        b.run([target])
        results[name] = b.median([target]) * 1000
    # each step is two moves, a frame each
    results['editor frame, 2560x1600 @2x (ms)'] = b.per_step(
        [f['code']], [], ['move 500 600', 'move 501 600'], 50, size='2560x1600', scale='2') / 2
    results['palette frame, 2560x1600 @2x (ms)'] = b.per_step(
        [f['code']], ['cmd command_palette'], ['move 500 900', 'move 501 900'], 50, size='2560x1600',
        scale='2') / 2
    results['frame, caret at the end of a 2.7 MB line (ms)'] = b.per_step(
        [f['line']], ['key End'], ['move 500 600', 'move 501 600'], 20) / 2
    results['find field keystroke, 1M lines (ms)'] = b.per_step(
        [f['lines']], ['cmd find'], ['type e', 'key BackSpace'], 5) / 2
    results['replace all, 80,000 matches (ms)'] = (
        b.median([f['matches']], ['key ctrl+h', 'key ctrl+a', 'type needle', 'key Tab', 'key ctrl+a',
                                  'type replacement', 'key ctrl+Return'])
        - b.median([f['matches']], ['key ctrl+h', 'key ctrl+a', 'type needle', 'key Tab', 'key ctrl+a',
                                    'type replacement'])) * 1000
    # editor presentation: Fold All over 120,000 lines, then frames that scroll by rows over the folds
    results['fold all, 20,000 blocks (ms)'] = (b.median([f['nested']], ['cmd fold_all'])
                                               - b.median([f['nested']], [])) * 1000
    results['frame scrolled by rows over 40,000 folds (ms)'] = b.per_step(
        [f['nested']], ['cmd fold_all', 'move 500 400'], ['scroll 3', 'scroll -3'], 30) / 2
    if os.name != 'nt':
        results['terminal: cat 18 MB (ms)'] = (
            b.median([f['empty']], ['cmd toggle_terminal', 'wait-term $', 'type cat %s; echo DO""NE'
                                    % f['output'].as_posix(), 'key Return', 'wait-term DONE'])
            - b.median([f['empty']], ['cmd toggle_terminal', 'wait-term $', 'type true; echo DO""NE',
                                      'key Return', 'wait-term DONE'])) * 1000
    # idle: frames in 3 s and main loop passes in 10 s on a project, the agents panel shown and hidden
    home = work / 'agents-home'
    project = work / 'agents-project'
    project.mkdir(exist_ok=True)
    b.run([project], ['wait 300', 'print-frames', 'wait 3000', 'print-frames'], agents=True, home=home)
    results['idle frames in 3 s, agents panel shown'] = int(b.out.strip().splitlines()[-1].split('=')[1])
    if os.name != 'nt':
        results['idle loop passes in 10 s, agents panel shown'] = b.idle_passes([project], home, True)
        results['idle loop passes in 10 s, agents panel hidden'] = b.idle_passes([project], home, False)
    return results


def main():
    global FIXTURES
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('--binary', action='append', help='flint to time (repeat to compare)')
    parser.add_argument('--runs', type=int, default=5)
    parser.add_argument('--json', help='write the results here')
    parser.add_argument('--samples', help="write every round's value here")
    args = parser.parse_args()
    binaries = args.binary or [str(ROOT / 'build/flint')]
    with tempfile.TemporaryDirectory(prefix='flint-perf-') as temporary:
        work = Path(temporary).resolve()
        print('making fixtures...', file=sys.stderr)
        FIXTURES = fixtures(work)
        names = {exe: '%s (%s)' % (subprocess.run([exe, '--version'], capture_output=True,
                                                   text=True).stdout.strip(), exe) for exe in binaries}
        samples = {exe: {} for exe in binaries}
        for round in range(args.runs):
            print('round %d of %d...' % (round + 1, args.runs), file=sys.stderr)
            order = binaries[round % len(binaries):] + binaries[:round % len(binaries)]
            for exe in order:
                for name, value in measure(exe, work).items():
                    samples[exe].setdefault(name, []).append(value)
        table = {names[exe]: {name: statistics.median(values) for name, values in samples[exe].items()}
                 for exe in binaries}
        if args.samples:
            Path(args.samples).write_text(json.dumps(
                {names[exe]: {'rounds': samples[exe]} for exe in binaries},
                indent=1) + '\n', encoding='utf-8')
    names = list(dict.fromkeys(name for column in table.values() for name in column))
    width = max(map(len, names))
    print(' ' * width + ''.join('  %18s' % k.split(' (')[0] for k in table))
    for name in names:
        print(name.ljust(width) + ''.join('  %18.2f' % column[name] if name in column else '  %18s' % '-'
                                          for column in table.values()))
    if args.json:
        Path(args.json).write_text(json.dumps(table, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    main()
