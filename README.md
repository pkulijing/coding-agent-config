# coding-agent-config

个人 Coding Agent 配置与跨设备 / 跨引擎技能记忆中枢。面向 **Orca** 工作区宿主，统一管理 Antigravity（`agy` CLI）、OpenAI Codex 与 OpenCode 的全局规范、技能、独立 review、脚本和跨项目模板。

日常规则见 [GLOBAL_AGENTS.md](GLOBAL_AGENTS.md)，本仓开发约束见 [AGENTS.md](AGENTS.md)。短期不急的待办以 issue 为真源：[未关闭项](https://github.com/pkulijing/coding-agent-config/issues?q=is%3Aissue+is%3Aopen+label%3Apriority%3AP0%2Cpriority%3AP1%2Cpriority%3AP2)。历史 `docs/` 目录作为静态归档保留，不再新建单次过程 `PLAN.md`。

## 项目沿革

这个项目起于我觉得 AI Coding 刚刚开始可用的时候，最初只是把日常开发中反复交代给 AI 的要求整理下来。随着 Coding Agent 能力提升，我也几次大幅改造了这套配置：从约定怎么写代码，逐步扩展到让 Agent 自主完成整个开发任务。现有仓库从 2026 年 4 月开始记录这段演进，大致可以分为六个阶段：

1. **从个人规则到开发流程（2026 年 4 月）**：把旧项目里的 `CLAUDE.md` 和 skills 集中到独立仓库，围绕 Claude Code 建立 `/start`、`/commit`、`/finish` 等流程，并补上安装、TDD 和基础检查。这个阶段主要解决每个项目都要重复交代要求、反复纠正操作的问题。
2. **从单端配置到跨项目复用（5—6 月）**：分离全局规范与项目规则，加入 Codex 兼容、worktree 并行开发、GitHub / GitLab issue 管理和多设备自动同步；再把 Python、前端、ROS 2 等项目配置整理成可组合模板。仓库逐渐成为多个项目共用的开发基础设施。
3. **从辅助执行到自主交付（7—9 月）**：加入 `/quick` 和提交前的独立 review 迭代，让实现、验证、审查与修复形成闭环；随后引入云端 routine，自动处理明确需求并提交 PR。同时开始精简不断积累的指令，把领域规则改为按需加载，并用 `routine-slim` 定期清理。
4. **从 Claude Code 为中心到 Codex 主用（10 月）**：项目由 `claude-code-global` 更名为 `coding-agent-config`，共享资源迁到中立的 `~/.coding-agent/`，重新适配指令发现、安装、技能和独立 review，使 Codex 可以脱离 Claude Code 安装独立运行，同时保留 CC 兼容入口。
5. **重新审视规则与人的分工（11 月起）**：进行个人 Harness 零基重构，以减少人工维护和纠正为目标，删除重复或失去价值的规则，收缩文档产出与例行确认；明确正式开发先批准方案、小改自主交付的边界，并接入 DeepSeek Harness 和 Antigravity。随着 Agent 更能独立完成任务，这套配置也开始把更多实现细节交还给 Agent，把人的注意力留给目标、关键取舍和最终合入。
6. **对齐 Orca 与公私双层跨设备记忆（12 月）**：worktree 创建与生命周期全面交还给 Orca，Agent 专注在当前工作目录就地开发；退役 CC / DSH 与过程文档仪式，收敛为 Antigravity（`agy` CLI）、Codex 与 OpenCode 三端，并通过 `/remember` 与可选私有叠加仓 `~/.coding-agent/private-repo` 隔离同步个人基建和部署技能。

## 安装与跨设备同步

准备 `jq`，在本仓**主 checkout** 运行 `bash install.sh`。安装拒绝 linked worktree，保留用户配置与第三方技能，并自动清理已退役的旧端（CC / DSH）与旧技能软链。

| 内容 | 部署位置 |
| --- | --- |
| 共享资源目录 | `~/.coding-agent/{skills,scripts,templates,playbooks,agents}`，软链到本仓 |
| 稳定仓库入口 | `~/.coding-agent/global-repo`（可选私有叠加仓：`~/.coding-agent/private-repo`） |
| Codex 指令与配置 | `${CODEX_HOME:-~/.codex}/AGENTS.md`、`config.toml` |
| 共享技能根（Codex / OpenCode） | `~/.agents/skills/`，逐技能软链 |
| Antigravity 入口（含 `agy` CLI） | `${ANTIGRAVITY_CONFIG_HOME:-~/.gemini/config}/{AGENTS.md,skills/}` |
| OpenCode 全局指令 | `${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-~/.config}/opencode}/AGENTS.md` |
| 用户真实配置 | `~/.coding-agent/config.env`，示例见 [user.config.example.env](user.config.example.env) |
| 自动同步日志 | `~/.coding-agent/logs/auto-update.log` |

目录软链内普通内容随主 checkout 更新生效；新增/删除技能或修改配置基线后重跑 `bash install.sh`。自动同步由 [scheduler](scheduler/) 定时调用 [auto-update.sh](scripts/auto-update.sh)（登录 + 每小时）；想立刻拉取最新技能可运行：

```bash
bash ~/.coding-agent/scripts/auto-update.sh --now
```

`install.sh` 结束时会只读扫描各端技能目录，提醒未纳入本仓同步、且非 Orca 内置的本地野生技能（可用 `/remember --adopt` 收编并推送）。

> **公私双层隔离**：本公开仓只存放通用规范、技能与脱敏模板。要跨设备同步个人基建（阿里云 ACR、极空间目录、SSH 拓扑）或公司内部部署技能，请新建一个 GitHub Private 仓库并在每台设备上执行一次：
>
> ```bash
> bash install.sh --private /path/to/coding-agent-private
> ```
>
> 挂载后，`install.sh` 会自动叠加软链私有仓 `skills/`（同名时保留公开仓并告警），`auto-update.sh` 会在公开仓同步正常时顺带独立拉取私有仓（自动兼容 `main` / `master`；私有仓脏树或失败不阻塞公开仓），`/remember` 会将含环境信息的内容强制分流至私有仓。解绑使用 `bash install.sh --detach-private`。绝不在任何仓库提交明文密码、Token 或私钥。

## 日常工作流（Orca 就地开发）

- **工作树交还 Orca**：在 Orca 中开好 worktree 再开聊，或直接在主分支快改/提问。Agent 始终只修改当前工作目录（CWD），不自建 `.worktrees/`、不跨树写文件、不自删当前工作树。
- **跨树只读对齐**：需要对齐兄弟分支刚改的逻辑或讨论背景时，直接用 `git diff` 或 Orca 的 `orca worktree ps` / `orca agent read` / `orca search` 只读获取。
- **跨设备沉淀记忆**：想让另一台设备或其他引擎复用刚跑通的流程（如“阿里云 ACR 推镜像 → 极空间 NAS 部署”）或个人基建经验，调用 `/remember`（而不是各引擎的单机内置 memory）。

| 技能 | 用途 |
| --- | --- |
| [remember](skills/remember/SKILL.md) | 跨设备沉淀技能/基建经验并推送；`--adopt` 收编本地野生技能，`--sync` 即时同步 |
| [start](skills/start/SKILL.md) | 正式开发开局：调查现状、对齐方案，获批后就地实施（可选 `#issue`） |
| [quick](skills/quick/SKILL.md) | 局部小改自主实施、验证并提交（可选 `--branch` 与 `#issue`） |
| [finish](skills/finish/SKILL.md) | 功能分支收尾：核对验收、提交、rebase 并安全快进本地主分支，保留 Orca 工作树 |
| [commit](skills/commit/SKILL.md)、[review-loop](skills/review-loop/SKILL.md) | 提交、独立 context 审查与修复迭代 |
| [backlog](skills/backlog/SKILL.md)、[triage](skills/triage/SKILL.md) | 将短期不急的想法登记为 issue、只读盘点与排序 |
| [rebase](skills/rebase/SKILL.md)、[pybump](skills/pybump/SKILL.md) | 直线历史整理、Python 版本发布准备 |
| [bootstrap](skills/bootstrap/SKILL.md)、[sync-project-config](skills/sync-project-config/SKILL.md) | 新项目初始化、已有项目模板同步与接入 |
| [paper-read](skills/paper-read/SKILL.md) | 论文阅读笔记 |

review 规格以 [review-loop](skills/review-loop/SKILL.md)、[Codex 角色配置](agents/codex-review.toml)、[Antigravity 角色配置](agents/antigravity-review.toml) 与共享角色正文 [agents](agents/) 为准；OpenCode 入口见 [opencode.md](skills/review-loop/references/opencode.md)。三端均由主会话并行委派独立 context reviewer 并汇总，能力不足时按既定链降级并报告。

## 检查与模板

本仓统一检查入口为 `bash scripts/check.sh`（通过 `.python-version` 与 `pyproject.toml` 锁定的 uv 托管 Python 运行 `tests/` 与 `context_budget.py check-refs`），[PR CI](.github/workflows/ci.yml) 复用同一入口。[scripts/context_budget.py](scripts/context_budget.py) 提供体量观察和部分引用检查；其 token 估算为历史系数近似值，不代表当前模型实测。

模板由 `_common`（含供 Orca 自动复制 `.env.local` 的 `.worktreeinclude`）与可组合的 stack 组成。落点、fragment 合并与迁移规则以 [templates/MECHANICS.md](templates/MECHANICS.md) 为真源，具体 stack 清单见 [templates](templates/)。

## 回退

已合入版本通过 `git revert <SHA>` 回退，保留后续工作，不重置共享历史；新增/删除技能或配置基线变化后，从主 checkout 重跑 `bash install.sh`。

## 许可证

pkulijing 的原创代码、配置和文档采用 [MIT + NO CLAUDE (MITNC-1.0)](LICENSE)。第三方内容沿用各自的许可。已有独立许可声明的模板（如 ROS 2 示例）及外部贡献不在本许可范围内。
