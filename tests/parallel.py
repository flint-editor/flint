#!/usr/bin/env python3
"""Runs the test suites tests/run.sh queued (one shell command a line) with N workers.

Each suite runs in its own process with its own temporary HOME and folders, as it does when run.sh
runs it inline; its output is kept and printed whole when it ends, so suites never interleave. A
suite that fails under load is run once more, alone, after the others: timing-sensitive suites can
miss a deadline with every core busy. Only a suite that fails alone too fails the run; each retry is
named in the log. Exit status: 0 when every suite passed, else 1.

usage: tests/parallel.py -j N QUEUE_FILE
"""
import argparse
import concurrent.futures
import os
import subprocess
import sys
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('-j', '--jobs', type=int, default=os.cpu_count() or 2)
    parser.add_argument('queue')
    args = parser.parse_args()
    with open(args.queue, encoding='utf-8') as f:
        commands = [line.strip() for line in f if line.strip()]
    if not commands:
        return 0
    jobs = max(1, min(args.jobs, len(commands)))
    print(f'parallel: {len(commands)} suites, {jobs} workers', flush=True)
    lock = threading.Lock()
    failed = []
    started = time.monotonic()

    def run(command):
        t0 = time.monotonic()
        proc = subprocess.run(['sh', '-c', command], cwd=ROOT, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
        took = time.monotonic() - t0
        out = proc.stdout.decode('utf-8', 'replace')
        with lock:
            mark = 'ok  ' if proc.returncode == 0 else 'FAIL'
            print(f'---- {mark} {command}  ({took:.1f}s)', flush=True)
            sys.stdout.write(out if out.endswith('\n') or not out else out + '\n')
            sys.stdout.flush()
            if proc.returncode != 0:
                failed.append(command)

    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as pool:
        list(pool.map(run, commands))
    print(f'parallel: {len(commands) - len(failed)}/{len(commands)} suites passed in '
          f'{time.monotonic() - started:.0f}s', flush=True)
    retry = list(failed)
    failed.clear()
    for command in retry:
        print(f'parallel: retrying alone: {command}', flush=True)
        run(command)
    flaky = [c for c in retry if c not in failed]
    for command in flaky:
        print(f'FLAKY suite (failed under load, passed alone): {command}', flush=True)
    for command in failed:
        print(f'FAIL suite: {command}', flush=True)
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
