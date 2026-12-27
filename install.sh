#!/usr/bin/env bash
set -euo pipefail

# 自动检测仓库物理根目录（解软链，避免经 ~/.coding-agent/global-repo/install.sh 调用时造出 ELOOP 自指软链）
_CCG_SELF="${BASH_SOURCE[0]}"
while [ -L "$_CCG_SELF" ]; do
    _CCG_LINK="$(readlink "$_CCG_SELF")"
    case "$_CCG_LINK" in
        /*) _CCG_SELF="$_CCG_LINK" ;;
        *)  _CCG_SELF="$(cd "$(dirname "$_CCG_SELF")" && pwd)/$_CCG_LINK" ;;
    esac
done
REPO_DIR="$(cd "$(dirname "$_CCG_SELF")" && pwd -P)"

# 颜色输出
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
success() { echo -e "${GREEN}[OK]${NC}   $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }

# Codex config.toml 的托管块由一对 marker 注释包裹，整块由 install.sh 重写。
TOML_MARKER_BEGIN="# >>> coding-agent-config managed >>>"
TOML_MARKER_END="# <<< coding-agent-config managed <<<"

# 从一个文件中提取 marker 块（含首尾 marker 行本身），输出到 stdout
# 用法: extract_toml_block <file>
extract_toml_block() {
    awk -v b="$TOML_MARKER_BEGIN" -v e="$TOML_MARKER_END" '
        $0 == b || $0 == "# >>> claude-code-global managed >>>" { inblk = 1 }
        inblk   { print }
        $0 == e || $0 == "# <<< claude-code-global managed <<<" { inblk = 0 }
    ' "$1"
}

# 合并基线 TOML 配置进本地 config.toml（非破坏性）
# 策略（与 merge_settings 等价，但 TOML 无 jq，改用 marker 块整体重写）：
#   - dst 不存在 → 整份复制基线（含 marker 块外的推荐策略）
#   - dst 存在且无 marker 块 → 末尾追加基线的 marker 块
#   - dst 存在且有旧 marker 块 → 用基线的块整体替换旧块
#   - 块内容与现有一致 → 跳过（不产生空备份）
# marker 块只含 [[hooks.*]] 数组表，可安全追加到任意 TOML 文件末尾；
# 用户在 marker 块外手写的内容（含 approval_policy / [projects] 等）一律保留。
# 用法: merge_toml <基线TOML> <目标TOML>
merge_toml() {
    local src="$1"
    local dst="$2"
    local name
    name="$(basename "$dst")"

    # 本地没有：整份复制
    if [ ! -f "$dst" ]; then
        cp "$src" "$dst"
        success "已创建 ${name}（从 $(basename "$src") 初始化）"
        return
    fi

    # 提取基线的 marker 块
    local block ts
    block="$(extract_toml_block "$src")"
    if [ -z "$block" ]; then
        if grep -qE "^# >>> (claude-code-global|coding-agent-config) managed >>>$" "$dst"; then
            ts="$(date +%Y%m%d-%H%M%S)"
            cp "$dst" "${dst}.bak.${ts}"
            local merged_file
            merged_file="$(mktemp "$(dirname "$dst")/.$(basename "$dst").tmp.XXXXXX")"
            awk -v b="$TOML_MARKER_BEGIN" -v e="$TOML_MARKER_END" '
                $0 == b || $0 == "# >>> claude-code-global managed >>>" { inblk = 1; next }
                inblk && ($0 == e || $0 == "# <<< claude-code-global managed <<<") { inblk = 0; next }
                inblk { next }
                { print }
            ' "$dst" > "$merged_file"
            mv "$merged_file" "$dst"
            success "已清理 ${name} 中的历史托管 marker 块（备份：${name}.bak.${ts}）"
        else
            info "已跳过 ${name}（基线无托管块）"
        fi
        return
    fi

    if grep -qE "^# >>> (claude-code-global|coding-agent-config) managed >>>$" "$dst"; then
        # 已有 marker 块：比较是否需要更新
        local current_block
        current_block="$(extract_toml_block "$dst")"
        if [ "$current_block" = "$block" ]; then
            info "已跳过 ${name}（marker 块已是最新）"
            return
        fi
        # 整体替换旧块：备份后用 awk 删旧块插新块
        ts="$(date +%Y%m%d-%H%M%S)"
        cp "$dst" "${dst}.bak.${ts}"
        local block_file merged_file
        block_file="$(mktemp "$(dirname "$dst")/.$(basename "$dst").block.XXXXXX")"
        merged_file="$(mktemp "$(dirname "$dst")/.$(basename "$dst").tmp.XXXXXX")"
        printf '%s\n' "$block" > "$block_file"
        awk -v b="$TOML_MARKER_BEGIN" -v e="$TOML_MARKER_END" -v nf="$block_file" '
            $0 == b || $0 == "# >>> claude-code-global managed >>>" {
                inblk = 1
                while ((getline line < nf) > 0) print line
                close(nf)
                next
            }
            inblk && ($0 == e || $0 == "# <<< claude-code-global managed <<<") { inblk = 0; next }
            inblk { next }
            { print }
        ' "$dst" > "$merged_file"
        mv "$merged_file" "$dst"
        rm -f "$block_file"
        success "已更新 ${name} 的 marker 块（备份：${name}.bak.${ts}）"
    else
        # 无 marker 块：末尾追加
        ts="$(date +%Y%m%d-%H%M%S)"
        cp "$dst" "${dst}.bak.${ts}"
        printf '\n%s\n' "$block" >> "$dst"
        success "已向 ${name} 追加 marker 块（备份：${name}.bak.${ts}）"
    fi
}

# 以 user-wins 语义把推荐的系统级 uv 配置 seed 到 ~/.config/uv/uv.toml
# 策略（与 scripts/user-config.sh 的 ccg_seed_user_config 一致：缺省才填、绝不覆盖）：
#   - 目标不存在 → 建父目录 + 整份复制基线
#   - 目标已存在 → 一律不碰（用户自管），仅打印一行提示
# 不做字段级 merge：uv.toml 的 python-preference 是标量键，
# 在用户已设同键时 marker-block 追加会触发 TOML 重复键错误，得不偿失。
# 用法: seed_uv_config <基线TOML>
seed_uv_config() {
    local src="$1"
    local dst="${XDG_CONFIG_HOME:-$HOME/.config}/uv/uv.toml"

    if [ ! -f "$src" ]; then
        warn "未找到 $(basename "$src")，跳过系统级 uv 配置 seed"
        return
    fi

    if [ -f "$dst" ]; then
        info "已跳过 ${dst}（已存在，用户自管）"
        info "  如需机器级 only-managed，可手动加：python-preference = \"only-managed\""
        return
    fi

    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
    success "已创建 ${dst}（从 $(basename "$src") 初始化系统级 uv 配置）"
}

# 创建一个符号链接，处理已存在的情况
# 用法: link_item <源路径> <目标路径>
link_item() {
    local src="$1"
    local dst="$2"
    local name
    name="$(basename "$dst")"

    if [ "$src" = "$dst" ]; then
        warn "跳过自指软链接：$dst"
        return
    fi

    if [ -L "$dst" ]; then
        local current_target
        current_target="$(readlink "$dst")"
        if [ "$current_target" = "$src" ]; then
            info "已跳过 ${name}（软链接已正确）"
            return
        else
            rm "$dst"
            ln -s "$src" "$dst"
            success "已更新 ${name}（旧链接指向 ${current_target}）"
        fi
    elif [ -e "$dst" ]; then
        mv "$dst" "${dst}.bak"
        ln -s "$src" "$dst"
        warn "已备份 ${name} → ${name}.bak，并创建软链接"
    else
        ln -s "$src" "$dst"
        success "已链接 $name"
    fi
}

# 改名后旧源码根可能已不存在；更新任何入口前，记录旧安装的成对身份链接。
# 不靠目录名或技能名认亲，避免误接管同名第三方内容。
CCG_MANAGED_ROOTS=""
ccg_is_managed_root() {
    [ -f "$1/GLOBAL_AGENTS.md" ] && [ -f "$1/install.sh" ] && return 0
    printf '%s\n' "$CCG_MANAGED_ROOTS" | grep -Fxq -- "$1"
}

ccg_discover_managed_roots() {
    local home root doc
    CCG_MANAGED_ROOTS="$REPO_DIR"
    for home in "$HOME/.codex" "${CODEX_HOME:-$HOME/.codex}" "$HOME/.claude" "$HOME/.coding-agent"; do
        [ -L "$home/global-repo" ] || continue
        root="$(readlink "$home/global-repo")"
        case "$root" in /*) ;; *) continue ;; esac
        for doc in "$home/AGENTS.md" "$home/CLAUDE.md" "$home/skills"; do
            [ -L "$doc" ] || continue
            case "$(readlink "$doc")" in
                "$root/GLOBAL_AGENTS.md"|"$root/skills")
                    CCG_MANAGED_ROOTS="$CCG_MANAGED_ROOTS
$root"
                    break ;;
            esac
        done
    done
}

# 旧版本曾逐文件部署 scripts/hooks、目录部署模板等；只修复已认亲的旧投影。
# 保留真实目录及第三方文件，已迁入口都转向中性稳定路径以承受源码目录改名。
ccg_repair_legacy_resources() {
    local home="$1" rel link target owner file
    for rel in scripts hooks templates playbooks global-repo; do
        link="$home/$rel"
        if [ -L "$link" ]; then
            target="$(readlink "$link")"
            case "$target" in /*) ;; *) continue ;; esac
            if [ "$rel" = global-repo ]; then owner="$target"; else owner="${target%/"$rel"}"; fi
            if [ "$rel" = hooks ] && [ ! -d "$REPO_DIR/hooks" ]; then
                if [ "$owner" != "$target" ] && { [ "$owner" = "$HOME/.coding-agent" ] || ccg_is_managed_root "$owner"; }; then
                    rm -f "$link"
                    info "已清理旧的 ${link}（hooks 已退役）"
                fi
            elif ccg_is_managed_root "$owner"; then
                link_item "$HOME/.coding-agent/$rel" "$link"
            fi
        elif [ -d "$link" ] && { [ "$rel" = scripts ] || [ "$rel" = hooks ]; }; then
            for file in "$link"/*; do
                [ -L "$file" ] || continue
                target="$(readlink "$file")"
                case "$target" in /*) ;; *) continue ;; esac
                owner="${target%/"$rel"/"$(basename "$file")"}"
                [ "$owner" != "$target" ] || continue
                if [ "$rel" = hooks ] && [ ! -d "$REPO_DIR/hooks" ]; then
                    if [ "$(basename "$file")" = "fix-after-edit.sh" ] &&
                       { [ "$owner" = "$HOME/.coding-agent" ] || ccg_is_managed_root "$owner"; }; then
                        rm -f "$file"
                        info "已清理旧的 ${file}（hooks 已退役）"
                    fi
                else
                    ccg_is_managed_root "$owner" || continue
                    link_item "$HOME/.coding-agent/$rel/$(basename "$file")" "$file"
                fi
            done
        fi
    done
}

# 清理本仓改名 / 迁移后留在 agent 端的旧软链。
# 用法: unlink_legacy_dir <链接路径> [软链目标相对仓库根的路径，默认 rules]
#
# 背景：本仓曾把 rules/ 软链到 <agent_home>/rules，而 rules 是 Claude Code 的**保留目录名**——
# 放进去的 .md 会被当作用户级 memory 全文注入每一个会话的系统提示（与「按需读」的设计意图正相反）。
# 改用中性目录名 playbooks/ 后，老机器上的旧软链必须清掉，否则那八份文档继续常驻、收益归零，
# 而且是静默的：install 全绿、日志漂亮，没人会发现。
# round 54 把 skills/routine-docs 改名为 skills/routine-dev，留下的是同一类断链，故把目标
# 路径参数化——改名这件事以后还会发生，第二次就不该再复制一遍函数。
#
# 认亲方式：软链目标形如 <某目录>/<rel>，且 <某目录> 带本仓标志文件。**不比对当次 $REPO_DIR
# 的精确路径**——一台机器上可能有多个 checkout（主工作树 + 若干 worktree），旧软链指向哪一个
# 都得认得出来；比对精确路径会在「从 worktree 跑 install」时漏删。
#
# 安全边界：非软链（用户自建的真实目录）不碰；目标末段不是 <rel> 的不碰；父目录不带本仓标志
# 文件的不碰。注意用 -L / readlink 而非 -e / readlink -f——目录改名后旧软链已是断链，后者
# 在断链上不工作，会造成静默漏删。
unlink_legacy_dir() {
    local link="$1"
    local rel="${2:-rules}"
    [ -L "$link" ] || return 0

    local target parent
    target="$(readlink "$link")"
    # 只认绝对路径：相对目标下面的认亲检查会相对 CWD 解析，而本脚本通常正是从某个
    # checkout 根跑起来的，标志文件就在手边，容易把不相干的相对软链误判成自家的。
    # 本仓建的软链一律是绝对路径，直接拒掉相对路径即可，不做花哨解析。
    case "$target" in
    /*/"$rel") ;;
    *) return 0 ;;
    esac
    parent="${target%/"$rel"}"
    ccg_is_managed_root "$parent" || return 0

    rm -f "$link"
    info "已清理旧的 ${link}（指向 ${rel}，已改名或迁移）"
}

