#!/usr/bin/env python3
"""tests/run.sh's tests, several at a time: the list is read from run.sh itself (its python3, sh
and check lines), so a test added there runs here too. A test that fails beside the others is run
again alone before it counts as failed: tests that count frames or time need a quiet machine.
usage: tests/run-parallel.py [JOBS]   (default: half the cores; logs in build/test-logs)"""
import concurrent.futures
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOGS = ROOT / 'build/test-logs'
STUBS = r'''
fail=0
job() { printf 'JOB'; for a; do printf ' %s' "$a"; done; echo; }
python3() { job python3 "$@"; }
sh() { job sh "$@"; }
check() { job check "$@"; }
'''


def jobs():
    """run.sh with its commands replaced by ones that print themselves: the tests in its order,
    and the lines it prints itself (ok version, skip ...)"""
    text = (ROOT / 'tests/run.sh').read_text()
    body = text.split('\n}\n', 1)[1]                         # after check()'s definition
    body = re.sub(r'(?m)^\[ -x tests/ui\.sh \].*$', 'job tests/ui.sh', body)
    body = re.sub(r'(?m)^exit \$fail$', '', body)
    out = subprocess.run(['/bin/sh', '-c', STUBS + body], cwd=ROOT, capture_output=True, text=True).stdout
    found, said = [], []
    for line in out.splitlines():
        (found if line.startswith('JOB ') else said).append(line[4:] if line.startswith('JOB ') else line)
    return found, said


def name_of(job):
    words = job.split()
    if words[0] == 'check':
        return words[1]
    return ' '.join(Path(w).stem if w.startswith('tests/') else w for w in words[1:] or words)


def run(index, job):
    words = job.split()
    log = LOGS / ('%03d-%s.log' % (index, re.sub(r'[^A-Za-z0-9_.-]+', '_', name_of(job))))
    start = time.time()
    if words[0] == 'check':
        r = subprocess.run(' '.join(words[2:]), shell=True, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        ok = r.returncode == 0 and r.stdout == (ROOT / 'tests/data' / (words[1] + '.expected')).read_bytes()
        log.write_bytes(r.stdout)
    else:
        with open(log, 'wb') as f:
            r = subprocess.run(job, shell=True, cwd=ROOT, stdout=f, stderr=subprocess.STDOUT)
        ok = r.returncode in (0, 77)                         # 77: the test says it cannot run here
    return ok, time.time() - start, log


def main():
    workers = int(sys.argv[1]) if len(sys.argv) > 1 else max(2, (os.cpu_count() or 4) // 2)
    if subprocess.run(['./build.sh', 'test'], cwd=ROOT).returncode:
        return 1
    shutil.rmtree(LOGS, ignore_errors=True)
    LOGS.mkdir(parents=True)
    found, said = jobs()
    for line in said:
        print(line)
    failed = any(line.startswith('FAIL') for line in said)
    print('%d tests, %d at a time' % (len(found), workers), flush=True)
    start = time.time()
    again = []
    with concurrent.futures.ThreadPoolExecutor(workers) as pool:
        futures = {pool.submit(run, i, job): (i, job) for i, job in enumerate(found)}
        for f in concurrent.futures.as_completed(futures):
            i, job = futures[f]
            ok, took, log = f.result()
            if ok:
                print('ok   %-40s %5.1f s' % (name_of(job), took), flush=True)
            else:
                again.append((i, job))
    for i, job in sorted(again):
        ok, took, log = run(i, job)
        print('%s %-40s %5.1f s  (alone)%s' % ('ok  ' if ok else 'FAIL', name_of(job), took,
                                              '' if ok else '  ' + str(log.relative_to(ROOT))), flush=True)
        failed = failed or not ok
    print('%s in %.0f s' % ('FAILED' if failed else 'all passed', time.time() - start))
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
