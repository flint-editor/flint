#!/usr/bin/env python3
"""The ACP registry's Add an agent page (acpreg.s): the registry and the nightly matrix read from file://
URLs (FLINT_ACP_REGISTRY, FLINT_ACP_MATRIX), their rows, the filters and the search, Add for an npx, a
uvx and a download agent (the sha256 checked, unpacked into ~/.flint/agents), a download that does not
match, an update when the registry moves on, and the cached copy serving when the registry cannot be had.
A thread whose agent's program is missing downloads it from the registry by itself, and says so when that
fails. No network: the archives are made here (the agent in them is tests/scripts/fake-acp.py)."""
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()
PLATFORMS = ('darwin-aarch64', 'darwin-x86_64', 'linux-x86_64', 'linux-aarch64', 'windows-x86_64')
FAKE = ROOT / 'tests/scripts/fake-acp.py'


def archive(path, name='fake-agent'):
    data = ('#!/bin/sh\nexec "%s" "%s"\n' % (sys.executable, FAKE)).encode()
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w:gz') as tar:
        info = tarfile.TarInfo(name)
        info.size = len(data)
        info.mode = 0o755
        tar.addfile(info, io.BytesIO(data))
    path.write_bytes(buf.getvalue())
    return hashlib.sha256(buf.getvalue()).hexdigest()


