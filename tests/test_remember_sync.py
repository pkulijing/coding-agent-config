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

    def test_private_repo_bind_overlay_skills_collision_and_stale_cleanup(self):
        env = dict(self.env, PATH=os.environ['PATH'])
        (self.home / '.gemini' / 'antigravity').mkdir(parents=True)
        priv = self.root / 'private'
        (priv / 'skills' / 'acr-zspace-deploy').mkdir(parents=True)
        (priv / 'skills' / 'acr-zspace-deploy' / 'SKILL.md').write_text('private deploy\n')
        (priv / 'skills' / 'commit').mkdir(parents=True)
        (priv / 'skills' / 'commit' / 'SKILL.md').write_text('should not override\n')
        (priv / 'playbooks').mkdir(parents=True)
        (priv / 'playbooks' / 'infra.md').write_text('private infra\n')

        r_bind = subprocess.run(
            ['bash', str(self.repo / 'install.sh'), '--private', str(priv)],
            env=env, check=True, capture_output=True, text=True,
        )
        priv_link = self.home / '.coding-agent' / 'private-repo'
        self.assertTrue(priv_link.is_symlink())
        self.assertEqual(Path(os.readlink(priv_link)), priv.resolve())

        for skills_root in (self.home / '.agents' / 'skills', self.home / '.gemini' / 'config' / 'skills'):
            priv_skill = skills_root / 'acr-zspace-deploy'
            self.assertTrue(priv_skill.is_symlink(), str(priv_skill))
            self.assertEqual(Path(os.readlink(priv_skill)), priv_link / 'skills' / 'acr-zspace-deploy')
            self.assertEqual((priv_skill / 'SKILL.md').read_text(), 'private deploy\n')
            pub_commit = skills_root / 'commit'
            self.assertEqual(Path(os.readlink(pub_commit)), self.home / '.coding-agent' / 'skills' / 'commit')
        self.assertIn('commit', r_bind.stdout + r_bind.stderr)

        # Managed private skill must not be flagged as unmanaged
        scan = subprocess.run(
            ['bash', '-c', 'source "$1/install.sh"; ccg_discover_managed_roots; find_unmanaged_skills',
             'unmanaged-priv-test', str(self.repo)],
            env=env, check=True, capture_output=True, text=True,
        )
        self.assertEqual(scan.stdout.strip(), '')

        # Subsequent bare install keeps private mount active
        subprocess.run(['bash', str(self.repo / 'install.sh')], env=env, check=True, capture_output=True, text=True)
        self.assertTrue((self.home / '.agents' / 'skills' / 'acr-zspace-deploy').is_symlink())

        # Removing a skill from private repo cleans stale symlinks on next install
        shutil.rmtree(priv / 'skills' / 'acr-zspace-deploy')
        subprocess.run(['bash', str(self.repo / 'install.sh')], env=env, check=True, capture_output=True, text=True)
        self.assertFalse(os.path.lexists(self.home / '.agents' / 'skills' / 'acr-zspace-deploy'))
        self.assertFalse(os.path.lexists(self.home / '.gemini' / 'config' / 'skills' / 'acr-zspace-deploy'))

        # Re-add skill, bind/install, then detach removes private-repo link and stale skill links
        (priv / 'skills' / 'nas-ops').mkdir(parents=True)
        (priv / 'skills' / 'nas-ops' / 'SKILL.md').write_text('nas\n')
        subprocess.run(['bash', str(self.repo / 'install.sh')], env=env, check=True, capture_output=True, text=True)
        self.assertTrue((self.home / '.agents' / 'skills' / 'nas-ops').is_symlink())

        subprocess.run(['bash', str(self.repo / 'install.sh'), '--detach-private'],
                       env=env, check=True, capture_output=True, text=True)
        self.assertFalse(os.path.lexists(priv_link))
        self.assertFalse(os.path.lexists(self.home / '.agents' / 'skills' / 'nas-ops'))
        self.assertFalse(os.path.lexists(self.home / '.gemini' / 'config' / 'skills' / 'nas-ops'))
        self.assertTrue((self.home / '.agents' / 'skills' / 'commit').is_symlink())

    def test_private_repo_rejects_linked_worktree(self):
        env = dict(self.env, PATH=os.environ['PATH'],
                   GIT_AUTHOR_NAME='Test', GIT_AUTHOR_EMAIL='test@example.invalid',
                   GIT_COMMITTER_NAME='Test', GIT_COMMITTER_EMAIL='test@example.invalid')
        priv = self.root / 'priv-main'
        priv.mkdir()
        (priv / 'README.md').write_text('priv\n')
        for args in (['init', '-b', 'main'], ['add', 'README.md'], ['commit', '-m', 'init']):
            subprocess.run(['git', '-C', str(priv), *args], env=env, check=True, capture_output=True)
        wt = self.root / 'priv-wt'
        subprocess.run(['git', '-C', str(priv), 'worktree', 'add', '-b', 'feat', str(wt)],
                       env=env, check=True, capture_output=True)

        r = subprocess.run(['bash', str(self.repo / 'install.sh'), '--private', str(wt)],
                           env=env, capture_output=True, text=True)
        self.assertNotEqual(r.returncode, 0)
        self.assertFalse(os.path.lexists(self.home / '.coding-agent' / 'private-repo'))

    def _init_private_git_fixture(self, git_env, git, agent_home, branch='main'):
        bare = self.root / 'priv-origin.git'
        work = self.root / 'priv-work'
        subprocess.run(['git', 'init', '--bare', '-b', branch, str(bare)],
                       env=git_env, check=True, capture_output=True)
        subprocess.run(['git', 'clone', str(bare), str(work)],
                       env=git_env, check=True, capture_output=True)
        git(work, 'checkout', '-B', branch)
        (work / 'README.md').write_text('priv\n')
        git(work, 'add', 'README.md')
        git(work, 'commit', '-m', 'init priv')
        git(work, 'push', '-u', 'origin', branch)
        git(bare, 'symbolic-ref', 'HEAD', f'refs/heads/{branch}')

        pusher = self.root / 'priv-pusher'
        subprocess.run(['git', 'clone', str(bare), str(pusher)],
                       env=git_env, check=True, capture_output=True)
        (pusher / 'skills' / 'nas-deploy').mkdir(parents=True)
        (pusher / 'skills' / 'nas-deploy' / 'SKILL.md').write_text('nas\n')
        git(pusher, 'add', '-A')
        git(pusher, 'commit', '-m', 'add nas-deploy')
        git(pusher, 'push', 'origin', branch)
        remote_head = git(pusher, 'rev-parse', 'HEAD')

        (agent_home / 'private-repo').symlink_to(work)
        return work, remote_head

    def test_auto_update_syncs_private_repo_even_when_public_up_to_date(self):
        work, agent_home, install_marker, _, git_env, git = self._init_git_fixture()
        # Advance public worktree to match origin/master first
        git(work, 'pull', '--ff-only', 'origin', 'master')
        pub_head = git(work, 'rev-parse', 'HEAD')
        priv_work, priv_remote = self._init_private_git_fixture(git_env, git, agent_home, branch='main')

        r = subprocess.run(
            ['bash', str(work / 'scripts' / 'auto-update.sh'), '--now'],
            env=git_env, check=True, capture_output=True, text=True,
        )
        self.assertEqual(git(work, 'rev-parse', 'HEAD'), pub_head)
        self.assertEqual(git(priv_work, 'rev-parse', 'HEAD'), priv_remote)
        self.assertTrue((priv_work / 'skills' / 'nas-deploy' / 'SKILL.md').is_file())
        self.assertTrue(install_marker.is_file())
        self.assertIn('private: updated to', r.stdout)

    def test_auto_update_dirty_private_skips_private_without_blocking_public(self):
        work, agent_home, install_marker, remote_head, git_env, git = self._init_git_fixture()
        priv_work, priv_remote = self._init_private_git_fixture(git_env, git, agent_home, branch='main')
        priv_initial = git(priv_work, 'rev-parse', 'HEAD')
        (priv_work / 'draft.md').write_text('untracked\n')

        r = subprocess.run(
            ['bash', str(work / 'scripts' / 'auto-update.sh'), '--now'],
            env=git_env, check=True, capture_output=True, text=True,
        )
        self.assertIn('skip (private): dirty working tree', r.stdout)
        self.assertEqual(git(priv_work, 'rev-parse', 'HEAD'), priv_initial)
        self.assertNotEqual(priv_initial, priv_remote)
        self.assertEqual(git(work, 'rev-parse', 'HEAD'), remote_head)
        self.assertTrue(install_marker.is_file())

    def test_auto_update_fails_closed_when_git_status_errors(self):
        work, _, install_marker, remote_head, git_env, git = self._init_git_fixture()
        initial_head = git(work, 'rev-parse', 'HEAD')
        # Corrupt git index directly so real git status --porcelain exits 128 on any host PATH
        (work / '.git' / 'index').write_bytes(b'corrupt-index-data')

        r = subprocess.run(
            ['bash', str(work / 'scripts' / 'auto-update.sh'), '--now'],
            env=git_env, check=True, capture_output=True, text=True,
        )
        self.assertIn('skip: dirty working tree', r.stdout)
        self.assertEqual(git(work, 'rev-parse', 'HEAD'), initial_head)
        self.assertNotEqual(initial_head, remote_head)
        self.assertFalse(install_marker.exists())

    def test_private_skill_promoted_to_public_switches_in_single_install(self):
        env = dict(self.env, PATH=os.environ['PATH'])
        (self.home / '.gemini' / 'antigravity').mkdir(parents=True)
        priv = self.root / 'private'
        (priv / 'skills' / 'shared-tool').mkdir(parents=True)
        (priv / 'skills' / 'shared-tool' / 'SKILL.md').write_text('private v1\n')

        subprocess.run(['bash', str(self.repo / 'install.sh'), '--private', str(priv)],
                       env=env, check=True, capture_output=True, text=True)
        for root in (self.home / '.agents' / 'skills', self.home / '.gemini' / 'config' / 'skills'):
            self.assertEqual(Path(os.readlink(root / 'shared-tool')),
                             self.home / '.coding-agent' / 'private-repo' / 'skills' / 'shared-tool')

        # Promote same-name skill into public repo -> single install must switch atomically to public
        (self.repo / 'skills' / 'shared-tool').mkdir(parents=True)
        (self.repo / 'skills' / 'shared-tool' / 'SKILL.md').write_text('public v2\n')
        subprocess.run(['bash', str(self.repo / 'install.sh')],
                       env=env, check=True, capture_output=True, text=True)
        for root in (self.home / '.agents' / 'skills', self.home / '.gemini' / 'config' / 'skills'):
            skill = root / 'shared-tool'
            self.assertTrue(skill.is_symlink(), str(skill))
            self.assertEqual(Path(os.readlink(skill)), self.home / '.coding-agent' / 'skills' / 'shared-tool')
            self.assertEqual((skill / 'SKILL.md').read_text(), 'public v2\n')

    def test_auto_update_sigterm_exits_and_releases_lock(self):
        import signal
        work, agent_home, _, _, git_env, git = self._init_git_fixture()
        git(work, 'pull', '--ff-only', 'origin', 'master')
        started_marker = self.root / 'install-started'
        (work / 'install.sh').write_text(
            f'#!/usr/bin/env bash\necho started > "{started_marker}"\nsleep 2\n'
        )
        (work / 'install.sh').chmod(0o755)
        git(work, 'add', 'install.sh')
        git(work, 'commit', '-m', 'slow install')
        git(work, 'push', 'origin', 'master')

        # Trigger FORCE_INSTALL path cleanly via INFLIGHT_FILE
        inflight = agent_home / '.auto-update-inflight'
        inflight.write_text('100\n')
        stamp = agent_home / '.auto-update-last-run'
        proc = subprocess.Popen(
            ['bash', str(work / 'scripts' / 'auto-update.sh'), '--now'],
            env=git_env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        lock_dir = agent_home / '.auto-update.lock'
        deadline = time.time() + 5
        while time.time() < deadline and not started_marker.exists():
            time.sleep(0.05)
        self.assertTrue(started_marker.exists())
        self.assertTrue((lock_dir / 'pid').exists())
        proc.send_signal(signal.SIGTERM)
        rc = proc.wait(timeout=10)
        self.assertEqual(rc, 143)
        self.assertFalse(lock_dir.exists())
        self.assertTrue(inflight.exists())
        self.assertFalse(stamp.exists())

    def test_install_private_cli_conflicts_and_utf8_warnings(self):
        env = dict(self.env, PATH=os.environ['PATH'], LC_ALL='en_US.UTF-8')
        priv = self.root / 'priv'
        priv.mkdir()
        r_conflict = subprocess.run(
            ['bash', str(self.repo / 'install.sh'), '--private', str(priv), '--detach-private'],
            env=env, capture_output=True, text=True,
        )
        self.assertEqual(r_conflict.returncode, 2)
        r_missing = subprocess.run(
            ['bash', str(self.repo / 'install.sh'), '--private'],
            env=env, capture_output=True, text=True,
        )
        self.assertEqual(r_missing.returncode, 2)

        # Non-symlink directory at private-repo under UTF-8 locale must warn cleanly (no unbound variable)
        priv_real = self.home / '.coding-agent' / 'private-repo'
        priv_real.mkdir(parents=True)
        r_detach = subprocess.run(
            ['bash', str(self.repo / 'install.sh'), '--detach-private'],
            env=env, capture_output=True, text=True,
        )
        self.assertEqual(r_detach.returncode, 0, r_detach.stderr)
        self.assertTrue(priv_real.is_dir())
        self.assertNotIn('unbound variable', r_detach.stderr)

    def test_auto_update_private_missing_remote_ref_and_transient_stamp(self):
        work, agent_home, _, _, git_env, git = self._init_git_fixture()
        priv_work, _ = self._init_private_git_fixture(git_env, git, agent_home, branch='main')
        # Delete remote-tracking ref and narrow fetch refspec so fetch succeeds without updating origin/main
        git(priv_work, 'config', 'remote.origin.fetch', '+refs/heads/other:refs/remotes/origin/other')
        git(priv_work, 'update-ref', '-d', 'refs/remotes/origin/main')

        stamp = agent_home / '.auto-update-last-run'
        if stamp.exists():
            stamp.unlink()
        r = subprocess.run(
            ['bash', str(work / 'scripts' / 'auto-update.sh'), '--now'],
            env=git_env, check=True, capture_output=True, text=True,
        )
        self.assertIn('skip (private): remote ref origin/main not found', r.stdout)
        self.assertNotIn('non-fast-forward', r.stdout)
        self.assertFalse(stamp.exists())


if __name__ == '__main__':
    unittest.main()
