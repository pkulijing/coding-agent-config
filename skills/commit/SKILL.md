---
name: commit
description: 按照 git 规则自动分析变更、跑 review-loop 与 lint 并提交代码
---

用户调用此 skill 表示要提交当前的代码变更。按照全局 AGENTS.md 中的 git 规则执行以下步骤：

**提交粒度**：以可独立审阅、回退和说明目的的交付单元提交。同一次可连续完成的收尾先汇齐适用文档，避免产生碎片提交；普通提交不自动 amend、squash 或改写已发布/共享历史。

1. 运行 `git status` 查看当前变更状态。
2. 运行 `git diff` 查看具体变更内容（包括已暂存和未暂存的）。
3. 运行 `git log --oneline -5` 了解近期 commit 风格。
4. **提交前 review loop**：调 `/review-loop` 对当前工作树跑自动 review 迭代，**迭代到 clean 才继续往下**。判据与降级链以 `/review-loop` 为单一真源。若它以「2 轮未收敛留痕放行」返回，第 6 步必须把其标注行与遗留正文原样写进 commit body；放在 lint 之前，让 lint 覆盖 review 修复改动。
5. **commit 前 lint 检查**（在 review 修复后执行）：
   - 逐条判定下表，命中几条跑几条：
     - Python + uv: 见到 `pyproject.toml` + `[tool.ruff]` 配置 → `uv run ruff check .`
     - Python（其他）: 见到 `pyproject.toml` 含 ruff/flake8/pylint → 用对应工具
     - Node.js: `package.json` 里有 `scripts.lint` → `npm run lint`（或 `yarn lint` / `pnpm lint`）；monorepo 覆盖全部包：`npm run lint --workspaces` / `pnpm -r lint`
     - Rust: `Cargo.toml` → `cargo clippy --all-targets -- -D warnings`
     - Go: `go.mod` → `go vet ./...`
     - **一条都没命中**（或工具配置缺失）→ 跳过这一步。
   - **本轮引入、修复方式明确且不改变已确认方案的 lint 错误**：自主修复并重跑 lint 和受影响验证；修改后的 diff 按第 4 步既有 review 契约复审（轮次上限以 `/review-loop` §6.4 为真源）。审查环已停环时不自动修，按失败出口中止提交并报告。
   - 原有无关问题、归属不明的改动、需要方向性取舍的失败：暂停提交并报告。未经用户明示授权，不得用 `--no-verify` 或关闭规则绕过门禁。
6. 分析所有变更，生成中文 semantic commit message（如 `feat:`、`fix:`、`refactor:`，不加 `[round N]` 前缀）：
   - 聚焦于「为什么」和最终取舍，而非流水账罗列修改清单；
   - 若 `/review-loop` 以「未收敛留痕」放行，在 body 追加 `Review: 2 轮未收敛，遗留 N 条 finding` 及「未收敛遗留」正文；
   - 若 `/review-loop` 走了降级路径（Step 5 的 ② 或 ③ 档），在 body 追加对应标注与实际失败证据；
   - 若关联 `#<N>`，按每条各占一行写 `Closes #N`（部分交付写 `Refs #N`）。
7. 将相关文件按文件名添加到暂存区（避免 `git add -A`）。
8. 执行提交，commit message 末尾按当前实际执行的 Agent 追加正确的 `Co-authored-by` trailer：
   - Antigravity → `Co-authored-by: Google Antigravity <noreply@google.com>`
   - Codex → `Co-authored-by: OpenAI Codex <noreply@openai.com>`
   - OpenCode → `Co-authored-by: OpenCode <noreply@opencode.ai>`
9. 运行 `git status` 确认提交成功。
