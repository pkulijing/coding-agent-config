#!/usr/bin/env bash
# install.sh 中 unlink_legacy_dir 的沙盘测试。
#
# 为什么值得单独测：这个函数会 rm 掉 <agent_home>/rules，判据写错的两种后果都很贵——
#   漏删 → 老机器上旧软链还在，八份领域文档继续被 CC 当作用户级 memory 全文常驻，
#          本轮收益归零，而且命令全绿、无人察觉；
#   误删 → 删掉用户自建的真实 rules 目录。
# 按 playbooks/shell.md 的沙盘三要件写：副作用全落 mktemp 临时目录、每个用例现造环境、
# 断言取证于真实文件系统状态而非日志字符串。
#
# 跑法：bash tests/test_unlink_legacy.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# 只取函数定义，不跑安装主流程
# shellcheck source=/dev/null
CCG_INSTALL_LIB_ONLY=1 source "${REPO_ROOT}/install.sh"
# install.sh 顶部的 set -euo pipefail 会传染进本脚本，两个都要关：
#   -e：断言失败要能继续往下统计；
#   -u：被测函数的入参个数一旦对不上，set -u 会让 bash 直接退出**整个测试脚本**——
#       表现为零输出 + 退出码 1，比一条 FAIL 难读得多（本轮改函数签名时就先撞了一次）。
set +eu

PASS=0
FAIL=0

ok() {
    PASS=$((PASS + 1))
    printf '  \033[0;32mPASS\033[0m  %s\n' "$1"
}
ng() {
    FAIL=$((FAIL + 1))
    printf '  \033[0;31mFAIL\033[0m  %s\n' "$1"
}
check() { # check <条件求值结果 0/1> <用例描述>
    if [ "$1" = "1" ]; then ok "$2"; else ng "$2"; fi
}

TMP_BASE="${TMPDIR:-/tmp}"
TMP_BASE="${TMP_BASE%/}"
[ -n "${TMP_BASE}" ] || TMP_BASE="/tmp"
[ -d "${TMP_BASE}" ] || {
    echo "[ERROR] 临时目录根不存在: ${TMP_BASE}" >&2
    exit 1
}
TMP_BASE_PHYS="$(cd "${TMP_BASE}" && pwd -P)" || {
    echo "[ERROR] 无法解析临时目录根物理路径: ${TMP_BASE}" >&2
    exit 1
}
TMP_BASE_PHYS="${TMP_BASE_PHYS%/}"
[ -n "${TMP_BASE_PHYS}" ] || TMP_BASE_PHYS="/"
TMP_PREFIX="${TMP_BASE_PHYS%/}/ccg-unlink-legacy."
REPO_ROOT_PHYS="$(cd "${REPO_ROOT}" && pwd -P)" || {
    echo "[ERROR] 无法解析仓库根目录物理路径: ${REPO_ROOT}" >&2
    exit 1
}
HOME_PHYS=""
if [ -n "${HOME:-}" ] && [ -d "${HOME}" ]; then
    HOME_PHYS="$(cd "${HOME}" 2>/dev/null && pwd -P || true)"
fi
S=""

