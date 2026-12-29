#!/usr/bin/env python3
"""Commit message drafts ([git] commit_ai): the bundled helper writes the bounded diff, the default
agent the message from it (acp_once.s). Hermetic: the agent is tests/scripts/fake-acp.py."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()
FAKE = ROOT / 'tests/scripts/fake-acp.py'
REPLY = 'Describe the selected changes\n\nThe file says something new.'


@unittest.skipIf(os.name == 'nt', 'the helper is commit.ps1 there (commit-ai-windows.py)')
class CommitAi(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-ai-test-')
        self.w = Path(self.tmp.name).resolve()
        self.repo = self.w / "repo 'quoted $; name"
        self.repo.mkdir()
        self.log = self.w / 'fake-acp.log'
        registry = self.w / 'acp-registry.json'
        registry.write_text('{"version": "1.0.0", "agents": []}')
        base = {k: v for k, v in os.environ.items() if not k.startswith(('CLAUDE', 'ANTHROPIC'))}
        self.env = dict(base, HOME=str(self.w), XDG_CONFIG_HOME=str(self.w / 'config'),
                        XDG_STATE_HOME=str(self.w / 'state'), XDG_DATA_HOME=str(self.w / 'data'),
                        FLINT_AI_ACTION='diff', FLINT_AI_PROVIDER='ext', FLINT_AI_REPO=str(self.repo),
                        FAKE_ACP_LOG=str(self.log), FAKE_ACP_REPLY=REPLY,
                        FLINT_ACP_REGISTRY=registry.as_uri(),
                        FLINT_ACP_MATRIX=(self.w / 'acp-matrix.json').as_uri())
        self.git('init', '-q')
        self.git('config', 'user.email', 'test@example.invalid')
        self.git('config', 'user.name', 'Test')
        (self.repo / 'a.txt').write_text('original\n')
        self.git('add', '.')
        self.git('commit', '-qm', 'Initial')
        (self.repo / 'a.txt').write_text('new content\n')

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, *args):
        return subprocess.check_output(['git', '-C', str(self.repo), *args], env=self.env, stderr=subprocess.DEVNULL)

    def helper(self, **env):
        return subprocess.run(['/bin/sh', str(ROOT / 'runtime/ai/commit.sh')], env=dict(self.env, **env),
                              capture_output=True, text=True, timeout=15)

    def native(self, lines, provider='agent', agents=None, **env):
        config = self.w / 'config/flint'
        config.mkdir(parents=True, exist_ok=True)
        if agents is None:
            agents = f'acp.fake = {sys.executable} {FAKE}\n[ai]\ndefault_agent = fake\n'
        (config / 'config').write_text(('[git]\ncommit_ai = ' + provider + '\n' if provider else '') +
                                       '[ui]\nagents_panel = false\n[agents]\n' + agents)
        script = self.w / 'test.rsc'
        script.write_text('\n'.join(lines) + '\n')
        return subprocess.run([str(EXE), str(self.repo), '--headless', '1400x860', '--script', str(script)],
                              env=dict(self.env, **env), capture_output=True, text=True, timeout=60)

    def prompts(self):
        sent = [json.loads(l) for l in self.log.read_text().splitlines()] if self.log.exists() else []
        return [m['params']['prompt'][0]['text'] for m in sent if m.get('method') == 'session/prompt']

    # ---- the helper: only the diff ----

    def test_off(self):
        r = self.helper(FLINT_AI_PROVIDER='off')
        self.assertEqual((r.returncode, r.stdout), (0, 'AI commit messages are off.\n'))

    def test_only_the_diff_action(self):
        r = self.helper(FLINT_AI_ACTION='generate')
        self.assertEqual((r.returncode, r.stdout), (1, 'Unknown action.\n'))

    def test_staged_only(self):
        self.git('add', 'a.txt')
        (self.repo / 'a.txt').write_text('unstaged private\n')
        (self.repo / 'untracked').write_text('untracked private\n')
        r = self.helper()
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('new content', r.stdout)
        self.assertNotIn('unstaged private', r.stdout)
        self.assertNotIn('untracked private', r.stdout)

    def test_commit_all_preserves_index(self):
        (self.repo / 'untracked').write_text('include new file\n')
        before = (self.repo / '.git/index').read_bytes()
        r = self.helper()
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('include new file', r.stdout)
        self.assertEqual((self.repo / '.git/index').read_bytes(), before)

    def test_unborn(self):
        subprocess.check_call(['rm', '-rf', str(self.repo / '.git')])
        self.git('init', '-q')
        r = self.helper()
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('new content', r.stdout)

    def test_no_changes_and_a_long_diff(self):
        self.git('checkout', '-q', '--', 'a.txt')
        r = self.helper()
        self.assertEqual((r.returncode, r.stdout), (1, 'No changes to summarize.\n'))
        (self.repo / 'a.txt').write_text('line of text\n' * 4000)
        r = self.helper()
        self.assertEqual(r.returncode, 0)
        self.assertTrue(r.stdout.endswith('[Diff truncated to 16000 bytes.]\n'))
        self.assertLess(len(r.stdout.encode()), 16384)

    def test_the_helper_names_no_provider(self):
        for name in ('commit.sh', 'commit.ps1'):
            text = (ROOT / 'runtime/ai' / name).read_text().lower()
            for word in ('claude', 'codex', 'ollama', 'openai', 'anthropic'):
                self.assertNotIn(word, text, name)

    # ---- the Git panel ----

    GENERATE = ['wait-git', 'cmd git_history', 'wait-git', 'cmd git_generate_message', 'wait-ai', 'print-scm', 'print-ai']

    def test_the_default_agent_writes_the_message_from_the_diff(self):
        r = self.native(self.GENERATE)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn('Describe the selected changes', r.stdout, r.stdout)
        self.assertIn('Ready. Review the message before committing.', r.stdout)
        prompt, = self.prompts()
        self.assertTrue(prompt.startswith('Write only a concise Git commit message'), prompt)
        self.assertIn('+new content', prompt)

    def test_the_line_under_the_message_says_who_drafted_it_and_undoes_it(self):
        r = self.native(['wait-git', 'cmd git_history', 'wait-git', 'key Return', 'type Mine', 'cmd git_generate_message',
                         'wait-ai', 'print-scm', 'cmd git_undo_draft', 'print-scm'])
        self.assertEqual(r.returncode, 0, r.stderr)
        first, second = r.stdout.split('action=')[1:]
        self.assertIn('message=Describe the selected changes', first)
        self.assertIn('draft-note=Drafted by fake [Undo]', first)
        self.assertIn('message=Mine', second)
        self.assertNotIn('draft-note', second)

    def test_the_line_goes_once_the_message_is_edited(self):
        r = self.native(self.GENERATE[:-2] + ['key Return', 'type !', 'print-scm'])
        self.assertIn('message=', r.stdout)
        self.assertNotIn('draft-note', r.stdout)

    def test_a_failure_stays_under_the_message_with_the_way_to_the_agents(self):
        r = self.native(self.GENERATE, FAKE_ACP_AUTH='1')
        self.assertRegex(r.stdout, r'draft-note=.* is not signed in\. \[Open Agents\]')
        self.git('checkout', '-q', '--', 'a.txt')
        r = self.native(self.GENERATE)
        self.assertIn('draft-note=No changes to summarize.\n', r.stdout)

    def test_agent_is_the_default_and_an_old_provider_name_means_it(self):
        for provider in ('', 'claude', 'ollama'):
            r = self.native(self.GENERATE, provider=provider)
            self.assertIn('Describe the selected changes', r.stdout, provider)

    def test_a_fenced_answer_loses_its_fence(self):
        r = self.native(self.GENERATE, FAKE_ACP_REPLY='```text\nFix the thing\n```\n')
        self.assertIn('Fix the thing', r.stdout)
        self.assertNotIn('```', r.stdout)

    def test_off_asks_nobody(self):
        r = self.native(['wait-git', 'cmd git_generate_message', 'wait-ai', 'print-scm'], provider='off')
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertNotIn('Describe the selected changes', r.stdout)
        self.assertEqual(self.prompts(), [])

    def test_cancel_keeps_the_draft(self):
        r = self.native(['wait-git', 'cmd git_generate_message', 'wait 1500', 'cmd ai_cancel', 'wait-ai',
                         'print-scm', 'print-ai'], FAKE_ACP_REPLY='', FAKE_ACP_WORD='slow')
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn('Cancelled', r.stdout)
        self.assertNotIn('Describe the selected changes', r.stdout)

    def test_an_edit_while_it_drafts_is_kept(self):
        r = self.native(['wait-git', 'cmd git_history', 'wait-git', 'cmd git_generate_message', 'wait 100',
                         'key Return', 'type My draft', 'wait-ai', 'print-scm'], FAKE_ACP_DELAY='1.5')
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn('My draft', r.stdout)
        self.assertNotIn('Describe the selected changes', r.stdout)

    def test_an_agent_that_is_not_signed_in_says_so(self):
        r = self.native(self.GENERATE + ['print-toast'], FAKE_ACP_AUTH='1')
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn(' is not signed in.', r.stdout)
        self.assertNotIn('Describe the selected changes', r.stdout)

    def test_no_agent_says_so(self):
        r = self.native(self.GENERATE, agents='')
        self.assertIn('No agent is set up. Add one in the agents panel.', r.stdout)

    def test_a_config_that_turns_it_off_cancels_the_draft(self):
        config = self.w / 'config/flint/config'
        r = self.native(['wait-git', 'cmd git_generate_message', 'wait 1000', 'open ' + str(config), 'key ctrl+a',
                         'type [git]', 'key Return', 'type commit_ai = off', 'key Return', 'cmd save', 'wait 300',
                         'wait-ai', 'print-scm', 'print-ai'], FAKE_ACP_REPLY='', FAKE_ACP_WORD='slow')
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertNotIn('Describe the selected changes', r.stdout)
        self.assertIn('AI commit messages are off.', r.stdout)


if __name__ == '__main__':
    unittest.main(verbosity=2)
