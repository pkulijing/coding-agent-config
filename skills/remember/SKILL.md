---
name: remember
description: 将跨项目可复用的操作流程（Runbook）或个人基础设施经验沉淀到 coding-agent-config 并推送同步到各设备与各引擎；支持 --adopt 收编单机野生技能、--sync 立即拉取更新
---

用户调用 `/remember`，或要求把某个跨项目流程、部署经验“记住 / 沉淀成技能”时，走本流程——不要只写进单机内置 memory。

## 参数与分支

- **`/remember [经验或流程描述]`**：沉淀本次对话或用户描述的经验到全局仓库并推送同步。
- **`/remember --adopt`**：扫描本机未纳入同步的野生技能目录，脱敏核对后收编进全局仓库并推送。
- **`/remember --sync`**：跳过自动同步节流，立即拉取远端最新配置与技能并刷新软链。

## 分支 A · `/remember --sync`

直接运行：

```bash
bash ~/.coding-agent/scripts/auto-update.sh --now
```

按实际输出报告当前同步状态（已是最新 / 已拉取并重装 / 跳过原因）。若输出包含未纳管本地技能提醒，提示用户可用 `/remember --adopt` 收编。

## 分支 B · `/remember --adopt`

1. 扫描未纳入本仓同步、且非 Orca 内置（`orca-*`、`orchestration`、`jira-tickets`、`linear-tickets`）的本地技能目录（只读不改）：

   ```bash
   CCG_INSTALL_LIB_ONLY=1 bash -c 'source "$HOME/.coding-agent/global-repo/install.sh"; ccg_discover_managed_roots; find_unmanaged_skills'
   ```

2. 若无结果，告知用户未发现野生技能并结束。同时提示：如果经验还留在另一台已配对的 Orca 主机（如 NAS）的历史对话中，可用 `orca search "<关键词>" --environment <主机> --json` 和 `orca agent read <sessionId> --json` 取回上下文后再运行默认 `/remember`。
3. 对发现的每个技能目录，读取其 `SKILL.md` 及随附文件，做**脱敏与边界审查**（拦截明文密码、AccessKey、Token、私钥，提示非公开地址需仓库为 Private）。
4. 向用户列出待收编清单（目录路径、目标名 `skills/<name>/`、是否存在敏感字段需先替换为环境变量名），经用户确认后再执行：
   - 按下方分支 C 第 3 步先完成全局仓前置检查与 `pull --rebase`；
   - 将确认收编的技能目录复制到 `~/.coding-agent/global-repo/skills/<name>/`，在全局仓运行校验（失败则清理本次新建的未跟踪目录并中止）；
   - 将原本地技能目录移至**技能根之外**的临时备份目录（例如 `mktemp -d` 下的备份路径，`install.sh` 不会覆盖真实目录，也避免备份留在技能根内被误扫描）；
   - 解析全局仓物理路径后运行安装脚本（不要直接走软链路径）：
     `GLOBAL_REAL="$(cd ~/.coding-agent/global-repo && pwd -P)" && bash "$GLOBAL_REAL/install.sh"`；
   - 核验原位置已是有效软链（`test -L <原路径> && test -f <原路径>/SKILL.md`）后再删除临时备份；若安装或核验失败，立即将备份 `mv` 回原路径并报告错误；
   - 按分支 C 第 3 步的提交与推送步骤执行（经 `/commit` 跑完 `/review-loop` 并附 `Co-authored-by` trailer，再 `git push origin master`）。

## 分支 C · 默认 `/remember [经验或流程描述]`

### 1. 作用域分流

- **仅当前单个项目适用**（项目专属架构、启动命令、模块约定）→ 直接写入**当前项目**的 `AGENTS.md`，随项目 Git 提交，不写进全局仓。
- **跨项目可复用的多步操作流 / Runbook**（例如“阿里云 ACR 构建推镜像 → 极空间 NAS 拉取部署”）→ 写成 `~/.coding-agent/global-repo/skills/<kebab-name>/SKILL.md`，frontmatter 包含 `name` 与写明触发场景的 `description`。
- **跨项目共享的个人机器 / 基建 / 部署环境事实**（如设备架构、SSH 别名、容器目录规范、命名空间）→ 合并写入 `~/.coding-agent/global-repo/playbooks/infra.md`（若属其他已有领域则写入对应 `playbooks/<domain>.md`；新增 playbook 时同步更新 `GLOBAL_AGENTS.md` 触发路由表）。

### 2. 脱敏与安全检查

写入前逐项核对：

- 绝不写入明文密码、AccessKey、Token、Cookie、私钥；一律替换为环境变量名、本机登录命令或 `~/.coding-agent/config.env` 键名。
- 若包含私有 ACR 命名空间、内网地址、极空间目录等非公开基建信息，明确提醒用户确认 GitHub 上的 `coding-agent-config` 仓库为 **Private**；否则改用占位符。

### 3. 全局仓前置检查、写入、验证、审查提交与推送

1. 解析物理主 checkout 路径，核实其存在、非 linked worktree、位于 `master` 分支且工作树干净（若有归属不明的未提交改动则停下报告，不覆盖、不夹带）：

   ```bash
   GLOBAL_REAL="$(cd ~/.coding-agent/global-repo && pwd -P)"
   git -C "$GLOBAL_REAL" status -sb
   ```

2. 拉取最新远端状态（避免覆盖另一台设备刚推上来的技能）：

   ```bash
   git -C "$GLOBAL_REAL" pull --rebase origin master
   ```

   出现冲突或 pull 失败时停下报告，不强推。

3. 写入或更新目标文件，只保留清晰可执行的步骤、边界与校验方式，不记录一次性调试流水账。
4. 运行全局仓检查：优先执行 `bash "$GLOBAL_REAL/scripts/check.sh"`；若本机 `uv` 尚未安装 `.python-version` 锁定的 Python 版本，在全局仓目录内回退运行（`context_budget.py` 按 CWD 定位仓库根）：

   ```bash
   (cd "$GLOBAL_REAL" && uv run --no-project --python 3.12 --with pytest pytest tests/ && uv run --no-project --python 3.12 python scripts/context_budget.py check-refs)
   ```

   检查失败且本次新增了未跟踪目录时，先清理自己新建的未跟踪内容再中止，避免全局仓残留脏状态阻塞自动同步。

5. 若新增或删除了技能目录，以物理路径重跑 `bash "$GLOBAL_REAL/install.sh"`（让本机 Antigravity / Codex / OpenCode 立刻挂上软链）。
6. 在 `$GLOBAL_REAL` 目录上下文中**调用 `/commit`** 提交本次改动（`skills/*.md` 与 `playbooks/*.md` 属指令/规则文件，必须走 `/review-loop` 独立审查并附当前执行 Agent 的 `Co-authored-by` trailer，不得直接 `git commit` 绕过门禁）；提交完成后执行：

   ```bash
   git -C "$GLOBAL_REAL" push origin master
   ```

   push 失败时保留本地提交并明确报告错误与后续手动推送命令。
7. 告知用户已同步的文件路径、commit SHA，并提示其他设备会在下一次自动同步（或手动运行 `/remember --sync`）后生效。
