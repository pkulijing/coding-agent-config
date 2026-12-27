---
name: quick
description: 局部小改在当前工作目录自主调查、验证、review 并提交（可选 --branch 与 #issue），免方案审批与过程文档
---

用户调用 `/quick` 表示要走**轻量开发流**：一个局部小改（如改一个小函数、修个笔误、调一处配置），直接在当前工作目录（CWD）自主调查、实施、验证并调 `/commit` 提交，把「改了啥、为什么」写进 commit message。

## 前置判断

调用即授权本次局部小改。先查真实入口、已有行为与受影响测试；若需要跨模块重构或存在实质方向分歧，停下来说明「超出 /quick 范围」并建议改走 `/start`。

## 参数解析

- **`--branch`**：从当前 HEAD 切一条轻量分支 `quick/<ascii-slug>`（纯 `[a-z0-9-]`，2–4 个词，≤20 字符），改完留在该分支由用户自行合入或提 PR。若已有未提交改动会随切分支带走，先停下报告。默认不带则在当前分支直接改（在主分支上也允许，打印一行提示后继续）。
- **`#<issue 号>` 或 issue URL**：逐个调用 `python3 $HOME/.coding-agent/scripts/platform_issue.py issue-view <N>` 读取 `title` / `body` 作为需求输入，并在 Step 2 的 commit body 中带上 `Closes #N`（多个 issue 各占一行）。
- **剩余文字**：需求描述。

无描述、未传 `#N` 且无法从对话上下文推断需求时，追问用户要改什么。

## Step 1 · 直接实现并验证

- 命中的 `playbooks/*.md` 规则照常先读、照常遵守（轻量流省的是方案审批仪式，不是代码规范）。
- 始终在当前 CWD 就地修改，不自建 worktree。
- 实施最小改动并运行受影响测试或实际入口验证；记住改动动机供 commit body 使用。

## Step 2 · 调用 `/commit`

调用 `/commit` 提交（继承其 `/review-loop`、lint 门禁、中文 semantic commit message 与执行 Agent 的 `Co-authored-by` trailer）。

- 若解析出 `#N`，把 `Closes #N` 传给 `/commit`（**多个 issue 各占一行、各带 `Closes` 关键字**，绝不合写成 `Closes #13 #20`）。

## Step 3 · 简短提示

- 带 `--branch`：提示改动已提交到 `quick/<ascii-slug>`，可审阅后调 `/finish` 或提 PR。
- 默认：提示已提交到当前分支 `<分支名>`，是否 `git push` 由用户决定。
