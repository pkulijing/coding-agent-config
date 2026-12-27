---
name: start
description: 正式开发开局：先从真实入口调查现状并对齐方案，获批后在当前工作目录就地实施（可选 #issue）
---

用户调用 `/start` 表示要开始一项正式开发。**始终在当前会话所在目录（CWD）与当前分支就地工作**：不自建 `.worktrees/`、不跨目录写其他 worktree、不分配 `round<N>` 编号、不落盘 `PLAN.md`。

## 前置检查

- 若项目根缺失 `AGENTS.md` 且无 `CLAUDE.md`，停下来提示用户先运行 `/bootstrap`，不要兜底建项目骨架。
- 若仅有 `CLAUDE.md` 而无 `AGENTS.md`（存量老项目），提示用户可用 `/sync-project-config` 迁移至 `AGENTS.md`，本次继续按既有 `CLAUDE.md` 规则推进（不要引导去 `/bootstrap`）。

## 参数处理

- **issue 驱动**：参数含 `#<数字>` 或 GitHub / GitLab issue URL 时，先提取 `N`，调用：

  ```bash
  python3 $HOME/.coding-agent/scripts/platform_issue.py issue-view <N>
  ```

  （字段契约见 `scripts/platform_issue.md`；判不出状态一律按 `open` 继续。）
- **自由描述**：参数为需求文字。
- 无参数且上下文无法推断需求 → 追问用户本次要做什么，拿到后再继续。

## Step 1 · 调查现状并提交方案（先不改代码）

若对话中（或客户端原生 Plan 模式）已有同一任务获用户批准的完整计划且当前模式允许执行，直接进入 Step 2，避免重复审批；已在原生 Plan 模式时遵守其执行约束。否则：

1. 从真实入口追踪当前行为、已有实现、调用点与相关测试；涉及数据丢失、拒绝条件或副作用的关键外部假设，先用只读检查或隔离小实验核实。
2. 需对齐其他并行分支或兄弟 worktree 的未合入逻辑时，可按需只读查看 `git worktree list` / `git diff`（Orca 环境下也可按需用 `orca worktree ps --json`、`orca agent read <sessionId> --json`）。
3. 在对话中给出精炼方案：先写现状、拟改行为、可复用的已有实现、关键取舍和验证方式，再附简短实施提纲。需求未收敛就继续讨论；只讨论或搁置则停在对话里。
4. 用户明确批准方案后才进入 Step 2。

## Step 2 · 远端对齐与就地实施

1. **issue 驱动任务**：获批后读 `references/remote-align.md` 执行远端对齐与撞车检查（命中已有/在途实现或 `NOT_PLANNED` 就停下报告等用户拍板；查询失败只提示、不阻断）。自由描述任务跳过撞车检查，按需执行 `git fetch origin` 了解最新基线。
2. 在当前分支就地实施，遵循 TDD 与命中的 `playbooks/*.md` 规则；完成后运行受影响测试验证。
3. 若实施中发现必须改变已批准的用户可见行为，先向用户说明影响并确认调整。
4. 完成后由用户决定继续迭代、调 `/commit`，或（在功能分支上）调 `/finish` 收尾；若关联了 `#<N>`，提交时带 `Closes #N`。