# 共享资源只有一份；Agent 原生目录仅提供各自要求的发现入口。
deploy_shared() {
    local shared="$HOME/.coding-agent" name
    mkdir -p "$shared"
    for name in scripts templates playbooks skills hooks agents; do
        if [ -d "$REPO_DIR/$name" ]; then
            link_item "$REPO_DIR/$name" "$shared/$name"
        elif [ "$name" = hooks ]; then
            unlink_legacy_dir "$shared/$name" "$name"
        fi
    done
    if [ "$REPO_DIR" != "$shared/global-repo" ]; then
        link_item "$REPO_DIR" "$shared/global-repo"
    fi
}

# 退役或停止默认注册的技能：清理本仓软链且不再注册到各端发现入口。
RETIRED_SKILLS=(design devtree routine-dev routine-slim)
is_retired_skill() {
    local candidate="$1" retired_name
    for retired_name in "${RETIRED_SKILLS[@]}"; do
        [ "$candidate" = "$retired_name" ] && return 0
    done
    return 1
}

cleanup_retired_skills() {
    local dir="$1" retired_name retired target owner
    [ -d "$dir" ] || return 0
    for retired_name in "${RETIRED_SKILLS[@]}"; do
        retired="$dir/$retired_name"
        [ -L "$retired" ] || continue
        target="$(readlink "$retired" 2>/dev/null)" || continue
        case "$target" in
        /*/skills/"$retired_name") owner="${target%/skills/"$retired_name"}" ;;
        *) continue ;;
        esac
        if [ "$owner" = "$HOME/.coding-agent" ] || [ "$owner" = "$REPO_DIR" ] ||
           printf '%s\n' "$CCG_MANAGED_ROOTS" | grep -Fxq -- "$owner"; then
            rm -f "$retired"
            info "已清理退役技能：$retired"
        elif [ -d "$owner" ]; then
            local owner_phys
            owner_phys="$(cd "$owner" 2>/dev/null && pwd -P || true)"
            if [ -n "$owner_phys" ] && { [ "$owner_phys" = "$HOME/.coding-agent" ] || [ "$owner_phys" = "$REPO_DIR" ] ||
               printf '%s\n' "$CCG_MANAGED_ROOTS" | grep -Fxq -- "$owner_phys"; }; then
                rm -f "$retired"
                info "已清理退役技能：$retired"
            fi
        fi
    done
}

# 只移除能认出属于本仓的旧技能软链，不触碰第三方技能或真实目录。
deploy_skills() {
    local dst="$1" legacy="${2:-}" skill_dir skill_name priv_phys=""
    mkdir -p "$dst"
    cleanup_retired_skills "$dst"
    priv_phys="$(ccg_resolve_private_repo || true)"
    # 先清理失效或与公开仓同名的新增私有软链，确保“私有先行、公开后增同名”首轮即切到公开仓。
    cleanup_stale_private_skills "$dst" "$priv_phys"
    [ -z "$legacy" ] || cleanup_retired_skills "$legacy"
    if [ -n "$legacy" ]; then
        for skill_dir in "$legacy"/*; do
            [ -L "$skill_dir" ] || continue
            skill_name="$(basename "$skill_dir")"
            if is_retired_skill "$skill_name"; then
                continue
            fi
            unlink_legacy_dir "$skill_dir" "skills/$skill_name"
        done
    fi
    for skill_dir in "$REPO_DIR/skills"/*/; do
        [ -f "$skill_dir/SKILL.md" ] || continue
        skill_name="$(basename "$skill_dir")"
        if is_retired_skill "$skill_name"; then
            continue
        fi
        local existing="$dst/$skill_name"
        if [ -e "$existing" ] || [ -L "$existing" ]; then
            target="$(readlink "$existing" 2>/dev/null || true)"
            owner="${target%/skills/"$skill_name"}"
            if [ ! -L "$existing" ] || { [ "$target" != "$HOME/.coding-agent/skills/$skill_name" ] &&
               { [ "$owner" = "$target" ] || ! ccg_is_managed_root "$owner"; }; }; then
                warn "保留非本仓管理的同名技能：$existing"
                continue
            fi
        fi
        link_item "$HOME/.coding-agent/skills/$skill_name" "$dst/$skill_name"
    done
    deploy_private_skills "$dst" "$priv_phys"
}

