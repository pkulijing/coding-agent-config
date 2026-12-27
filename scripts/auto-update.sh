#!/usr/bin/env bash
# coding-agent-config 自动同步脚本
#
# 唯一触发方是 OS 调度器 (macOS launchd / Linux systemd timer),登录跑 + 每小时跑。
# 全程静默,信息走日志;30min 节流($AGENT_HOME/.auto-update-last-run)防重复。
# 详细设计见仓库 docs/16-自动同步全局配置/PLAN.md。

set -uo pipefail

# ---------- 自定位仓库根 ----------
# 脚本本体在 <repo>/scripts/auto-update.sh，可经 ~/.coding-agent/scripts/ 目录软链访问。
# 解析自身真实路径(macOS 的 readlink 不支持 -f,手动循环解软链)。
SELF="${BASH_SOURCE[0]}"
while [ -L "$SELF" ]; do
    LINK="$(readlink "$SELF")"
    case "$LINK" in
        /*) SELF="$LINK" ;;
        *)  SELF="$(cd "$(dirname "$SELF")" && pwd)/$LINK" ;;
    esac
done
SCRIPT_DIR="$(cd "$(dirname "$SELF")" && pwd -P)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd -P)"

# ---------- 常量 ----------
# 共享日志与节流状态不依赖任一 Agent 是否安装。
AGENT_HOME="${AGENT_HOME:-$HOME/.coding-agent}"
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
THROTTLE_SEC=1800   # 30 分钟
LOG_DIR="$AGENT_HOME/logs"
LOG_FILE="$LOG_DIR/auto-update.log"
STAMP_FILE="$AGENT_HOME/.auto-update-last-run"
INFLIGHT_FILE="$AGENT_HOME/.auto-update-inflight"
mkdir -p "$LOG_DIR"

# ---------- 参数 ----------
FORCE_NOW=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --now)
            FORCE_NOW=1
            shift
            ;;
        *)
            echo "用法: $(basename "$0") [--now]" >&2
            exit 2
            ;;
    esac
done

# ---------- 日志辅助 ----------
ts() { date "+%Y-%m-%d %H:%M:%S"; }
log() {
    local msg="[$(ts)] $*"
    echo "$msg" >> "$LOG_FILE"
    [ "$FORCE_NOW" != "1" ] || echo "$msg"
}

# ---------- 跨进程互斥锁（兼容 macOS/Linux，无需 flock） ----------
LOCK_DIR="$AGENT_HOME/.auto-update.lock"
_lock_set_traps() {
    trap 'rm -rf "$LOCK_DIR"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
}
_lock_reclaim_stale() {
    local stale="${LOCK_DIR}.stale.$$"
    if mv "$LOCK_DIR" "$stale" 2>/dev/null; then
        rm -rf "$stale"
        if mkdir "$LOCK_DIR" 2>/dev/null; then
            echo "$$" > "$LOCK_DIR/pid"
            _lock_set_traps
            return 0
        fi
    fi
    return 1
}
acquire_lock() {
    if mkdir "$LOCK_DIR" 2>/dev/null; then
        echo "$$" > "$LOCK_DIR/pid"
        _lock_set_traps
        return 0
    fi
    local holder=""
    [ -f "$LOCK_DIR/pid" ] && holder="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
    case "$holder" in
        ''|*[!0-9]*)
            if find "$LOCK_DIR" -maxdepth 0 -mmin +5 2>/dev/null | grep -q .; then
                if _lock_reclaim_stale; then
                    log "warn: recovered stale lock without valid pid"
                    return 0
                fi
            fi
            log "skip: another auto-update holds lock ($LOCK_DIR)"
            return 1
            ;;
    esac
    if ! kill -0 "$holder" 2>/dev/null; then
        if _lock_reclaim_stale; then
            log "warn: recovered stale lock from dead pid $holder"
            return 0
        fi
    fi
    log "skip: another auto-update is running (pid $holder)"
    return 1
}

# ---------- 脏树检测（fail-closed：git status 失败也视为脏） ----------
is_repo_dirty() {
    local dir="$1" out
    if ! out="$(git -C "$dir" status --porcelain --untracked-files=normal 2>>"$LOG_FILE")" || [ -n "$out" ]; then
        return 0
    fi
    return 1
}

# ---------- 可选私有记忆仓独立同步 ----------
PRIVATE_UPDATED=0
PRIVATE_TRANSIENT_SKIP=0
sync_private_repo() {
    local link="$AGENT_HOME/private-repo" priv_dir priv_branch priv_default priv_local priv_remote
    [ -L "$link" ] || [ -d "$link" ] || return 0

    priv_dir="$(cd "$link" 2>/dev/null && pwd -P || true)"
    if [ -z "$priv_dir" ] || [ ! -d "$priv_dir/.git" ]; then
        log "skip (private): not a git repo"
        return 0
    fi

    priv_branch="$(git -C "$priv_dir" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")"
    priv_default="$(git -C "$priv_dir" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true)"
    if [ -n "$priv_default" ]; then
        if [ "$priv_branch" != "$priv_default" ]; then
            log "skip (private): not on default branch (current: $priv_branch, default: $priv_default)"
            return 0
        fi
    elif [ "$priv_branch" != "main" ] && [ "$priv_branch" != "master" ]; then
        log "skip (private): not on default branch (current: $priv_branch)"
        return 0
    fi

    if is_repo_dirty "$priv_dir"; then
        log "skip (private): dirty working tree (run: cd $priv_dir && git status)"
        return 0
    fi

    if ! git -C "$priv_dir" remote get-url origin >/dev/null 2>&1; then
        log "skip (private): no origin remote configured"
        return 0
    fi

    if ! git -C "$priv_dir" fetch --quiet origin "$priv_branch" 2>>"$LOG_FILE"; then
        log "skip (private): git fetch failed (network?)"
        PRIVATE_TRANSIENT_SKIP=1
        return 0
    fi

    if ! priv_local="$(git -C "$priv_dir" rev-parse --verify HEAD 2>>"$LOG_FILE")" || [ -z "$priv_local" ]; then
        log "skip (private): cannot resolve HEAD"
        PRIVATE_TRANSIENT_SKIP=1
        return 0
    fi
    if ! priv_remote="$(git -C "$priv_dir" rev-parse --verify "origin/$priv_branch" 2>>"$LOG_FILE")" || [ -z "$priv_remote" ]; then
        log "skip (private): remote ref origin/$priv_branch not found"
        PRIVATE_TRANSIENT_SKIP=1
        return 0
    fi
    if [ "$priv_local" = "$priv_remote" ]; then
        return 0
    fi

    if ! git -C "$priv_dir" merge-base --is-ancestor "$priv_local" "$priv_remote"; then
        log "skip (private): non-fast-forward (local has unpushed commits?)"
        return 0
    fi

    # 在实际 pull 前就落 INFLIGHT_FILE，防止 pull 完成到 run_install_and_finish 之间被强杀导致漏跑 install.sh。
    [ -f "$INFLIGHT_FILE" ] || echo "$NOW" > "$INFLIGHT_FILE"
    if ! git -C "$priv_dir" pull --ff-only --quiet origin "$priv_branch" >>"$LOG_FILE" 2>&1; then
        log "error (private): git pull failed"
        PRIVATE_TRANSIENT_SKIP=1
        return 0
    fi

    PRIVATE_UPDATED=1
    local priv_after
    priv_after="$(git -C "$priv_dir" rev-parse --verify HEAD 2>/dev/null || echo "$priv_remote")"
    log "private: updated to ${priv_after:0:7}"
}

# ---------- 跑 install.sh 并收尾 ----------
# 两条路径共用:① 正常 pull 之后;② 上次死在 install.sh 里、本次补跑(见下方
# FORCE_INSTALL)。install.sh 本身幂等,重复跑无副作用。本函数不返回,直接收尾退出。
run_install_and_finish() {
    log "running install.sh"
    # 只在标记不存在时写时间戳。补跑路径下标记本就还在,要保留的是**最初**那次
    # 失败的时间 —— 「已经坏了多久」正是本轮要恢复的信号(上次故障静默了四天),
    # 每次补跑都覆写成当前时间等于把它抹掉,日志会永远显示「上次坏在一小时前」。
    [ -f "$INFLIGHT_FILE" ] || echo "$NOW" > "$INFLIGHT_FILE"
    # stdout 通常被 launchd/systemd 捕获进同一份日志,这里再 tee 一份保证独立可读
    bash "$REPO_DIR/install.sh" 2>&1 | tee -a "$LOG_FILE"

    # 紧跟 pipeline 取 PIPESTATUS,中间不能插任何命令(包括 `local` 声明,
    # 它自身会把 PIPESTATUS 重置成 (0))。
    INSTALL_EXIT="${PIPESTATUS[0]:-$?}"
    if [ "$INSTALL_EXIT" -ne 0 ]; then
        # 标记**故意不清**:非零退出与被硬杀留下的是同一个洞 —— 两种情形下 pull
        # 都已成功、部署都没做完,而下次运行会因 LOCAL == REMOTE 走「已是最新」
        # 直接退出。留住标记才能触发补跑,否则机器永久停在半截部署,且日志从下次
        # 起转绿,要等上游出现新提交才被顺带修好。
        log "error: install.sh exited $INSTALL_EXIT"
        exit 0
    fi
    # 只有真正成功才清标记
    rm -f "$INFLIGHT_FILE"

    AFTER_HASH="$(git rev-parse HEAD)"
    [ "$PRIVATE_TRANSIENT_SKIP" = "1" ] || echo "$NOW" > "$STAMP_FILE"
    log "ok: updated to ${AFTER_HASH:0:7}"
    exit 0
}

# ---------- 安全检查 ----------
if [ ! -d "$REPO_DIR/.git" ]; then
    log "skip: $REPO_DIR is not a git repo"
    exit 0
fi

cd "$REPO_DIR"

if ! acquire_lock; then
    [ "$FORCE_NOW" = "1" ] && exit 1
    exit 0
fi

# 节流（--now 跳过节流立即同步）
NOW="$(date +%s)"
if [ "$FORCE_NOW" != "1" ] && [ -f "$STAMP_FILE" ]; then
    LAST="$(cat "$STAMP_FILE" 2>/dev/null || echo 0)"
    DIFF=$((NOW - LAST))
    if [ "$DIFF" -lt "$THROTTLE_SEC" ]; then
        exit 0
    fi
fi

# 必须在 master 分支(避免在临时分支意外 pull)
BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")"
if [ "$BRANCH" != "master" ]; then
    log "skip: not on master (current: $BRANCH)"
    exit 0
fi

# dirty working tree（含未跟踪文件与 git status 报错，fail-closed）→ 跳过
if is_repo_dirty "$REPO_DIR"; then
    log "skip: dirty working tree (run: cd $REPO_DIR && git status)"
    exit 0
fi

# 必须有 origin remote
if ! git remote get-url origin >/dev/null 2>&1; then
    log "skip: no origin remote configured"
    exit 0
fi

# fetch
if ! git fetch --quiet origin master 2>>"$LOG_FILE"; then
    log "skip: git fetch failed (network?)"
    exit 0
fi

LOCAL="$(git rev-parse HEAD)"
REMOTE="$(git rev-parse origin/master)"

# ---------- 上次运行是否中途暴毙 ----------
# install.sh 跑之前落一个 in-flight 标记,**只有它成功完成才清除**。于是两种失败
# ——被硬杀、以及干净地非零退出——都会把标记留在原地,下一次运行既能把这件事说
# 出来,也能据此补跑。二者留下的是同一个洞,不该区别对待。
# 不用 trap:SIGKILL 下 trap 根本不执行,而这里要防的恰恰是被强杀
# (曾真实发生:调度器重注册 unload 掉自己所在的 job,整条链被连锅端,
#  全程零输出,潜伏两个月才被发现。详见 docs/58-调度器自杀式重注册/)。
#
# 标记还兼作**补跑闸**:上次死在 install.sh 里时,pull 往往已经成功了,于是本次
# 走「已是最新」分支直接退出 —— 部署就永远停在半截,直到下次有新提交才被顺带
# 修好。故发现残留标记时置 FORCE_INSTALL,让「已是最新」那条路也补跑一次
# install.sh(它本身幂等)。
#
# **位置刻意压到这里**(所有 skip 分支之后、真正要动手之前):放在开头的话,
# 「检测到标记 → 清掉 → 却因工作树脏 / fetch 失败而 bail」会把补跑机会静默丢掉,
# 而标记恰恰是为了根除这类静默失败。压到这里,任何提前退出都让标记原样留存,
# 阻塞一解除就自动补上。
FORCE_INSTALL=0
if [ -f "$INFLIGHT_FILE" ]; then
    PREV="$(cat "$INFLIGHT_FILE" 2>/dev/null || echo 0)"
    PREV_HUMAN="$(date -r "$PREV" "+%Y-%m-%d %H:%M:%S" 2>/dev/null \
        || date -d "@$PREV" "+%Y-%m-%d %H:%M:%S" 2>/dev/null \
        || echo "$PREV")"
    # ${} 定界不可省:$var 紧贴全角字符时,bash 会把该字符的首字节吃进变量名,
    # 配合本脚本的 set -u 就是「报告崩溃的那一行自己崩掉」。
    # 实测 bash 3.2:UTF-8 locale 下裸写 $PREV_HUMAN 报 unbound variable。
    log "warn: 上次的 install.sh 未成功完成（被中断或非零退出，${PREV_HUMAN}），本次补跑"
    FORCE_INSTALL=1
fi

# 已经最新。若上次 install.sh 中断(FORCE_INSTALL)或私有仓有更新(PRIVATE_UPDATED)，仍跑 install.sh。
if [ "$LOCAL" = "$REMOTE" ]; then
    sync_private_repo
    if [ "$FORCE_INSTALL" != "1" ] && [ "$PRIVATE_UPDATED" != "1" ]; then
        [ "$PRIVATE_TRANSIENT_SKIP" = "1" ] || echo "$NOW" > "$STAMP_FILE"
        log "ok: already up to date @ ${LOCAL:0:7}"
        exit 0
    fi
    run_install_and_finish
fi

# 必须能 fast-forward(LOCAL 是 REMOTE 的祖先)
if ! git merge-base --is-ancestor "$LOCAL" "$REMOTE"; then
    log "skip: non-fast-forward (local has unpushed commits?)"
    exit 0
fi

# untracked 撞名预检:fast-forward 会新建 REMOTE 相对 LOCAL 的新增文件,
# 若这些路径本地已存在为 untracked 文件,git pull 会 abort。预检识别 → 跳过。
COLLISIONS=""
while IFS= read -r f; do
    [ -n "$f" ] || continue
    if [ -e "$REPO_DIR/$f" ]; then
        COLLISIONS="${COLLISIONS:+$COLLISIONS, }$f"
    fi
done < <(git diff --name-only --diff-filter=A "$LOCAL" "$REMOTE")

if [ -n "$COLLISIONS" ]; then
    log "skip: untracked files would be overwritten: $COLLISIONS"
    exit 0
fi

# pull + 同步私有仓 + install（在 pull 前先落 INFLIGHT_FILE，防止 sync_private_repo 网络阻塞期间被强杀漏装）
[ -f "$INFLIGHT_FILE" ] || echo "$NOW" > "$INFLIGHT_FILE"
log "pulling: ${LOCAL:0:7} → ${REMOTE:0:7}"
if ! git pull --ff-only --quiet origin master >>"$LOG_FILE" 2>&1; then
    log "error: git pull failed"
    exit 0
fi

sync_private_repo
run_install_and_finish
