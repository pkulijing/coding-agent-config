"""跨设备记忆同步测试：野生技能巡检与 auto-update.sh --now 即时同步。

运行：uv run --frozen pytest tests/test_remember_sync.py
"""
import os
import shutil
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]


class RememberSyncTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.home = self.root / 'home'
        self.home.mkdir()
        self.repo = self.root / 'repo'
        self.repo.mkdir()
        for name in ('install.sh', 'GLOBAL_AGENTS.md', 'codex.config.base.toml',
                     'user.config.example.env', 'uv.config.base.toml',
                     'scripts', 'skills', 'templates', 'playbooks', 'agents'):
            src = REPO / name
            if src.is_dir():
                shutil.copytree(src, self.repo / name)
            else:
                shutil.copy2(src, self.repo / name)
        self.env = {
            'HOME': str(self.home),
            'PATH': '/usr/bin:/bin',
            'GIT_CONFIG_GLOBAL': str(self.home / '.gitconfig'),
            'GIT_CONFIG_NOSYSTEM': '1',
            'XDG_CONFIG_HOME': str(self.home / '.config'),
            'LC_ALL': 'C',
            'CCG_INSTALL_LIB_ONLY': '1',
        }

    def test_find_unmanaged_skills_skips_managed_and_orca_bundled(self):
        shared_skills = self.home / '.coding-agent' / 'skills'
        shared_skills.mkdir(parents=True)
        ag_skills = self.home / '.gemini' / 'config' / 'skills'
        agents_skills = self.home / '.agents' / 'skills'
        ag_skills.mkdir(parents=True)
        agents_skills.mkdir(parents=True)

        # Managed symlinks (shared + direct checkout) -> ignored
        (ag_skills / 'commit').symlink_to(shared_skills / 'commit')
        (agents_skills / 'start').symlink_to(self.repo / 'skills' / 'start')

        # Orca bundled skills -> ignored
        for bundled in ('orca-cli', 'orca-computer-use', 'orchestration', 'jira-tickets', 'linear-tickets'):
            d = agents_skills / bundled
            d.mkdir()
            (d / 'SKILL.md').write_text('bundled\n')

        # Unmanaged local skills -> reported without modifying or removing
        nas_skill = ag_skills / 'acr-zspace-deploy'
        nas_skill.mkdir()
        (nas_skill / 'SKILL.md').write_text('deploy runbook\n')
        local_skill = agents_skills / 'my-local-skill'
        local_skill.mkdir()
        (local_skill / 'SKILL.md').write_text('local runbook\n')

        # Directory without SKILL.md -> ignored
        (ag_skills / 'empty-dir').mkdir()

        result = subprocess.run(
            ['bash', '-c', 'source "$1/install.sh"; ccg_discover_managed_roots; find_unmanaged_skills',
             'unmanaged-test', str(self.repo)],
            env=self.env, check=True, capture_output=True, text=True,
        )
        found = {line.strip() for line in result.stdout.splitlines() if line.strip()}
        self.assertEqual(found, {str(nas_skill), str(local_skill)})
        # Original files must remain untouched
        self.assertEqual((nas_skill / 'SKILL.md').read_text(), 'deploy runbook\n')
        self.assertEqual((local_skill / 'SKILL.md').read_text(), 'local runbook\n')

    def _init_git_fixture(self):
        git_env = {
            **self.env,
            'PATH': os.environ['PATH'],
            'GIT_AUTHOR_NAME': 'Test',
            'GIT_AUTHOR_EMAIL': 'test@example.invalid',
            'GIT_COMMITTER_NAME': 'Test',
            'GIT_COMMITTER_EMAIL': 'test@example.invalid',
        }
        del git_env['CCG_INSTALL_LIB_ONLY']

        bare = self.root / 'origin.git'
        work = self.root / 'work'
        agent_home = self.home / '.coding-agent'
        agent_home.mkdir(parents=True)
        git_env['AGENT_HOME'] = str(agent_home)

        def git(cwd, *args):
            return subprocess.run(['git', '-C', str(cwd), *args], env=git_env,
                                  check=True, capture_output=True, text=True).stdout.strip()

        subprocess.run(['git', 'init', '--bare', '-b', 'master', str(bare)],
                       env=git_env, check=True, capture_output=True)
        subprocess.run(['git', 'clone', str(bare), str(work)],
                       env=git_env, check=True, capture_output=True)
        git(work, 'checkout', '-B', 'master')

        (work / 'scripts').mkdir()
        shutil.copy2(REPO / 'scripts' / 'auto-update.sh', work / 'scripts' / 'auto-update.sh')
        install_marker = self.root / 'install-ran'
        (work / 'install.sh').write_text(f'#!/usr/bin/env bash\necho ran >> "{install_marker}"\n')
        (work / 'install.sh').chmod(0o755)
        git(work, 'add', '-A')
        git(work, 'commit', '-m', 'init')
        git(work, 'push', '-u', 'origin', 'master')

        # Push a second commit via a separate clone so work is behind origin/master
        pusher = self.root / 'pusher'
        subprocess.run(['git', 'clone', str(bare), str(pusher)],
                       env=git_env, check=True, capture_output=True)
        (pusher / 'new-skill.md').write_text('synced\n')
        git(pusher, 'add', 'new-skill.md')
        git(pusher, 'commit', '-m', 'remote update')
        git(pusher, 'push', 'origin', 'master')
        remote_head = git(pusher, 'rev-parse', 'HEAD')

        return work, agent_home, install_marker, remote_head, git_env, git

    def test_auto_update_now_bypasses_throttle_and_prints_status(self):
        work, agent_home, install_marker, remote_head, git_env, git = self._init_git_fixture()
        initial_head = git(work, 'rev-parse', 'HEAD')
        self.assertNotEqual(initial_head, remote_head)

        # Write a fresh throttle stamp (< 1800s ago)
        (agent_home / '.auto-update-last-run').write_text(f'{int(time.time())}\n')

        # Without --now: silently throttled
        r_throttled = subprocess.run(
            ['bash', str(work / 'scripts' / 'auto-update.sh')],
            env=git_env, check=True, capture_output=True, text=True,
        )
        self.assertEqual(r_throttled.stdout, '')
        self.assertEqual(git(work, 'rev-parse', 'HEAD'), initial_head)
        self.assertFalse(install_marker.exists())

        # With --now: bypasses throttle, pulls, runs install.sh, prints status
        r_now = subprocess.run(
            ['bash', str(work / 'scripts' / 'auto-update.sh'), '--now'],
            env=git_env, check=True, capture_output=True, text=True,
        )
        self.assertEqual(git(work, 'rev-parse', 'HEAD'), remote_head)
        self.assertTrue((work / 'new-skill.md').is_file())
        self.assertTrue(install_marker.is_file())
        self.assertIn('ok: updated to', r_now.stdout)

    def test_auto_update_rejects_unknown_option(self):
        work, _, _, _, git_env, _ = self._init_git_fixture()
        r = subprocess.run(
            ['bash', str(work / 'scripts' / 'auto-update.sh'), '--unknown'],
            env=git_env, capture_output=True, text=True,
        )
        self.assertEqual(r.returncode, 2)

    def test_reinstall_via_global_repo_symlink_keeps_physical_targets(self):
        env = dict(self.env, PATH=os.environ['PATH'])
        subprocess.run(
            ['bash', str(self.repo / 'install.sh')],
            env=env, check=True, capture_output=True, text=True,
        )
        global_repo_link = self.home / '.coding-agent' / 'global-repo'
        self.assertEqual(Path(os.readlink(global_repo_link)), self.repo.resolve())

        # Re-run through the symlink path (as /remember invokes it)
        subprocess.run(
            ['bash', str(global_repo_link / 'install.sh')],
            env=env, check=True, capture_output=True, text=True,
        )
        self.assertEqual(Path(os.readlink(global_repo_link)), self.repo.resolve())
        for name in ('scripts', 'templates', 'playbooks', 'skills', 'agents'):
            link = self.home / '.coding-agent' / name
            self.assertEqual(Path(os.readlink(link)), (self.repo / name).resolve())
            self.assertTrue(link.is_dir())
        self.assertTrue((self.home / '.agents' / 'skills' / 'commit' / 'SKILL.md').is_file())

    def test_auto_update_skips_when_untracked_skill_exists(self):
        work, agent_home, install_marker, remote_head, git_env, git = self._init_git_fixture()
        initial_head = git(work, 'rev-parse', 'HEAD')
        untracked = work / 'skills' / 'wip-skill'
        untracked.mkdir(parents=True)
        (untracked / 'SKILL.md').write_text('draft\n')

        r = subprocess.run(
            ['bash', str(work / 'scripts' / 'auto-update.sh'), '--now'],
            env=git_env, check=True, capture_output=True, text=True,
        )
        self.assertIn('skip: dirty working tree', r.stdout)
        self.assertEqual(git(work, 'rev-parse', 'HEAD'), initial_head)
        self.assertNotEqual(initial_head, remote_head)
        self.assertFalse(install_marker.exists())

    def test_auto_update_lock_blocks_live_pid_and_recovers_stale_pid(self):
        work, agent_home, install_marker, remote_head, git_env, git = self._init_git_fixture()
        lock_dir = agent_home / '.auto-update.lock'
        lock_dir.mkdir()
        (lock_dir / 'pid').write_text(f'{os.getpid()}\n')
        inflight = agent_home / '.auto-update-inflight'
        inflight.write_text('12345\n')

        r_busy = subprocess.run(
            ['bash', str(work / 'scripts' / 'auto-update.sh'), '--now'],
            env=git_env, capture_output=True, text=True,
        )
        self.assertEqual(r_busy.returncode, 1)
        self.assertIn('another auto-update is running', r_busy.stdout)
        self.assertTrue(inflight.exists())
        self.assertFalse(install_marker.exists())

        # Replace with a guaranteed-dead PID -> stale lock is recovered
        (lock_dir / 'pid').write_text('999999\n')
        r_stale = subprocess.run(
            ['bash', str(work / 'scripts' / 'auto-update.sh'), '--now'],
            env=git_env, check=True, capture_output=True, text=True,
        )
        self.assertIn('recovered stale lock', r_stale.stdout)
        self.assertEqual(git(work, 'rev-parse', 'HEAD'), remote_head)
        self.assertFalse(lock_dir.exists())
        self.assertFalse(inflight.exists())


if __name__ == '__main__':
    unittest.main()
