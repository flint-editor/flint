#!/usr/bin/env python3
"""The commit-message helper on Windows (runtime/ai/commit.ps1): only the bounded diff a message is
written from. The agent that writes it is not this script's (tests/commit-ai.py on other systems)."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SHELL = shutil.which('powershell.exe') or shutil.which('pwsh')


@unittest.skipUnless(os.name == 'nt' and SHELL, 'Windows PowerShell only')
class Helper(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-ai-')
        self.root = Path(self.tmp.name)
        self.repo = self.root / "repo 'quoted $; café"
        self.repo.mkdir()
        self.env = dict(os.environ, FLINT_AI_PROVIDER='ext', FLINT_AI_ACTION='diff', FLINT_AI_REPO=str(self.repo))
        for arguments in [('init', '-b', 'main'), ('config', 'user.name', 'Test'),
                          ('config', 'user.email', 'test@example.invalid')]:
            self.git(*arguments)
        (self.repo / 'a.txt').write_text('original\n', encoding='utf-8')
        self.git('add', '.')
        self.git('commit', '-qm', 'Initial')
        (self.repo / 'a.txt').write_text('new content\n', encoding='utf-8')

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, *arguments):
        subprocess.run(['git', '-C', str(self.repo), *arguments], check=True, capture_output=True)

    def helper(self, **env):
        return subprocess.run([SHELL, '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File',
                               str(ROOT / 'runtime/ai/commit.ps1')], env=dict(self.env, **env),
                              capture_output=True, text=True, encoding='utf-8', timeout=30)

    def test_off(self):
        r = self.helper(FLINT_AI_PROVIDER='off')
        self.assertEqual((r.returncode, r.stdout.strip()), (0, 'AI commit messages are off.'))

    def test_only_the_diff_action(self):
        r = self.helper(FLINT_AI_ACTION='generate')
        self.assertEqual((r.returncode, r.stdout.strip()), (1, 'Unknown action.'))

    def test_staged_only(self):
        self.git('add', 'a.txt')
        (self.repo / 'a.txt').write_text('unstaged private\n', encoding='utf-8')
        r = self.helper()
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('new content', r.stdout)
        self.assertNotIn('unstaged private', r.stdout)

    def test_commit_all_takes_new_files_and_keeps_the_index(self):
        (self.repo / 'untracked').write_text('include new file\n', encoding='utf-8')
        before = (self.repo / '.git/index').read_bytes()
        r = self.helper()
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('include new file', r.stdout)
        self.assertEqual((self.repo / '.git/index').read_bytes(), before)

    def test_a_long_diff_is_cut(self):
        (self.repo / 'a.txt').write_text('line of text\n' * 4000, encoding='utf-8')
        r = self.helper()
        self.assertEqual(r.returncode, 0)
        self.assertIn('[Diff truncated to 16000 bytes.]', r.stdout)


if __name__ == '__main__':
    unittest.main()
