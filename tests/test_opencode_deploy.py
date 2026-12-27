"""OpenCode 部署函数级沙盘：只经 CCG_INSTALL_LIB_ONLY 入口加载函数，隔离 HOME、XDG 与 PATH。

运行：uv run --frozen pytest tests/test_opencode_deploy.py
"""
import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
LIB_ONLY = 'source "$1/install.sh"; ccg_discover_managed_roots; deploy_shared; deploy_opencode'


class OpenCodeDeployTest(unittest.TestCase):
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
            'XDG_CONFIG_HOME': str(self.home / '.config'),
            'LC_ALL': 'C',
            'CCG_INSTALL_LIB_ONLY': '1',
        }

    def run_lib(self, snippet, **extra):
        env = dict(self.env)
        env.update(extra)
        return subprocess.run(['bash', '-c', snippet, 'opencode-deploy-test', str(self.repo)],
                              env=env, check=True, capture_output=True, text=True)

    def deploy(self, **extra):
        return self.run_lib(LIB_ONLY, **extra)

    def config_dir(self):
        return self.home / '.config' / 'opencode'

    def make_cli_stub(self, name):
        bin_dir = self.root / 'bin'
        bin_dir.mkdir(exist_ok=True)
        stub = bin_dir / name
        stub.write_text('#!/bin/sh\nexit 0\n')
        stub.chmod(stub.stat().st_mode | stat.S_IXUSR)
        return f'{bin_dir}:/usr/bin:/bin'

    def test_skips_without_opencode_dirs_or_binary(self):
        self.deploy()
        self.assertFalse(self.config_dir().exists())

    def test_deploys_when_opencode_in_path(self):
        self.assertFalse(self.config_dir().exists())
        path = self.make_cli_stub('opencode')
        self.deploy(PATH=path)
        rules = self.config_dir() / 'AGENTS.md'
        self.assertTrue(rules.is_symlink())
        self.assertEqual(Path(os.readlink(rules)), (self.repo / 'GLOBAL_AGENTS.md').resolve())

    def test_deploys_when_opencode2_in_path(self):
        self.assertFalse(self.config_dir().exists())
        path = self.make_cli_stub('opencode2')
        self.assertEqual([p.name for p in (self.root / 'bin').iterdir()], ['opencode2'])
        self.deploy(PATH=path)
        rules = self.config_dir() / 'AGENTS.md'
        self.assertTrue(rules.is_symlink())
        self.assertEqual(Path(os.readlink(rules)), (self.repo / 'GLOBAL_AGENTS.md').resolve())

    def test_deploys_when_opencode_home_dir_present(self):
        (self.home / '.opencode').mkdir()
        self.deploy()
        rules = self.config_dir() / 'AGENTS.md'
        self.assertTrue(rules.is_symlink())
        self.assertEqual(Path(os.readlink(rules)), (self.repo / 'GLOBAL_AGENTS.md').resolve())

    def test_deploys_when_config_dir_present(self):
        self.config_dir().mkdir(parents=True)
        self.deploy()
        rules = self.config_dir() / 'AGENTS.md'
        self.assertTrue(rules.is_symlink())
        self.assertEqual(Path(os.readlink(rules)), (self.repo / 'GLOBAL_AGENTS.md').resolve())

    def test_opencode_config_dir_override_takes_precedence(self):
        custom_cfg = self.root / 'custom-opencode'
        custom_cfg.mkdir()
        self.deploy(OPENCODE_CONFIG_DIR=str(custom_cfg))
        self.assertTrue((custom_cfg / 'AGENTS.md').is_symlink())
        self.assertEqual(Path(os.readlink(custom_cfg / 'AGENTS.md')), (self.repo / 'GLOBAL_AGENTS.md').resolve())
        self.assertFalse(self.config_dir().exists())

    def test_backs_up_existing_rules_and_is_idempotent(self):
        cfg = self.config_dir()
        cfg.mkdir(parents=True)
        (cfg / 'AGENTS.md').write_text('custom opencode rules\n')

        self.deploy()

        backup = cfg / 'AGENTS.md.bak'
        self.assertTrue(backup.exists())
        self.assertEqual(backup.read_text(), 'custom opencode rules\n')
        rules = cfg / 'AGENTS.md'
        self.assertTrue(rules.is_symlink())
        first = os.lstat(rules)

        self.deploy()
        second = os.lstat(rules)
        self.assertEqual(first.st_ino, second.st_ino)
        self.assertEqual(first.st_ctime_ns, second.st_ctime_ns)

    def test_cleans_retired_managed_skill_symlink_preserving_user_skill(self):
        skills = self.config_dir() / 'skills'
        skills.mkdir(parents=True)
        (skills / 'routine-dev').symlink_to(self.repo / 'skills' / 'routine-dev')
        custom = skills / 'my-opencode-skill'
        custom.mkdir()
        (custom / 'SKILL.md').write_text('custom\n')

        self.deploy()

        self.assertFalse(os.path.lexists(skills / 'routine-dev'))
        self.assertTrue((custom / 'SKILL.md').is_file())


if __name__ == '__main__':
    unittest.main()