# 可选私有记忆叠加仓：固定挂载于 ~/.coding-agent/private-repo（仅存放 skills/ 与 playbooks/）。
bind_private_repo() {
    local input="${1:-}" priv_phys shared_phys=""
    if [ -z "$input" ] || [ ! -d "$input" ]; then
        echo "[ERROR] --private 需要有效的已存在目录（收到: ${input:-<空>}）" >&2
        return 1
    fi
    priv_phys="$(cd "$input" 2>/dev/null && pwd -P)" || {
        echo "[ERROR] 无法解析私有仓物理路径：$input" >&2
        return 1
    }
    if [ "$priv_phys" = "$REPO_DIR" ]; then
        echo "[ERROR] 私有仓不能与公开仓为同一目录：$priv_phys" >&2
        return 1
    fi
    if ccg_is_linked_worktree "$priv_phys"; then
        echo "[ERROR] --private 不能指向 git linked worktree：$priv_phys" >&2
        return 1
    fi
    mkdir -p "$HOME/.coding-agent"
    shared_phys="$(cd "$HOME/.coding-agent" 2>/dev/null && pwd -P || true)"
    if [ -n "$shared_phys" ] && [ "$priv_phys" = "$shared_phys/private-repo" ]; then
        info "私有仓已直接位于 ${shared_phys}/private-repo，跳过自指软链"
        return 0
    fi
    link_item "$priv_phys" "$HOME/.coding-agent/private-repo"
}