class Registry(unittest.TestCase):
    def setUp(self):
        self.work = Path(tempfile.mkdtemp(prefix='flint-acpreg-'))
        self.srv = self.work / 'srv'
        self.srv.mkdir()
        self.home = self.work / 'home'
        (self.home / 'config/flint').mkdir(parents=True)
        (self.home / 'config/flint/config').write_text(
            '[updates]\ncheck = false\n[agents]\nacp.claude = npx -y @agentclientprotocol/claude-agent-acp\n')
        self.proj = self.work / 'proj'
        self.proj.mkdir()
        self.sha = archive(self.srv / 'fake-agent.tar.gz')
        self.write_registry('0.13.0')
        (self.srv / 'matrix.json').write_text(json.dumps({'date': '2026-12-21', 'agents': [
            {'id': 'amp-acp', 'authMethods': ['terminal'], 'initialize': {'status': 'success'},
             'capabilities': {'loadSession': True, 'sessionList': True, 'sessionFork': False,
                              'sessionResume': True, 'setModel': False}},
            {'id': 'auggie', 'authMethods': ['agent'], 'initialize': {'status': 'success'},
             'capabilities': {'loadSession': True}},
        ]}))
        self.env = dict(os.environ, HOME=str(self.home), XDG_CONFIG_HOME=str(self.home / 'config'),
                        XDG_STATE_HOME=str(self.home / 'state'),
                        FLINT_ACP_REGISTRY=(self.srv / 'registry.json').as_uri(),
                        FLINT_ACP_MATRIX=(self.srv / 'matrix.json').as_uri())

    def tearDown(self):
        shutil.rmtree(self.work, ignore_errors=True)

    def write_registry(self, amp_version):
        url = (self.srv / 'fake-agent.tar.gz').as_uri()
        binary = {p: {'archive': url, 'sha256': self.sha, 'cmd': './fake-agent', 'args': ['serve']}
                  for p in PLATFORMS}
        bad = {p: {'archive': url, 'sha256': '00' * 32, 'cmd': './fake-agent'} for p in PLATFORMS}
        (self.srv / 'registry.json').write_text(json.dumps({'version': '1.0.0', 'agents': [
            {'id': 'claude-acp', 'name': 'Claude Agent', 'version': '0.119.0', 'description': 'Claude',
             'authors': ['Anthropic'], 'license': 'Apache-2.0',
             'distribution': {'npx': {'package': '@agentclientprotocol/claude-agent-acp@0.119.0'}}},
            {'id': 'auggie', 'name': 'Auggie CLI', 'version': '1.3.1', 'description': 'Augment Code agent',
             'authors': ['Augment Code'], 'license': 'proprietary',
             'distribution': {'npx': {'package': '@augmentcode/auggie@1.3.1', 'args': ['--acp'],
                                      'env': {'AUGMENT_DISABLE_AUTO_UPDATE': '1'}}}},
            {'id': 'fast-agent', 'name': 'fast-agent', 'version': '0.10.66', 'description': 'Build agents',
             'authors': ['evalstate'], 'license': 'Apache-2.0',
             'distribution': {'uvx': {'package': 'fast-agent-acp==0.10.66', 'args': ['-x']}}},
            {'id': 'amp-acp', 'name': 'Amp', 'version': amp_version, 'description': 'ACP wrapper for Amp',
             'repository': 'https://github.com/tao12345666333/amp-acp', 'authors': ['tao12345666333'],
             'license': 'Apache-2.0', 'distribution': {'binary': binary}},
            {'id': 'bad-bin', 'name': 'Bad Download', 'version': '1.0.0', 'description': 'Wrong sha256',
             'authors': ['nobody'], 'license': 'MIT', 'distribution': {'binary': bad}},
            {'id': 'no-name'},
        ]}))

    def run_editor(self, actions, env=None, size='1200x800', page=True):
        """a narrow tab at 1200x800 (the sidebar and the agents panel take the rest); a wide one at 1920x1080;
        page: the Add an agent page is opened first (which fetches the registry)"""
        script = self.work / 'actions.rsc'
        first = ['acp-registry', 'wait 3000'] if page else []
        script.write_text('\n'.join([*first, *actions, 'quit']) + '\n')
        result = subprocess.run([str(EXE), str(self.proj), '--headless', size, '--scale', '1',
                                 '--script', str(script)], env=env or self.env, capture_output=True,
                                timeout=90)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors='replace'))
        return result.stdout.decode('utf-8', errors='replace').splitlines()

    def agents(self, out):
        """the last print-acp-registry's agent lines, by id"""
        rows = {}
        for line in out:
            if line.startswith('registry '):
                rows = {}
            elif line.startswith('agent '):
                rows[line.split()[1]] = line
        return rows

    def config(self):
        return (self.home / 'config/flint/config').read_text()

    def test_rows_matrix_and_what_the_config_has(self):
        out = self.run_editor(['print-acp-registry'])
        self.assertIn('registry agents=5 busy=0 error=', out)       # the row without a name is left out
        rows = self.agents(out)
        self.assertEqual(sorted(rows), ['amp-acp', 'auggie', 'bad-bin', 'claude-acp', 'fast-agent'])
        self.assertIn(' runs=npx added ', rows['claude-acp'])       # its package is the config's agent
        self.assertIn(' runs=npx add ', rows['auggie'])
        self.assertIn(' signin=browser ', rows['auggie'])           # the matrix's "agent" sign-in
        self.assertIn('cmd=npx -y @augmentcode/auggie@1.3.1 --acp', rows['auggie'])
        self.assertIn('cmd=uvx fast-agent-acp==0.10.66 -x', rows['fast-agent'])
        self.assertIn(' runs=download ', rows['amp-acp'])
        self.assertIn(' caps=11 ', rows['amp-acp'])                  # load, list, resume
        self.assertTrue(any(l.startswith('subtitle From the ACP registry · 5 agents') for l in out), out)
        self.assertTrue((self.home / 'state/flint/acp-registry.json').exists())

    def test_filters_and_search(self):
        out = self.run_editor(['acp-registry-filter runs download', 'acp-registry-search amp',
                               'wait 100', 'print-acp-registry'])
        rows = self.agents(out)
        self.assertIn(' shown ', rows['amp-acp'])
        self.assertIn(' hidden ', rows['bad-bin'])                  # a download, but not "amp"
        self.assertIn(' hidden ', rows['auggie'])
        out = self.run_editor(['acp-registry-filter show added', 'acp-registry-filter signin terminal',
                               'wait 100', 'print-acp-registry'])
        rows = self.agents(out)
        self.assertIn(' hidden ', rows['claude-acp'])               # added, but not in the matrix's sign-ins
        self.assertIn(' hidden ', rows['amp-acp'])                  # signs in in a terminal, not added

    def test_add_npx_and_uvx(self):
        out = self.run_editor(['acp-registry-add auggie', 'acp-registry-add fast-agent', 'wait 200',
                               'print-acp-registry'])
        rows = self.agents(out)
        self.assertIn(' added ', rows['auggie'])
        self.assertIn(' added ', rows['fast-agent'])
        config = self.config()
        self.assertIn('acp.auggie = env AUGMENT_DISABLE_AUTO_UPDATE=1 npx -y @augmentcode/auggie@1.3.1 --acp',
                      config)
        self.assertIn('acp.fast-agent = uvx fast-agent-acp==0.10.66 -x', config)
        self.assertIn('acp.claude = npx -y @agentclientprotocol/claude-agent-acp', config)
        out = self.run_editor(['acp-registry-add claude-acp', 'wait 100'])  # already there: nothing new
        self.assertEqual(self.config().count('claude-agent-acp'), 1)

    @unittest.skipIf(os.name == 'nt', 'downloads: macOS and Linux')
    def test_add_a_download_checked_and_unpacked(self):
        out = self.run_editor(['acp-registry-add amp-acp', 'wait 6000', 'print-acp-registry',
                               'acp-registry-open amp-acp', 'wait 100', 'print-acp-registry'])
        rows = self.agents(out)
        self.assertIn(' added ', rows['amp-acp'])
        self.assertNotIn(' update', rows['amp-acp'])
        folder = self.home / '.flint/agents/amp-acp/0.13.0'
        self.assertTrue((folder / 'fake-agent').exists())
        self.assertFalse(Path(str(folder) + '.part').exists())
        self.assertIn('acp.amp = %s/fake-agent serve' % folder, self.config())
        self.assertIn('fact Command: ~/.flint/agents/amp-acp/0.13.0/fake-agent serve', out)
        self.assertIn('fact Sign-in: In a terminal', out)
        self.assertTrue(any(l.startswith('fact Works with flint: ✓ starts  ✓ resume  ✓ session list  ✗ fork')
                            for l in out), out)

    @unittest.skipIf(os.name == 'nt', 'downloads: macOS and Linux')
    def test_a_download_that_does_not_match_its_sha256(self):
        out = self.run_editor(['acp-registry-add bad-bin', 'wait 6000', 'print-acp-registry',
                               'acp-registry-open bad-bin', 'wait 100', 'print-acp-registry'])
        rows = self.agents(out)
        self.assertIn(' add failed ', rows['bad-bin'])
        self.assertIn('button Retry at=', '\n'.join(out))
        self.assertNotIn('acp.bad-bin', self.config())
        folder = self.home / '.flint/agents/bad-bin/1.0.0'
        self.assertFalse(folder.exists())                           # nothing kept, the download neither
        self.assertFalse(Path(str(folder) + '.part').exists())

    @unittest.skipIf(os.name == 'nt', 'downloads: macOS and Linux')
    def test_a_newer_version_is_an_update(self):
        self.run_editor(['acp-registry-add amp-acp', 'wait 6000'])
        self.write_registry('0.14.0')
        out = self.run_editor(['acp-registry-refresh', 'wait 3000', 'print-acp-registry'])
        self.assertIn(' added update ', self.agents(out)['amp-acp'])
        out = self.run_editor(['acp-registry-add amp-acp', 'wait 6000', 'print-acp-registry'])
        self.assertNotIn(' update', self.agents(out)['amp-acp'])
        config = self.config()
        self.assertIn('agents/amp-acp/0.14.0/fake-agent serve', config)
        self.assertEqual(config.count('acp.amp'), 1)                # the same agent, its command moved on

    def test_the_cache_serves_without_the_registry(self):
        self.run_editor(['print-acp-registry'])
        env = dict(self.env, FLINT_ACP_REGISTRY=(self.srv / 'gone.json').as_uri())
        out = self.run_editor(['acp-registry-refresh', 'wait 3000', 'print-acp-registry'], env=env)
        line = [l for l in out if l.startswith('registry ')][-1]
        self.assertIn('agents=5', line)
        self.assertIn('error=the registry could not be downloaded', line)
        self.assertTrue(any("couldn't refresh" in l for l in out if l.startswith('subtitle')), out)

    def test_the_page_and_its_details(self):
        out = self.run_editor(['print-acp-registry', 'acp-registry-open auggie', 'wait 100', 'print-acp-registry'])
        self.assertIn('view=list', out)
        self.assertIn('view=detail auggie', out)
        self.assertIn('fact Runs with: npx', out)
        self.assertIn('fact Command: env AUGMENT_DISABLE_AUTO_UPDATE=1 npx -y @augmentcode/auggie@1.3.1 --acp', out)
        self.assertIn('fact Sign-in: In the browser', out)
        self.assertIn('fact Once added: joins New ▾ in the agents panel as acp.auggie in your config', out)
        self.assertTrue(any(l.startswith('button Add at=') for l in out), out)
        self.assertTrue(any(l.startswith('button \u2039 All agents at=') for l in out), out)

    def test_a_wide_tab_shows_the_list_and_the_details_side_by_side(self):
        out = self.run_editor(['print-acp-registry', 'acp-registry-open amp-acp', 'wait 100',
                               'print-acp-registry'], size='1920x1080')
        first = out[:out.index('view=split', out.index('view=split') + 1)]
        self.assertIn('view=split', first)
        self.assertNotIn('view=detail', out)                         # no Back: the details are beside the list
        self.assertFalse(any(l.startswith('button \u2039') for l in out), out)
        self.assertIn('selected claude-acp', first)                  # the first agent, chosen by default
        self.assertTrue(any(l.startswith('entry chosen claude-acp at=') for l in first), first)
        def at(prefix, lines):
            line = next(l for l in lines if l.startswith(prefix))
            return [int(v) for v in line.rsplit(' at=', 1)[1].split(',')]
        search_free = [l for l in first if l.startswith('button Refresh at=')]
        self.assertTrue(search_free, first)
        entry = at('entry chosen claude-acp', first)
        self.assertTrue(440 <= entry[2] <= 480, entry)               # the list, 470 wide
        self.assertLessEqual(entry[3], 60)                           # tight rows
        refresh = at('button Refresh', first)
        self.assertLess(refresh[1], entry[1])                        # the search and its buttons above the list,
        self.assertGreater(refresh[0], entry[0] + entry[2])          # at the right
        chip = at('button Download', first)
        self.assertLess(chip[1], entry[1])                           # the filters in one row above the list
        self.assertEqual(chip[1], at('button All', first)[1])
        self.assertEqual(chip[1], at('button Terminal', first)[1])
        last = out[out.index('view=split', out.index('view=split') + 1):]
        self.assertIn('selected amp-acp', last)
        self.assertTrue(any(l.startswith('entry chosen amp-acp at=') for l in last), last)
        for card in ('HOW FLINT RUNS IT', 'WORKS WITH FLINT', 'SIGN-IN', 'ONCE ADDED'):
            self.assertIn('card ' + card, last)
        self.assertIn('fact Command: ~/.flint/agents/amp-acp/0.13.0/fake-agent serve', last)
        self.assertIn('fact Sign-in: In a terminal', last)
        out = self.run_editor(['acp-registry-search fast', 'wait 100', 'print-acp-registry'], size='1920x1080')
        self.assertIn('selected fast-agent', out)                    # the chosen one stays one the search leaves


    # ---- a thread whose agent's program is not on this machine ----

    def agents_config(self, lines):
        (self.home / 'config/flint/config').write_text(
            '[updates]\ncheck = false\n[files]\nrestore_session = false\nrestore_project = false\n'
            '[agents]\n' + lines)

    @unittest.skipIf(os.name == 'nt', 'downloads: macOS and Linux')
    def test_a_thread_downloads_its_missing_agent_and_starts(self):
        self.agents_config('acp.amp = amp-acp serve\n')              # no such program here
        out = self.run_editor(['agent-new acp', 'agent-prompt hello', 'wait-agent ready 20000',
                               'print-agent-rows content', 'print-agent-spinner'], page=False)
        folder = self.home / '.flint/agents/amp-acp/0.13.0'
        self.assertTrue((folder / 'fake-agent').exists())           # the registry was fetched, then the agent
        self.assertTrue((self.home / 'state/flint/acp-registry.json').exists())
        self.assertIn('acp.amp = %s/fake-agent serve' % folder, self.config())
        self.assertEqual(self.config().count('acp.amp'), 1)         # the same agent, its command the download's
        text = '\n'.join(out)
        self.assertIn('text # Hello', text)                         # the prompt that waited was answered
        self.assertNotIn('was not found', text)
        self.assertNotIn('Downloading', text)                       # the spinner's words went with the wait

    @unittest.skipIf(os.name == 'nt', 'downloads: macOS and Linux')
    def test_the_thread_says_how_far_the_download_is(self):
        self.agents_config('acp.amp = amp-acp serve\n')
        slow = self.work / 'bin'
        slow.mkdir()
        (slow / 'curl').write_text('#!/bin/sh\nsleep 3\nexec /usr/bin/curl "$@"\n')
        (slow / 'curl').chmod(0o755)
        env = dict(self.env, PATH='%s%s%s' % (slow, os.pathsep, self.env['PATH']))
        out = self.run_editor(['agent-new acp', 'wait 1500', 'print-agent-spinner', 'print-agents'],
                              env=env, page=False)
        text = '\n'.join(out)
        self.assertIn('label=Reading_the_agent_registry', text)
        self.assertIn('shown=1 ', text)                             # with no prompt waiting too
        self.assertNotIn('was not found', text)

    @unittest.skipIf(os.name == 'nt', 'downloads: macOS and Linux')
    def test_a_failed_download_is_an_error_in_the_thread(self):
        self.agents_config('acp.bad-bin = bad-bin\n')
        out = self.run_editor(['agent-new acp', 'wait 6000', 'print-agent-error', 'print-agent-input', 'print-agents'],
                              page=False)
        text = '\n'.join(out)
        self.assertIn('bad-bin could not be downloaded from the ACP registry: the download does not match '
                      'its sha256. Retry, or install bad-bin yourself and change its command in the config '
                      'file ([agents] acp.bad-bin = command).', text)
        self.assertIn('acp.bad-bin = bad-bin\n', self.config())     # the config is as it was
        self.assertFalse((self.home / '.flint/agents/bad-bin').exists() and
                         any((self.home / '.flint/agents/bad-bin').iterdir()))

    @unittest.skipIf(os.name == 'nt', 'downloads: macOS and Linux')
    def test_no_registry_is_an_error_in_the_thread(self):
        self.agents_config('acp.amp = amp-acp serve\n')
        env = dict(self.env, FLINT_ACP_REGISTRY=(self.srv / 'gone.json').as_uri())
        out = self.run_editor(['agent-new acp', 'wait 4000', 'print-agent-error', 'print-agent-input'], env=env, page=False)
        self.assertIn('amp could not be downloaded from the ACP registry: the ACP registry could not be read '
                      '(the registry could not be downloaded). Retry, or install amp yourself',
                      '\n'.join(out))

    def test_an_agent_the_registry_lacks_is_missing_as_before(self):
        self.agents_config('acp.mine = my-own-agent --acp\n')
        out = self.run_editor(['agent-new acp', 'wait 4000', 'print-agent-error', 'print-agent-input'], page=False)
        text = '\n'.join(out)
        self.assertIn('my-own-agent was not found. Install it, or change the command of mine', text)
        self.assertNotIn('could not be downloaded', text)


if __name__ == '__main__':
    unittest.main()
