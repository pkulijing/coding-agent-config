# 开局远端对齐（`/start` issue 驱动分支展开）

> `/start` 的 issue 驱动任务在用户批准方案后读本文；自由描述任务无需执行撞车检查。

先探测 `<主分支>`：`git symbolic-ref --short refs/remotes/origin/HEAD`（仅剥掉 `origin/` 前缀，保留主分支自身可能含有的 `/`）；失败则本地探测 `main` / `master`。

三步检查，**任何一步失败都只提示、不阻断实施**：

1. **`git fetch origin`** —— 只更新 remote-tracking，不动工作区、不动本地分支。
2. **核查该 issue 是否已被做掉或已在途**：

   ```bash
   # ① issue 自身状态：走平台 API，不依赖 fetch 是否成功
   python3 $HOME/.coding-agent/scripts/platform_issue.py issue-view <N>
   # ② 已合入主分支的关闭提交
   git log origin/<主分支> -i -E \
       --grep '(^|[^a-z])(close[sd]?|fix(es|ed)?|resolve[sd]?) #<N>([^0-9]|$)' \
       --format="%h %ad %s" --date=short
   # ③ 远端在途分支（PR 已开、尚未合入）
   git log --remotes=origin --not origin/<主分支> -i -E \
       --grep '(^|[^a-z])(close[sd]?|fix(es|ed)?|resolve[sd]?) #<N>([^0-9]|$)' \
       --format="%h %ad %s" --date=short
   ```

   **等待批准期间 issue 可能变化**：用本次查询结果核对撞车信号，并留意需求正文是否已实质改动。`--grep` 两侧边界不要省：右边界 `([^0-9]|$)` 防止 `#11` 误撞 `Closes #114`，左边界 `(^|[^a-z])` 与显式动词清单防止 `unresolved #11` / `not fixing #11` 误报。

3. **任一命中 → 停下报告，等用户拍板**：

   ```text
   ⚠ #<N> 看起来已有相关记录：
     - issue 状态：closed（COMPLETED / NOT_PLANNED）
     - 匹配提交：<hash> <date> <subject>
   选项：① 不做了 ② 只补真增量（说明差在哪） ③ 远端做得不对，重做
   ```

   `stateReason` 为 `NOT_PLANNED` 时须明确区分——那是“决定不做”，不是“已经做完”。

## 失败降级

| 失败 | 处理 |
| --- | --- |
| 没有 `origin` remote | 跳过远端对齐，一行提示后继续 |
| `git fetch` 失败 | 跳过 git 历史检查，打印原因，继续执行 ① 与后续实施 |
| `issue-view` 失败 | 打印原因，按既有流程继续，不阻断 |

若实施后才发现与远端已合入实现重叠，先盘点双方独有与共有内容，提出增量保留方案并请用户确认；弃稿前打备份 tag。