detach_private_repo() {
    local link="$HOME/.coding-agent/private-repo"
    if [ -L "$link" ]; then
        rm -f "$link"
        info "已解绑私有记忆仓：$link"
    elif [ -e "$link" ]; then
        warn "保留非软链的私有仓路径：${link}（请手动移走）"
    else
        info "未挂载私有记忆仓，无需解绑"
    fi
}

ccg_resolve_private_repo() {
    local link="$HOME/.coding-agent/private-repo" priv_phys
    if [ -L "$link" ] && [ ! -d "$link" ]; then
        warn "私有记忆仓软链已失效：${link}（跳过私有技能部署并清理悬空软链）" >&2
        return 1
    fi
    [ -e "$link" ] || [ -L "$link" ] || return 1
    priv_phys="$(cd "$link" 2>/dev/null && pwd -P)" || return 1
    if ccg_is_linked_worktree "$priv_phys"; then
        warn "私有记忆仓不能是 linked worktree：${priv_phys}（跳过私有技能部署）" >&2
        return 1
    fi
    printf '%s\n' "$priv_phys"
}

is_private_skill_link() {
    local link_path="$1" skill_name="$2" priv_phys="${3:-}" target shared_phys=""
    target="$(readlink "$link_path" 2>/dev/null)" || return 1
    [ "$target" = "$HOME/.coding-agent/private-repo/skills/$skill_name" ] && return 0
    if [ -d "$HOME/.coding-agent" ]; then
        shared_phys="$(cd "$HOME/.coding-agent" 2>/dev/null && pwd -P || true)"
        [ -n "$shared_phys" ] && [ "$target" = "$shared_phys/private-repo/skills/$skill_name" ] && return 0
    fi
    [ -n "$priv_phys" ] && [ "$target" = "$priv_phys/skills/$skill_name" ] && return 0
    return 1
}

cleanup_stale_private_skills() {
    local dir="$1" priv_phys="${2:-}" link skill_name
    [ -d "$dir" ] || return 0
    for link in "$dir"/*; do
        [ -L "$link" ] || continue
        skill_name="$(basename "$link")"
        is_private_skill_link "$link" "$skill_name" "$priv_phys" || continue
        if [ -z "$priv_phys" ] || [ ! -f "$link/SKILL.md" ] ||
           [ -f "$REPO_DIR/skills/$skill_name/SKILL.md" ] || is_retired_skill "$skill_name"; then
            rm -f "$link"
            info "已清理失效的私有技能软链：$link"
        fi
    done
}

deploy_private_skills() {
    local dst="$1" priv_phys="${2-__UNSET__}" skill_dir skill_name existing
    if [ "$priv_phys" = "__UNSET__" ]; then
        priv_phys="$(ccg_resolve_private_repo || true)"
    fi
    cleanup_stale_private_skills "$dst" "$priv_phys"
    [ -n "$priv_phys" ] && [ -d "$priv_phys/skills" ] || return 0
    for skill_dir in "$priv_phys/skills"/*/; do
        [ -f "$skill_dir/SKILL.md" ] || continue
        skill_name="$(basename "$skill_dir")"
        if [ -f "$REPO_DIR/skills/$skill_name/SKILL.md" ] || is_retired_skill "$skill_name"; then
            warn "跳过与公开仓同名（或已退役）的私有技能：$skill_name"
            continue
        fi
        existing="$dst/$skill_name"
        if [ -e "$existing" ] || [ -L "$existing" ]; then
            if ! is_private_skill_link "$existing" "$skill_name" "$priv_phys"; then
                warn "保留非本仓管理的同名技能：$existing"
                continue
            fi
        fi
        link_item "$HOME/.coding-agent/private-repo/skills/$skill_name" "$dst/$skill_name"
    done
}