is_safe_sandbox_dir() {
    local target="$1" suffix
    [ -n "${target}" ] || return 1
    [ ! -L "${target}" ] || return 1
    [ -d "${target}" ] || return 1
    case "${target}" in
        "${TMP_PREFIX}"*) ;;
        *) return 1 ;;
    esac
    suffix="${target#"${TMP_PREFIX}"}"
    [ -n "${suffix}" ] || return 1
    case "${suffix}" in
        */*) return 1 ;;
    esac
    [ "${target}" != "/" ] || return 1
    [ "${target}" != "${TMP_BASE_PHYS}" ] || return 1
    [ "${target}" != "${REPO_ROOT_PHYS}" ] || return 1
    if [ -n "${HOME:-}" ]; then
        [ "${target}" != "${HOME}" ] || return 1
    fi
    if [ -n "${HOME_PHYS}" ]; then
        [ "${target}" != "${HOME_PHYS}" ] || return 1
    fi
    return 0
}

cleanup_sandbox() {
    local target="${1:-$S}"
    if is_safe_sandbox_dir "${target}"; then
        rm -rf "${target}"
    fi
    if [ "${target}" = "${S}" ]; then
        S=""
    fi
}
trap 'cleanup_sandbox' EXIT

# 每个用例现造一个沙盘：<sandbox>/repo 扮演本仓 checkout、<sandbox>/home 扮演 agent home。
# repo 里放上仓库标志文件，因为 unlink_legacy_dir 靠它们认亲（判断软链是否指向某个
# claude-code-global checkout），而不是比对某一个写死的路径——机器上可能有多个 checkout
# （主工作树 + 若干 worktree），旧软链指向哪一个都要认得出来。
new_sandbox() {
    local d_raw d
    cleanup_sandbox
    d_raw="$(mktemp -d "${TMP_PREFIX}XXXXXX")" || {
        echo "[ERROR] mktemp -d 失败，中止测试" >&2
        exit 1
    }
    if ! is_safe_sandbox_dir "${d_raw}"; then
        echo "[ERROR] mktemp -d 返回了非预期路径: ${d_raw}" >&2
        exit 1
    fi
    d="$(cd "${d_raw}" && pwd -P)" || {
        echo "[ERROR] 无法解析临时目录物理路径: ${d_raw}" >&2
        exit 1
    }
    if ! is_safe_sandbox_dir "${d}"; then
        echo "[ERROR] 临时目录未通过安全校验: ${d}" >&2
        exit 1
    fi
    S="${d}"
    mkdir -p "${d}/repo" "${d}/home" || exit 1
    : >"${d}/repo/GLOBAL_AGENTS.md" || exit 1
    : >"${d}/repo/install.sh" || exit 1
}

echo "== unlink_legacy_dir 沙盘测试 =="

# ---- 用例 1：指向本仓 rules 的软链（目标仍存在）→ 应删除 ----
new_sandbox
mkdir -p "${S}/repo/rules"
ln -s "${S}/repo/rules" "${S}/home/rules"
unlink_legacy_dir "${S}/home/rules" >/dev/null 2>&1
if [ ! -L "${S}/home/rules" ] && [ ! -e "${S}/home/rules" ]; then R=1; else R=0; fi
check "$R" "用例 1：指向本仓 rules 的软链被删除"
# 软链被删，但被指向的真实目录必须完好（rm 不能穿透软链）
if [ -d "${S}/repo/rules" ]; then R=1; else R=0; fi
check "$R" "用例 1b：被指向的真实目录未受牵连"
cleanup_sandbox

# ---- 用例 2：用户自建的真实目录 → 必须原样保留 ----
new_sandbox
mkdir -p "${S}/home/rules"
echo "my own rule" >"${S}/home/rules/mine.md"
unlink_legacy_dir "${S}/home/rules" >/dev/null 2>&1
if [ -f "${S}/home/rules/mine.md" ]; then R=1; else R=0; fi
check "$R" "用例 2：用户自建的真实目录及其内容保留"
cleanup_sandbox

# ---- 用例 3：指向别处的软链 → 必须原样保留 ----
new_sandbox
mkdir -p "${S}/other"
ln -s "${S}/other" "${S}/home/rules"
unlink_legacy_dir "${S}/home/rules" >/dev/null 2>&1
if [ -L "${S}/home/rules" ] && [ "$(readlink "${S}/home/rules")" = "${S}/other" ]; then R=1; else R=0; fi
check "$R" "用例 3：指向别处的软链保留且目标不变"
cleanup_sandbox

# ---- 用例 4：路径不存在 → no-op 且退出码 0 ----
new_sandbox
unlink_legacy_dir "${S}/home/rules" >/dev/null 2>&1
RC=$?
if [ "$RC" = "0" ] && [ ! -e "${S}/home/rules" ]; then R=1; else R=0; fi
check "$R" "用例 4：路径不存在时 no-op 且退出码 0"
cleanup_sandbox

# ---- 用例 5：断链 → 应删除 ----
# 这是升级路径上的真实形态：git mv rules playbooks 之后，老机器上的旧软链就是断的。
# [ -L ] / readlink 在断链上仍然工作，而 [ -e ] / readlink -f 不然——写错就静默漏删。
new_sandbox
mkdir -p "${S}/repo/rules"
ln -s "${S}/repo/rules" "${S}/home/rules"
mv "${S}/repo/rules" "${S}/repo/playbooks" # 模拟 git mv，旧软链就此断掉
if [ -e "${S}/home/rules" ]; then
    ng "用例 5 前置：软链应已断掉，但 -e 仍为真，沙盘没造对"
else
    unlink_legacy_dir "${S}/home/rules" >/dev/null 2>&1
    if [ ! -L "${S}/home/rules" ]; then R=1; else R=0; fi
    check "$R" "用例 5：git mv 造成的断链被删除"
fi
cleanup_sandbox

# ---- 用例 6：软链指向「另一个 checkout」的 rules → 仍应删除 ----
# 真实场景：install 从 worktree 里跑，而旧软链指向主工作树。判据若比对当次 $REPO_DIR
# 的精确路径就会漏删——而漏删是静默的：命令全绿、八份文档继续常驻，没人会发现。
new_sandbox
mkdir -p "${S}/another-checkout/rules"
: >"${S}/another-checkout/GLOBAL_AGENTS.md"
: >"${S}/another-checkout/install.sh"
ln -s "${S}/another-checkout/rules" "${S}/home/rules"
unlink_legacy_dir "${S}/home/rules" >/dev/null 2>&1
if [ ! -L "${S}/home/rules" ]; then R=1; else R=0; fi
check "$R" "用例 6：指向另一个 checkout 的 rules 软链也被删除"
cleanup_sandbox

# ---- 用例 7：软链指向一个恰好叫 rules、但父目录不是本仓 checkout 的目录 → 必须保留 ----
new_sandbox
mkdir -p "${S}/someone-else/rules"
ln -s "${S}/someone-else/rules" "${S}/home/rules"
unlink_legacy_dir "${S}/home/rules" >/dev/null 2>&1
if [ -L "${S}/home/rules" ]; then R=1; else R=0; fi
check "$R" "用例 7：父目录无本仓标志文件时不认亲、不删"
cleanup_sandbox

# ---- 用例 8：相对路径软链 → 一律不碰 ----
# 认亲用的 [ -f "${parent}/GLOBAL_AGENTS.md" ] 在 parent 为相对路径时相对 CWD 解析，
# 而 install.sh 通常恰恰是从某个 cc-global checkout 根跑起来的——那两个标志文件就在 CWD 下，
# 于是一个内容毫不相干的相对软链会被误判成自家的而删掉。本仓自己建的软链一律是绝对路径，
# 故直接拒掉相对路径，不做花哨的解析。
new_sandbox
mkdir -p "${S}/home/elsewhere/rules" # 软链真正指向的地方：与本仓毫不相干
mkdir -p "${S}/repo/elsewhere"       # 陷阱：CWD 下同名目录，且带标志文件
: >"${S}/repo/elsewhere/GLOBAL_AGENTS.md"
: >"${S}/repo/elsewhere/install.sh"
ln -s "elsewhere/rules" "${S}/home/rules" # 相对软链
(
    cd "${S}/repo" || exit 1 # 模拟从 checkout 根跑 install.sh
    unlink_legacy_dir "${S}/home/rules" >/dev/null 2>&1
)
if [ -L "${S}/home/rules" ]; then R=1; else R=0; fi
check "$R" "用例 8：相对路径软链不碰（认亲只认绝对路径）"
cleanup_sandbox

# ---- 用例 9：泛化后的第二参数——skill 目录改名留下的断链 → 应删除 ----
# round 54 把 routine-docs 改名成 routine-dev，老机器上 <agent_home>/skills/routine-docs
# 就成了断链。与 rules 那次是同一类病，故把函数的目标路径参数化而非另写一个。
new_sandbox
mkdir -p "${S}/repo/skills/routine-docs" "${S}/home/skills"
ln -s "${S}/repo/skills/routine-docs" "${S}/home/skills/routine-docs"
mv "${S}/repo/skills/routine-docs" "${S}/repo/skills/routine-dev" # 模拟 git mv
unlink_legacy_dir "${S}/home/skills/routine-docs" "skills/routine-docs" >/dev/null 2>&1
if [ ! -L "${S}/home/skills/routine-docs" ]; then R=1; else R=0; fi
check "$R" "用例 9：skill 改名留下的断链被删除"
cleanup_sandbox

# ---- 用例 10：目标末段与 rel 对不上 → 不碰。且要让 case 判据成为**唯一**防线 ----
# 造法要点：软链目标**自身**就是 checkout 根（带标志文件）。这样一旦 case 判据被破坏成
# 恒真，parent 截取会因后缀对不上而原样返回 target，标志文件检查随即通过、软链被误删。
# 反过来说，本用例是绿的就证明 case 那道判据真在起作用。
#
# ⚠️ 别把沙盘改成「目标在一个不带标志文件的目录下」——那样第二道防线会替 case 兜住，
# 本用例就退化成假绿：把 case 改成恒真它照样 PASS（本轮初版就是这么写的，reviewer 用
# 探针把 case 破坏后发现它纹丝不动才暴露出来）。
new_sandbox
mkdir -p "${S}/home/skills"
ln -s "${S}/repo" "${S}/home/skills/routine-docs" # 目标是 checkout 根本身，末段不是 skills/routine-docs
unlink_legacy_dir "${S}/home/skills/routine-docs" "skills/routine-docs" >/dev/null 2>&1
if [ -L "${S}/home/skills/routine-docs" ]; then R=1; else R=0; fi
check "$R" "用例 10：目标末段与 rel 不匹配时不删（case 判据是唯一防线）"
cleanup_sandbox

# ---- 用例 11：不传第二参数时仍按 rules 处理（向后兼容回归）----
# 上面 8 个用例全是不带第二参数调用的，本例只是把这条契约写成显式断言：
# 默认值一旦被改掉，rules 的清理会静默失效——正是这个函数最初要治的那种病。
new_sandbox
mkdir -p "${S}/repo/rules"
ln -s "${S}/repo/rules" "${S}/home/rules"
unlink_legacy_dir "${S}/home/rules" >/dev/null 2>&1
if [ ! -L "${S}/home/rules" ]; then R=1; else R=0; fi
check "$R" "用例 11：省略第二参数时默认仍清理 rules"
cleanup_sandbox

echo ""
echo "通过 ${PASS}，失败 ${FAIL}"
[ "$FAIL" = "0" ]
