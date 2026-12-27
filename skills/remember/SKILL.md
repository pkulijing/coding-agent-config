---
name: remember
description: 将跨项目可复用的操作流程（Runbook）或个人基础设施经验沉淀到全局配置仓（私有叠加仓优先）并推送同步到各设备与各引擎；支持 --adopt 收编单机野生技能、--sync 立即拉取更新
---

用户调用 `/remember`，或要求把某个跨项目流程、部署经验“记住 / 沉淀成技能”时，走本流程——不要只写进单机内置 memory。

## 双层仓库模型

- **私有叠加仓**（`~/.coding-agent/private-repo`，GitHub Private）：存放含个人基建、极空间 NAS、阿里云 ACR、内网地址、SSH 别名、公司内部环境的 `skills/` 与 `playbooks/`（含 `~/.coding-agent/private-repo/playbooks/INDEX.md` 和 `~/.coding-agent/private-repo/playbooks/infra.md`）。
- **公开框架仓**（`~/.coding-agent/global-repo`，GitHub Public）：仅存放完全脱敏、跨项目通用的工程规则与技能。

## 参数与分支

- **`/remember [经验或流程描述]`**：按公私分流沉淀经验到目标仓库并推送同步。
- **`/remember --adopt`**：扫描本机未纳入同步的野生技能目录，脱敏核对并确认归属后收编进目标仓库并推送。
- **`/remember --sync`**：跳过自动同步节流，立即拉取公开仓与私有仓（如已挂载）并刷新软链。

## 分支 A · `/remember --sync`

直接运行：

```bash
bash ~/.coding-agent/scripts/auto-update.sh --now
```

按实际输出报告当前同步状态（公开仓与私有仓各自状态 / 跳过原因）。若输出包含未纳管本地技能提醒，提示用户可用 `/remember --adopt` 收编。

## 分支 B · `/remember --adopt`

1. 扫描未纳入公开仓或私有仓同步、且非 Orca 内置（`orca-*`、`orchestration`、`jira-tickets`、`linear-tickets`）的本地技能目录（只读不改）：

   ```bash
   CCG_INSTALL_LIB_ONLY=1 bash -c 'source "$HOME/.coding-agent/global-repo/install.sh"; ccg_discover_managed_roots; find_unmanaged_skills'
   ```

2. 若无结果，告知用户未发现野生技能并结束。同时提示：如果经验还留在另一台已配对的 Orca 主机（如 NAS）的历史对话中，可用 `orca search "<关键词>" --environment <主机> --json` 和 `orca agent read <sessionId> --json` 取回上下文后再运行默认 `/remember`。
3. 对发现的每个技能目录，读取其 `SKILL.md` 及随附文件，做**脱敏与公私分流审查**（拦截明文密码、AccessKey、Token、私钥；识别是否包含个人/内网/部署地址信息）。
4. 向用户列出待收编清单（原目录路径、目标名 `skills/<name>/`、建议落点 **私有仓** 或 **公开仓**、是否存在敏感字段需先替换为环境变量名），经用户确认后执行：
   - 涉及私有信息时必须以私有仓 `~/.coding-agent/private-repo` 为 `$TARGET_REAL`（**未挂载则立即停下，先核实 `~/.coding-agent/global-repo` 指向可用主 checkout 后再给出 `install.sh --private <私有仓路径>` 挂载命令，绝不退回写入公开仓**）；纯通用技能经用户确认后才写入公开仓 `$GLOBAL_REAL`。
   - 先按分支 C 第 3 步对 `$TARGET_REAL` 执行前置状态检查与 `pull --rebase`（无 `origin` 时跳过 pull）。
   - **拉取后再**核实 `$GLOBAL_REAL/skills/<name>` 与（若已挂载）`~/.coding-agent/private-repo/skills/<name>` **均不存在**；同名冲突则停下由用户决定合并或改名，绝不覆盖。
   - 将技能目录复制到 `$TARGET_REAL/skills/<name>/`（记录为本次新建的未跟踪目录）并校验：
     - 目标为公开仓 → 跑分支 C 第 3.4 步的全量检查；
     - 目标为私有仓 → 核验 `SKILL.md` frontmatter 含 `name` 与 `description`、无明文密码/Token/私钥、内部引用文件存在。
     - 校验失败 → 仅清理本次新建的未跟踪 `$TARGET_REAL/skills/<name>` 并中止。
   - 将 `<原路径>` 移至**技能根之外**的临时备份目录：`BACKUP_DIR="$(mktemp -d)" && mv "<原路径>" "$BACKUP_DIR/<name>"`。
   - 使用公开仓物理路径运行安装脚本：`bash "$GLOBAL_REAL/install.sh"`。
   - **按来源技能根核验软链**：
     - 原路径位于 `~/.agents/skills/` 或 `${ANTIGRAVITY_CONFIG_HOME:-$HOME/.gemini/config}/skills/` → 核验 `test -L "<原路径>" && test -f "<原路径>/SKILL.md"`；
     - 原路径位于 `${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}/skills/` → OpenCode 复用 `~/.agents/skills/`，故核验 `test -L "$HOME/.agents/skills/<name>" && test -f "$HOME/.agents/skills/<name>/SKILL.md"` 且 `<原路径>` 已不存在。
   - **保留 `$BACKUP_DIR` 直到在 `$TARGET_REAL` 目录上下文中调用 `/commit` 成功完成**；提交成功后再 `rm -rf "$BACKUP_DIR"`，并在配置了 `origin` 时执行 `git -C "$TARGET_REAL" push origin <默认分支>`（私有仓尚未配 `origin` 时保留本地提交并提示添加远端命令）。
   - **完整回滚步骤**（安装、软链核验或 `/commit` 任一步失败或取消时）：
     1. 检查 `~/.agents/skills/<name>` 与 `${ANTIGRAVITY_CONFIG_HOME:-$HOME/.gemini/config}/skills/<name>`：若是本次新建、指向 `$HOME/.coding-agent/skills/<name>`、`$HOME/.coding-agent/private-repo/skills/<name>` 或其对应物理路径 `$TARGET_REAL/skills/<name>` 的软链，先 `rm -f` 移除；
     2. 仅删除本次新建的未跟踪 `$TARGET_REAL/skills/<name>`；
     3. 若 `[ -L "<原路径>" ]` 先 `rm -f "<原路径>"`（避免 `mv` 跟随目录软链），再 `mv "$BACKUP_DIR/<name>" "<原路径>"` 还原原目录，最后清理空的 `$BACKUP_DIR`。