# 全局与项目规则相加可能超过 Codex 默认读取上限；仅补缺，用户值优先。
seed_codex_doc_budget() {
    local dst="$1" tmp
    grep -qE '^[[:space:]]*project_doc_max_bytes[[:space:]]*=' "$dst" && return 0
    tmp="$(mktemp "$(dirname "$dst")/.$(basename "$dst").tmp.XXXXXX")"
    printf 'project_doc_max_bytes = 65536\n' > "$tmp"
    cat "$dst" >> "$tmp"
    cp "$dst" "${dst}.bak.$(date +%Y%m%d-%H%M%S).doc-budget"
    mv "$tmp" "$dst"
}

# 旧 JSON 与 inline TOML 会叠加加载；仅清理可确认属于本仓的旧定义。
# 无标记的旧 TOML 只认历史基线的完整字段集合，其他用户表原样保留。
migrate_legacy_codex_hooks() {
    local agent_home="$1" dst tmp ts
    dst="$agent_home/hooks.json"
    if [ -f "$dst" ]; then
        if ! command -v jq >/dev/null 2>&1; then
            echo "[ERROR] 迁移旧 hooks.json 需要 jq，请安装后重试" >&2
            return 1
        fi
        tmp="$(mktemp "$(dirname "$dst")/.hooks.tmp.XXXXXX")"
        # Apple /usr/bin/jq 1.6 对语法错误 JSON 会打印报错却返回 0；先用 --slurpfile 校验语法。
        if ! jq -n --slurpfile _ "$dst" 'empty' >/dev/null || ! jq '
            if .hooks.PostToolUse then
                .hooks.PostToolUse |= (
                    map(. as $old | .hooks |= map(select(((.command // "") |
                        test("# *@(claude-code-global|coding-agent-config):fix-after-edit([[:space:]]|$)")) | not))
                        | if (.hooks | length) == 0 and ($old.hooks | length) > 0 then empty else . end)
                )
            else . end
        ' "$dst" > "$tmp"; then
            rm -f "$tmp"
            return 1
        fi
        if [ "$(jq -c . "$dst")" != "$(jq -c . "$tmp")" ]; then
            ts="$(date +%Y%m%d-%H%M%S)"
            cp "$dst" "${dst}.bak.${ts}"
            mv "$tmp" "$dst"
            success "已迁移旧 hooks.json 中的本仓 hook（备份：hooks.json.bak.${ts}）"
        else
            rm -f "$tmp"
        fi
    fi

    dst="$agent_home/config.toml"
    [ -f "$dst" ] || return 0
    tmp="$(mktemp "$(dirname "$dst")/.config.tmp.XXXXXX")"
    awk -v home="$HOME" -v agent="$agent_home" '
        function flush() {
            if (!(group && matcher == 1 && command == 1 && timeout == 1 && !other)) printf "%s", block
            block = ""; group = 0; matcher = 0; command = 0; timeout = 0; other = 0
        }
        /^# >>> (claude-code-global|coding-agent-config) managed >>>$/ {
            flush(); managed = 1; print; next
        }
        managed {
            print
            if ($0 ~ /^# <<< (claude-code-global|coding-agent-config) managed <<<$/) managed = 0
            next
        }
        /^[[:space:]]*\[/ {
            # 子表仍属于当前 group；含自定义子表的旧父表不能单独删除。
            if ($0 ~ /^[[:space:]]*\[\[?hooks\.PostToolUse\./) other = 1
            flush()
            if ($0 ~ /^\[\[hooks\.PostToolUse\]\][[:space:]]*$/) {
                group = 1; block = $0 "\n"; next
            }
        }
        group {
            block = block $0 "\n"
            line = $0
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
            if (line == "" || line ~ /^#/) next
            if (line ~ /^matcher[[:space:]]*=[[:space:]]*"Edit\|MultiEdit\|Write"$/) matcher++
            else if (line ~ /^timeout[[:space:]]*=[[:space:]]*30$/) timeout++
            else {
                sub(/^command[[:space:]]*=[[:space:]]*/, "", line)
                if (line == "\"bash $HOME/.codex/hooks/fix-after-edit.sh\"" ||
                    line == "\"bash " home "/.codex/hooks/fix-after-edit.sh\"" ||
                    line == "\"bash " agent "/hooks/fix-after-edit.sh\"") command++
                else other = 1
            }
            next
        }
        { print }
        END { flush() }
    ' "$dst" > "$tmp"
    if ! cmp -s "$dst" "$tmp"; then
        ts="$(date +%Y%m%d-%H%M%S)"
        cp "$dst" "${dst}.bak.${ts}.legacy-hooks"
        mv "$tmp" "$dst"
        success "已清理 config.toml 中的旧式本仓 hook（已备份）"
    else
        rm -f "$tmp"
    fi
}

deploy_codex() {
    local agent_home="${CODEX_HOME:-$HOME/.codex}"
    mkdir -p "$agent_home"
    link_item "$REPO_DIR/GLOBAL_AGENTS.md" "$agent_home/AGENTS.md"
    deploy_skills "$HOME/.agents/skills" "$agent_home/skills"
    unlink_legacy_dir "$agent_home/rules"
    migrate_legacy_codex_hooks "$agent_home"
    merge_toml "$REPO_DIR/codex.config.base.toml" "$agent_home/config.toml"
    seed_codex_doc_budget "$agent_home/config.toml"
}

cleanup_managed_skill_links() {
    local dir="$1" link target skill_name owner
    [ -d "$dir" ] || return 0
    for link in "$dir"/*; do
        [ -L "$link" ] || continue
        skill_name="$(basename "$link")"
        target="$(readlink "$link" 2>/dev/null)" || continue
        case "$target" in
        /*/skills/"$skill_name")
            owner="${target%/skills/"$skill_name"}"
            if [ "$owner" = "$HOME/.coding-agent" ] || ccg_is_managed_root "$owner"; then
                rm -f "$link"
                info "已清理退役端技能软链：$link"
            fi
            ;;
        esac
    done
}

# 清理已退役 CC 的 ~/.claude/settings.json 中残留的本仓托管 fix-after-edit hook；不创建文件、不碰用户规则。
cleanup_legacy_claude_hooks() {
    local dst="$1/settings.json" tmp ts
    [ -f "$dst" ] || return 0
    if ! command -v jq >/dev/null 2>&1; then
        warn "未找到 jq，跳过清理 ${dst} 中的旧托管 hook"
        return 0
    fi
    tmp="$(mktemp "$(dirname "$dst")/.settings.tmp.XXXXXX")"
    if ! jq -n --slurpfile _ "$dst" 'empty' >/dev/null || ! jq '
      if (.hooks | type) == "object" then
        (.hooks | length) as $before_len |
        .hooks |= (
          with_entries(
            .value |= (
              map(.hooks |= map(select(((.command // "") |
                test("# *@(claude-code-global|coding-agent-config):fix-after-edit([[:space:]]|$)")) | not)))
              | map(select((.hooks // []) | length > 0))
            )
          )
          | with_entries(select(.value | length > 0))
        ) |
        if $before_len > 0 and (.hooks | length) == 0 then del(.hooks) else . end
      else . end
    ' "$dst" > "$tmp"; then
        rm -f "$tmp"
        echo "[ERROR] ${dst} 不是合法 JSON，已中止清理（未覆盖原文件）" >&2
        return 1
    fi
    if [ "$(jq -c . "$dst")" != "$(jq -c . "$tmp")" ]; then
        ts="$(date +%Y%m%d-%H%M%S)"
        cp "$dst" "${dst}.bak.${ts}"
        mv "$tmp" "$dst"
        success "已清理 ${dst} 中的旧托管 hook（备份：settings.json.bak.${ts}）"
    else
        rm -f "$tmp"
    fi
}

# 清理已退役的 Claude Code 与 DSH 本仓托管软链，保留用户文件、自定义 settings.json 与第三方软链。
retire_legacy_platforms() {
    local agents_home="${DSH_AGENTS_HOME:-$HOME/.agents}"
    agents_home="${agents_home%/}"
    local default_agents="$HOME/.agents"
    unlink_legacy_dir "$agents_home/AGENTS.md" "GLOBAL_AGENTS.md"
    if [ "$agents_home" != "$default_agents" ] && [ -d "$agents_home/skills" ]; then
        local agents_skills_phys="" default_skills_phys=""
        agents_skills_phys="$(cd "$agents_home/skills" 2>/dev/null && pwd -P || true)"
        [ -d "$default_agents/skills" ] && default_skills_phys="$(cd "$default_agents/skills" 2>/dev/null && pwd -P || true)"
        if [ -z "$default_skills_phys" ] || [ "$agents_skills_phys" != "$default_skills_phys" ]; then
            cleanup_managed_skill_links "$agents_home/skills"
        fi
    fi

    local claude_home="$HOME/.claude"
    [ -d "$claude_home" ] || return 0
    unlink_legacy_dir "$claude_home/CLAUDE.md" "GLOBAL_AGENTS.md"
    unlink_legacy_dir "$claude_home/rules"
    cleanup_managed_skill_links "$claude_home/skills"

    local rel link target owner file
    for rel in agents scripts templates playbooks hooks global-repo; do
        link="$claude_home/$rel"
        if [ -L "$link" ]; then
            target="$(readlink "$link" 2>/dev/null)" || continue
            case "$target" in /*) ;; *) continue ;; esac
            if [ "$rel" = global-repo ]; then
                owner="$target"
            else
                case "$target" in */"$rel") owner="${target%/"$rel"}" ;; *) continue ;; esac
            fi
            if [ "$owner" = "$HOME/.coding-agent" ] || ccg_is_managed_root "$owner"; then
                rm -f "$link"
                info "已清理退役的 ${link}"
            fi
        elif [ -d "$link" ] && { [ "$rel" = scripts ] || [ "$rel" = hooks ]; }; then
            for file in "$link"/*; do
                [ -L "$file" ] || continue
                target="$(readlink "$file" 2>/dev/null)" || continue
                case "$target" in /*) ;; *) continue ;; esac
                case "$target" in */"$rel"/"$(basename "$file")") owner="${target%/"$rel"/"$(basename "$file")"}" ;; *) continue ;; esac
                if [ "$rel" = hooks ] && [ "$(basename "$file")" != "fix-after-edit.sh" ]; then
                    continue
                fi
                if [ "$owner" = "$HOME/.coding-agent" ] || ccg_is_managed_root "$owner"; then
                    rm -f "$file"
                    info "已清理退役的 ${file}"
                fi
            done
        fi
    done

    cleanup_legacy_claude_hooks "$claude_home"
}

# Google Antigravity 全局配置根为 ~/.gemini/config/（不扫描 ~/.agents/skills/）：
#   - 全局规则：~/.gemini/config/AGENTS.md（独立文件，无需 frontmatter，常驻加载）
#   - 全局技能：~/.gemini/config/skills/<skill-name>（逐技能软链到 ~/.coding-agent/skills/）
#   - 项目规则：Antigravity 原生读取仓库 AGENTS.md。
# 检测到 Antigravity 目录或 agy CLI 时部署，避免污染未安装机器。
deploy_antigravity() {
    local config_home="${ANTIGRAVITY_CONFIG_HOME:-$HOME/.gemini/config}"
    local ag_home="${ANTIGRAVITY_HOME:-$HOME/.gemini/antigravity}"
    if [ ! -d "$config_home" ] &&
       [ ! -d "$ag_home" ] &&
       [ ! -d "$HOME/.gemini/antigravity-cli" ] &&
       ! command -v agy >/dev/null 2>&1; then
        return 0
    fi
    mkdir -p "$config_home"
    link_item "$REPO_DIR/GLOBAL_AGENTS.md" "$config_home/AGENTS.md"
    deploy_skills "$config_home/skills"
}

# OpenCode 全局规则位于 ~/.config/opencode/AGENTS.md，全局技能直接复用 ~/.agents/skills/。
deploy_opencode() {
    local config_home="${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}"
    if [ ! -d "$config_home" ] &&
       [ ! -d "$HOME/.opencode" ] &&
       ! command -v opencode >/dev/null 2>&1 &&
       ! command -v opencode2 >/dev/null 2>&1; then
        return 0
    fi
    mkdir -p "$config_home"
    link_item "$REPO_DIR/GLOBAL_AGENTS.md" "$config_home/AGENTS.md"
    if [ -d "$config_home/skills" ]; then
        cleanup_retired_skills "$config_home/skills"
        cleanup_stale_private_skills "$config_home/skills" "$(ccg_resolve_private_repo || true)"
    fi
}

is_orca_bundled_skill() {
    case "$1" in
    orca-*|orchestration|jira-tickets|linear-tickets) return 0 ;;
    *) return 1 ;;
    esac
}

# 扫描各端技能根下未纳入本仓同步、且非 Orca 内置的本地野生技能（只读不改）。
find_unmanaged_skills() {
    local roots=("$@")
    if [ "${#roots[@]}" -eq 0 ]; then
        roots=(
            "$HOME/.agents/skills"
            "${ANTIGRAVITY_CONFIG_HOME:-$HOME/.gemini/config}/skills"
            "${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}/skills"
        )
    fi
    local root entry skill_name target owner priv_phys=""
    priv_phys="$(ccg_resolve_private_repo || true)"
    for root in "${roots[@]}"; do
        [ -d "$root" ] || continue
        for entry in "$root"/*; do
            [ -e "$entry" ] || [ -L "$entry" ] || continue
            skill_name="$(basename "$entry")"
            is_orca_bundled_skill "$skill_name" && continue
            [ -f "$entry/SKILL.md" ] || continue
            if [ -L "$entry" ]; then
                if is_private_skill_link "$entry" "$skill_name" "$priv_phys"; then
                    continue
                fi
                target="$(readlink "$entry" 2>/dev/null)" || continue
                case "$target" in
                /*/skills/"$skill_name")
                    owner="${target%/skills/"$skill_name"}"
                    if [ "$owner" = "$HOME/.coding-agent" ] || ccg_is_managed_root "$owner"; then
                        continue
                    fi
                    ;;
                esac
            fi
            printf '%s\n' "$entry"
        done
    done | awk '!seen[$0]++'
}

report_unmanaged_skills() {
    local unmanaged line
    unmanaged="$(find_unmanaged_skills)"
    [ -n "$unmanaged" ] || return 0
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        warn "发现未纳入跨设备同步的本地技能: ${line}（可在会话中用 /remember --adopt 收编）"
    done <<< "$unmanaged"
}

# 判断目录是否位于 git linked worktree 内（主 checkout、非 git 目录都返回非 0）。
# 比较 git-dir 与 git-common-dir 的物理路径：二者在 rev-parse 输出里可能是相对路径，
# 故各自 cd 进去取 pwd -P，不依赖较新 git 才有的 --path-format。
ccg_is_linked_worktree() {
    local dir="$1" rel_git rel_common git_dir common_dir
    # 先单独取值并判空：rev-parse 失败时输出空串，而 cd "" 会成功，不拦就会误判为同一目录
    rel_git="$(cd "$dir" 2>/dev/null && git rev-parse --git-dir 2>/dev/null)" || return 1
    rel_common="$(cd "$dir" && git rev-parse --git-common-dir 2>/dev/null)" || return 1
    [ -n "$rel_git" ] && [ -n "$rel_common" ] || return 1
    git_dir="$(cd "$dir" && cd "$rel_git" && pwd -P)" || return 1
    common_dir="$(cd "$dir" && cd "$rel_common" && pwd -P)" || return 1
    [ "$git_dir" != "$common_dir" ]
}

# 测试可 source 本脚本只取函数定义、不跑安装主流程（见 docs/51-rules按需加载/test-unlink-legacy.sh）。
#
# 只在 source 语境下生效：直接执行时，哪怕环境里意外带了这个变量也照常安装。否则
# `CCG_INSTALL_LIB_ONLY=1 bash install.sh` 会零输出 + 退出码 0 地静默 no-op，伪装成
# 一次成功的安装——而定时跑 install.sh 的正是 scripts/auto-update.sh，这种失败不会
# 有任何人察觉（与本轮 unlink_legacy_dir 漏删是同一类病：全绿、无感、收益归零）。
if [ "${CCG_INSTALL_LIB_ONLY:-0}" = "1" ] && [ "${BASH_SOURCE[0]}" != "$0" ]; then
    return 0
fi

PRIVATE_ACTION=""
PRIVATE_ARG=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --private)
            if [ -n "$PRIVATE_ACTION" ] || [ "$#" -lt 2 ] || [ -z "${2:-}" ]; then
                echo "用法: bash install.sh [--private <dir> | --detach-private]" >&2
                exit 2
            fi
            PRIVATE_ACTION="bind"
            PRIVATE_ARG="$2"
            shift 2
            ;;
        --detach-private)
            if [ -n "$PRIVATE_ACTION" ]; then
                echo "用法: bash install.sh [--private <dir> | --detach-private]" >&2
                exit 2
            fi
            PRIVATE_ACTION="detach"
            shift
            ;;
        *)
            echo "用法: bash install.sh [--private <dir> | --detach-private]" >&2
            exit 2
            ;;
    esac
