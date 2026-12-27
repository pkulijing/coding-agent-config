# coding-agent-config

个人 Coding Agent 配置与跨设备 / 跨引擎技能记忆中枢：面向 Orca 宿主下的 Antigravity（`agy` CLI）、OpenAI Codex 与 OpenCode，统一维护全局规范、技能、独立 review、脚本、模板与自动同步。共享资源部署到 `~/.coding-agent/`。

## 文件与部署

| 入口 | 职责 |
| --- | --- |
| `GLOBAL_AGENTS.md` | 全局规则，软链到 `~/.codex/AGENTS.md`、`~/.gemini/config/AGENTS.md` 与 `~/.config/opencode/AGENTS.md` |
| `AGENTS.md` | 本仓规则正文（Antigravity / Codex / OpenCode 原生读取） |
| `skills/` | 共享技能；Codex 与 OpenCode 通过 `~/.agents/skills/` 发现，Antigravity 逐技能软链到 `~/.gemini/config/skills/` |
| `scripts/`、`templates/`、`playbooks/`、`agents/` | 整体软链到 `~/.coding-agent/`，内容修改随主 checkout 生效 |
| `agents/codex-review.toml` | Codex review 的模型/思考档真源，供技能传参 |
| `agents/antigravity-review.toml` | Antigravity review 的模型档位真源，供 `define_subagent` / `invoke_subagent` 传参（无独立思考档参数） |
| `agents/code-reviewer.md`、`agents/code-reviewer-deep.md` | 三端共享的独立审查角色提示词正文 |
| `codex.config.base.toml` | Codex 基线；保留用户配置，升级时清理历史托管 hooks 块，规则长度上限仅补缺 |
| `user.config.example.env` | 配置示例；真实值在仓库外 `~/.coding-agent/config.env`，迁移保留原件、用户值优先 |
| `uv.config.base.toml` | 仅在用户 uv 配置缺失时初始化 |
| `scheduler/` | 自动同步调度器，任务名 `coding-agent-config`，状态与日志在 `~/.coding-agent/` |
| `tests/`、`scripts/check.sh` | 本仓维护测试套件与统一检查入口，由 `.python-version` + `pyproject.toml` 锁定 uv 托管 Python，PR CI 复用同一入口 |
| `docs/` | 历史轮次静态归档（不再新建单次过程 `PLAN.md`） |

## 开发约束

- 遵循全局开发流程：工作树由 Orca 或用户管理，始终在当前会话所在目录（CWD）就地修改，不自建 `.worktrees/`、不自删当前工作树。
- 安装只在主 checkout 运行，`install.sh` 会硬拦截 linked worktree。安装测试先用 `CCG_INSTALL_LIB_ONLY=1` 隔离入口，在临时 HOME 中验证；维护测试统一放在 `tests/`，运行 `bash scripts/check.sh`（本机 uv 未安装锁定版本时可临时用 `uv run --no-project --python 3.12 --with pytest pytest tests/` 与 `uv run --no-project --python 3.12 python scripts/context_budget.py check-refs`）。
- 新增/删除技能或修改原生配置基线后，从主 checkout 重跑 `bash install.sh`；目录软链内普通内容修改不必重装。可选私有记忆叠加仓通过 `bash install.sh --private <dir>` 一次挂载至 `~/.coding-agent/private-repo`（`--detach-private` 解绑）。
- 跨设备同步由 `scripts/auto-update.sh` 定时拉取公开仓及已挂载的私有仓（手动立即同步用 `bash ~/.coding-agent/scripts/auto-update.sh --now`）。`install.sh` 末尾会只读提醒未纳管的本地野生技能，可通过 `/remember --adopt` 收编。
- 凭据与脱敏：绝不提交明文密码、Token 或私钥。本公开仓保持零私有地址；非公开个人基建地址（如私有 ACR 仓库、内网主机名、极空间目录）与公司内部流程强制写入私有叠加仓 `~/.coding-agent/private-repo`。
- review 包含工作树全部改动与新文件。改审查规则时冻结起始版本及其依赖；不借本次修改降低检查标准。委派与降级按 `/review-loop`。
- 共享资源引用 `~/.coding-agent/`，原生端目录仅用于平台注册。不能机械替换平台 CLI、事件、权限或模型参数。
- issue/label 使用 `~/.coding-agent/scripts/platform_issue.py`；改 `.github/labels.yml` 后需同步到目标平台。
- 模板落点、合并和迁移以 `~/.coding-agent/templates/MECHANICS.md` 为真源。历史 `docs/` 不批量替换名称或实验结论。
- `playbooks/` 按需读取；新增原生目录挂载前核实加载行为。
