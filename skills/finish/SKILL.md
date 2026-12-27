---
name: finish
description: 功能分支与 Orca worktree 收尾：核对验收、按需更新 README、提交、rebase 并安全快进本地主分支，保留当前 worktree 交由 Orca 管理
---

用户调用 `/finish` 表示当前开发项已完成，默认授权核对验收、提交并（在功能分支上）将提交 rebase 后安全快进到本地主分支。**绝不执行 `git worktree remove` 或 `orca worktree rm` 自删当前工作树**——卡片归档与删除交由 Orca UI 或用户处理；远端 `git push` 须另有授权。

## 开关（可组合，均作用于功能分支收尾）

| 开关 | 效果 |
| --- | --- |
| 默认（无开关） | 核对验收 → 按需 README → `/commit` → 备份 tag + rebase → 安全快进本地主分支 |
| `--no-merge` | 完成提交（及可选 rebase），跳过快进合入本地主分支（适合准备 push 提 PR） |
| `--no-rebase` | 不打备份 tag、不 rebase；仅当当前分支已可快进时才合入主分支 |
| `--keep-backup` | 合入成功后保留本次 `backup/<branch>-<timestamp>` tag |

其余参数当作本次收尾的补充验收说明。

## Step 1 · 核对验收与测试

按对话中已对齐的需求/方案及关联 `#<N>`（如有）逐条核对完成状态，确认受影响测试通过。仍有未完成项时明确列出，并在 Step 2 中改用 `Refs #N` 避免误关 issue。

## Step 2 · 关联 issue 与经验沉淀提示

- **issue 关联**：完整交付的每条 issue 各占一行写 `Closes #N`；未完成的只写 `Refs #N`。不要合写成 `Closes #13 #20`。
- **经验沉淀（有则提，无则跳过）**：若本次跑通了跨项目可复用的操作流（如部署 Runbook）或个人基础设施约定，简短提示可用 `/remember` 沉淀同步到全局仓；若发现顺手想记的待办，提示可跑 `/backlog`。没有就不硬凑栏目。

## Step 3 · 按需更新 README

按 `references/readme-review.md` 判定本次变更是否需要同步 `README.md`；命中则只更新相关段落，随本轮一并提交。

## Step 4 · 提交未提交变更

运行 `git status`：若有未提交变更，调用 `/commit`（传入 Step 2 的 `Closes #N` / `Refs #N`）。工作树已干净则跳过。

## Step 5 · 分支收尾（不删 worktree）

探测主分支（`git symbolic-ref --short refs/remotes/origin/HEAD` 仅剥掉 `origin/` 前缀；失败则本地探测 `main` / `master`）。

- **当前已在主分支**：打印收尾摘要（验证结果、提交 SHA、是否待 push）直接结束。
- **当前在功能分支**：
  1. 确认工作区与暂存区干净；不干净则保留现场并报告。
  2. 计算主工作树路径：`dirname "$(git rev-parse --path-format=absolute --git-common-dir)"`。
  3. **备份与 rebase**（传了 `--no-rebase` 则跳到第 4 步）：
     - 先核实待改写分支的发布状态；若是已发布或与他人共享的分支，停下等用户确认。
     - 发现远端已合入重叠实现时，先盘点双方各自增量并请用户确认取舍，弃稿前保留备份 tag。
     - 打备份 tag：`git tag backup/<branch>-$(date +%Y%m%d-%H%M)`。
     - 执行 `git rebase <主分支>`。有冲突则列出冲突文件、停下说明并等用户确认处置方案（逐文件解决、`git add`、`git rebase --continue`，随时可 `git rebase --abort` + 备份 tag 回退）。
     - 无冲突或解决完成后，用 `git range-diff` 核对 rebase 前后补丁等价性（出现未经授权的变化则暂停合入）。
  4. **安全快进本地主分支**（传了 `--no-merge` 则跳过本步并保留分支与备份 tag）：
     - 先查主分支检出状态（`git worktree list --porcelain`）：
       - **主分支检出在主工作树**：核对主工作树工作区与暂存区干净且待合入范围只有本分支提交，再执行 `git -C <主工作树> merge --ff-only <当前分支>`；若主工作树有未提交改动，停止合入、保留当前分支与备份 tag 并说明原因。
       - **主分支未被任何工作树检出**：使用原子快进 `git fetch . HEAD:refs/heads/<主分支>`（不加 `+`，git 在 ref lock 内强制仅快进，并发冲突时安全失败）。
       - **主分支检出在其他工作树**：不强行改动他人工作树，保留当前分支与备份 tag 并报告该路径。
     - 合入成功后核实主分支已指向期望提交；除非带 `--keep-backup`，用 `git tag -d <本轮备份 tag>` 清理备份 tag。
  5. **绝不删除当前 worktree，也不自动 `git push`**：输出提交 SHA、是否已快进本地主分支、保留的分支/备份 tag、range-diff 核对结论，以及提示用户可在 Orca UI 归档/关闭本卡片、按需自行 `git push`。