done

# 拒绝在 linked worktree 内运行：REPO_DIR 取自脚本所在目录，从 worktree 跑会把两端全局软链
# 整体改指到 worktree，worktree 一删全成死链。这个坑在 round 31 / 51 / 52 / 53 / 54 / 60
# 里反复出现，文档提醒防不住，故在入口硬拦、不留开关。验证未合入的改动请用
# CCG_INSTALL_LIB_ONLY 沙盘测函数（见 docs/51、docs/53），或合入后从主 checkout 跑。
if ccg_is_linked_worktree "$REPO_DIR"; then
    main_checkout="$(git -C "$REPO_DIR" worktree list --porcelain | sed -n '1s/^worktree //p')"
    echo "[ERROR] install.sh 不能在 git worktree 内运行（当前: ${REPO_DIR}）" >&2
    echo "        从 worktree 安装会把全局软链指向 worktree，删除后全部断链。" >&2
    echo "        请合入后在主 checkout 执行：" >&2
    echo "  bash ${main_checkout}/install.sh" >&2
    exit 1
fi

echo "=============================="
echo " Coding Agent 全局配置安装"
echo "=============================="
echo ""
info "仓库目录: $REPO_DIR"

ccg_discover_managed_roots
if [ "$PRIVATE_ACTION" = "bind" ]; then
    bind_private_repo "$PRIVATE_ARG"