## 分支 C · 默认 `/remember [经验或流程描述]`

### 1. 作用域与公私分流（Fail-closed 防泄露）

1. **仅当前单个项目适用**（项目专属架构、启动命令、模块约定）→ 直接写入**当前项目**的 `AGENTS.md`，随项目 Git 提交。
2. **含个人基建 / 部署地址 / 内网 / 公司内部环境的跨项目经验或操作流**（如阿里云 ACR、极空间 NAS、SSH 别名、容器目录、内部流程，或用户指定私有）→ **强制路由到私有叠加仓 `~/.coding-agent/private-repo`**：
   - 若 `~/.coding-agent/private-repo` 不存在或软链失效：**立即停下**，先核实 `~/.coding-agent/global-repo` 指向可用主 checkout 再给出 `bash <已核实主checkout>/install.sh --private <私有仓路径>` 挂载命令（`global-repo` 失效则明确缺项），**绝不退回写入公开仓**。
   - 多步操作流 → 写 `~/.coding-agent/private-repo/skills/<kebab-name>/SKILL.md`；
   - 环境事实 / 拓扑 → 写 `~/.coding-agent/private-repo/playbooks/infra.md`（或新私有 playbook 并登记到 `~/.coding-agent/private-repo/playbooks/INDEX.md`）。
3. **纯通用、完全不含私有环境信息的跨项目技能或规则** → 经用户明确确认“写入公开仓”后落 `~/.coding-agent/global-repo`。

### 2. 脱敏与安全检查

无论写入公开仓还是私有仓，绝不写入明文密码、AccessKey、Token、Cookie、私钥；一律替换为环境变量名、本机登录命令或 `~/.coding-agent/config.env` 键名。写入公开仓时额外确认零内网地址、零私有域名或个人命名空间。

### 3. 目标仓前置检查、写入、验证、审查提交与推送

1. 解析公开仓物理路径 `GLOBAL_REAL="$(cd ~/.coding-agent/global-repo && pwd -P)"` 与目标仓物理路径 `TARGET_REAL`（私有仓即 `cd ~/.coding-agent/private-repo && pwd -P`，公开仓即 `$GLOBAL_REAL`）；核实 `$TARGET_REAL` 不是 linked worktree、处于默认分支且工作树干净（若有归属不明的未提交改动则停下报告）：

   ```bash
   git -C "$TARGET_REAL" status -sb
   ```

2. 若 `$TARGET_REAL` 已配置 `origin` remote，先拉取最新远端状态（避免覆盖另一台设备刚推上来的技能）：

   ```bash
   git -C "$TARGET_REAL" pull --rebase origin <当前默认分支>
   ```

   出现冲突或 pull 失败时停下报告，不强推。

3. 写入或更新目标文件，只保留清晰可执行的步骤、边界与校验方式，不记录一次性调试流水账。
4. 运行检查：
   - 目标为公开仓：优先运行 `bash "$GLOBAL_REAL/scripts/check.sh"`；若本机 `uv` 尚未安装 `.python-version` 锁定的 Python 版本，在全局仓目录内回退运行（`context_budget.py` 按 CWD 定位仓库根）：

     ```bash
     (cd "$GLOBAL_REAL" && uv run --no-project --python 3.12 --with pytest pytest tests/ && uv run --no-project --python 3.12 python scripts/context_budget.py check-refs)
     ```

   - 目标为私有仓：核验改动文件的 YAML frontmatter（若为技能）、无明文凭据、内部引用存在。
   - 检查失败且本次新增了未跟踪目录时，先清理自己新建的未跟踪内容再中止，避免残留脏状态阻塞自动同步。
5. 若新增或删除了技能目录，以公开仓物理路径重跑 `bash "$GLOBAL_REAL/install.sh"`（让本机 Antigravity / Codex / OpenCode 立刻挂上或清理软链）。
6. 在 `$TARGET_REAL` 目录上下文中**调用 `/commit`** 提交本次改动（`skills/*.md` 与 `playbooks/*.md` 属指令/规则文件，必须走 `/review-loop` 独立审查并附当前执行 Agent 的 `Co-authored-by` trailer，不得直接 `git commit` 绕过门禁）；若已配置 `origin`，提交完成后执行：

   ```bash
   git -C "$TARGET_REAL" push origin <当前默认分支>
   ```

   尚未配置 `origin` 或 push 失败时保留本地提交，并明确报告原因与后续手动推送命令。
7. 告知用户目标仓库（公开 / 私有）、已同步的文件路径与 commit SHA，并提示其他设备会在下一次自动同步（或手动运行 `/remember --sync`）后生效。
