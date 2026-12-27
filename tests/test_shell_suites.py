"""将活跃的 shell 隔离沙盘测试与 helper 自测纳入统一的 pytest 入口。"""

import os
from pathlib import Path
import subprocess
import sys

import pytest

REPO = Path(__file__).resolve().parents[1]

SHELL_SUITES = [
    "tests/test_unlink_legacy.sh",
    "tests/test_worktree_guard.sh",
    ".github/scripts/ff-merge.test.sh",
]


@pytest.mark.parametrize("relative_path", SHELL_SUITES)
def test_shell_sandbox_suite(relative_path):
    script = REPO / relative_path
    result = subprocess.run(
        ["bash", str(script)],
        cwd=REPO,
        capture_output=True,
        text=True,
        timeout=120,
    )
    assert result.returncode == 0, f"{relative_path} failed:\n{result.stdout}\n{result.stderr}"


def test_platform_issue_self_test():
    script = REPO / "scripts/platform_issue.py"
    result = subprocess.run(
        [sys.executable, str(script), "--self-test"],
        cwd=REPO,
        capture_output=True,
        text=True,
        timeout=60,
    )
    assert result.returncode == 0, f"platform_issue --self-test failed:\n{result.stdout}\n{result.stderr}"


_SUITE_PREFIX = {
    "tests/test_unlink_legacy.sh": "ccg-unlink-legacy.",
    "tests/test_worktree_guard.sh": "ccg-worktree-guard.",
    ".github/scripts/ff-merge.test.sh": "ccg-ff-merge.",
}


@pytest.mark.parametrize("relative_path", SHELL_SUITES)
@pytest.mark.parametrize("mktemp_mode", ["fail_empty", "return_cwd", "return_ancestor_prefix", "return_traversal"])
def test_shell_suites_fail_safe_when_mktemp_breaks(tmp_path, relative_path, mktemp_mode):
    prefix = _SUITE_PREFIX[relative_path]
    tmp_base = tmp_path / "tmpbase"
    tmp_base.mkdir()
    tmp_base_phys = tmp_base.resolve()

    if mktemp_mode == "return_ancestor_prefix":
        workdir = tmp_path / f"{prefix}fake" / "workdir"
        fake_out = workdir
    elif mktemp_mode == "return_traversal":
        workdir = tmp_path / "workdir"
        victim = tmp_path / "victim"
        victim.mkdir()
        (victim / "canary.txt").write_text("keep", encoding="utf-8")
        (tmp_base / f"{prefix}seed").mkdir()
        fake_out = tmp_base / f"{prefix}seed" / ".." / ".." / "victim"
    else:
        workdir = tmp_path / "workdir"
        fake_out = workdir
    workdir.mkdir(parents=True, exist_ok=True)
    canary = workdir / "canary.txt"
    canary.write_text("keep", encoding="utf-8")

    stub_bin = tmp_path / "stub_bin"
    stub_bin.mkdir()
    args_log = tmp_path / "mktemp.args"
    mktemp_stub = stub_bin / "mktemp"
    if mktemp_mode == "fail_empty":
        mktemp_stub.write_text(
            '#!/bin/sh\nprintf \'%s\\n\' "$@" > "$FAKE_MKTEMP_ARGS"\nexit 1\n',
            encoding="utf-8",
        )
    else:
        mktemp_stub.write_text(
            '#!/bin/sh\nprintf \'%s\\n\' "$@" > "$FAKE_MKTEMP_ARGS"\nprintf \'%s\\n\' "$FAKE_MKTEMP_OUT"\nexit 0\n',
            encoding="utf-8",
        )
    mktemp_stub.chmod(0o755)

    env = {
        **os.environ,
        "PATH": f"{stub_bin}:{os.environ['PATH']}",
        "TMPDIR": str(tmp_base),
        "FAKE_MKTEMP_ARGS": str(args_log),
        "FAKE_MKTEMP_OUT": str(fake_out),
    }
    result = subprocess.run(
        ["bash", str(REPO / relative_path)],
        cwd=workdir,
        env=env,
        capture_output=True,
        text=True,
        timeout=60,
    )
    assert result.returncode != 0, (
        f"{relative_path} should fail when mktemp mode={mktemp_mode}:\n"
        f"{result.stdout}\n{result.stderr}"
    )
    assert args_log.exists(), f"{relative_path} did not invoke mktemp"
    args = args_log.read_text(encoding="utf-8").splitlines()
    assert args == ["-d", f"{tmp_base_phys}/{prefix}XXXXXX"], args
    expected_err = (
        "[ERROR] mktemp -d 失败，中止测试"
        if mktemp_mode == "fail_empty"
        else "[ERROR] mktemp -d 返回了非预期路径:"
    )
    assert expected_err in result.stderr, f"unexpected stderr:\n{result.stderr}"
    assert [p.name for p in workdir.iterdir()] == ["canary.txt"]
    assert canary.read_text(encoding="utf-8") == "keep"
    if mktemp_mode == "return_traversal":
        assert (tmp_path / "victim" / "canary.txt").read_text(encoding="utf-8") == "keep"


@pytest.mark.parametrize("relative_path", SHELL_SUITES)
@pytest.mark.parametrize("tmpdir_case", ["unset", "empty", "root", "trailing_slash"])
def test_shell_suites_normalize_tmpdir(tmp_path, relative_path, tmpdir_case):
    prefix = _SUITE_PREFIX[relative_path]
    stub_bin = tmp_path / "stub_bin"
    stub_bin.mkdir()
    args_log = tmp_path / "mktemp.args"
    mktemp_stub = stub_bin / "mktemp"
    mktemp_stub.write_text(
        '#!/bin/sh\nprintf \'%s\\n\' "$@" > "$FAKE_MKTEMP_ARGS"\nexit 1\n',
        encoding="utf-8",
    )
    mktemp_stub.chmod(0o755)

    env = {
        **os.environ,
        "PATH": f"{stub_bin}:{os.environ['PATH']}",
        "FAKE_MKTEMP_ARGS": str(args_log),
    }
    if tmpdir_case == "unset":
        env.pop("TMPDIR", None)
        expected_base = Path("/tmp").resolve()
    elif tmpdir_case == "empty":
        env["TMPDIR"] = ""
        expected_base = Path("/tmp").resolve()
    elif tmpdir_case == "root":
        env["TMPDIR"] = "/"
        expected_base = Path("/tmp").resolve()
    else:
        custom = tmp_path / "custom"
        custom.mkdir()
        env["TMPDIR"] = f"{custom}/"
        expected_base = custom.resolve()

    result = subprocess.run(
        ["bash", str(REPO / relative_path)],
        cwd=tmp_path,
        env=env,
        capture_output=True,
        text=True,
        timeout=60,
    )
    assert result.returncode != 0
    assert "[ERROR] mktemp -d 失败，中止测试" in result.stderr, result.stderr
    expected_prefix = f"{str(expected_base).rstrip('/')}/{prefix}XXXXXX"
    assert args_log.read_text(encoding="utf-8").splitlines() == ["-d", expected_prefix]