elif [ "$PRIVATE_ACTION" = "detach" ]; then
    detach_private_repo
fi
deploy_shared
deploy_codex
deploy_antigravity
deploy_opencode
retire_legacy_platforms
ccg_repair_legacy_resources "${CODEX_HOME:-$HOME/.codex}"
[ "${CODEX_HOME:-$HOME/.codex}" = "$HOME/.codex" ] || ccg_repair_legacy_resources "$HOME/.codex"

# 用户可配置项：seed 真实配置 + 应用偏好（全局一次，与具体 agent 端无关）
# 机制见 scripts/user-config.sh 与 docs/27-用户可配置项机制/DESIGN.md
if [ -f "$REPO_DIR/scripts/user-config.sh" ]; then
    echo ""
    echo "------------------------------"
    info "用户可配置项"
    echo "------------------------------"
    # shellcheck disable=SC1091
    source "$REPO_DIR/scripts/user-config.sh"
    ccg_seed_user_config "$REPO_DIR/user.config.example.env" || warn "用户配置 seed 失败（不阻塞）"
    ccg_apply_git_default_branch || warn "应用 git 默认分支失败（不阻塞）"
else
    warn "未找到 scripts/user-config.sh，跳过用户可配置项处理"
fi

# 系统级 uv 配置：seed ~/.config/uv/uv.toml（机器级 only-managed + 清华源默认）
# user-wins：缺失才创建，已存在不动。与具体 agent 端无关，故全局只跑一次。
if [ -f "$REPO_DIR/uv.config.base.toml" ]; then
    echo ""
    echo "------------------------------"
    info "系统级 uv 配置"
    echo "------------------------------"
    seed_uv_config "$REPO_DIR/uv.config.base.toml"
else
    warn "未找到 uv.config.base.toml，跳过系统级 uv 配置 seed"
fi

# 注册 OS 自动同步调度器（launchd / systemd user timer）
# 让 scripts/auto-update.sh 自动跑「登录 + 每小时」
# 失败 warn 不阻塞主 install
if [ -x "$REPO_DIR/scheduler/install.sh" ]; then
    echo ""
    bash "$REPO_DIR/scheduler/install.sh" || warn "调度器注册失败，可手动：bash $REPO_DIR/scheduler/install.sh"
fi

echo ""
report_unmanaged_skills
echo "=============================="
echo " 安装完成"
echo "=============================="
