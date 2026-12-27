# review-loop · OpenCode 委派说明

实际运行时仅暴露 OpenCode 的 `task` 子 agent 工具（且无 Codex `collaboration.spawn_agent`、无 Antigravity `define_subagent` + `invoke_subagent`）时，走本入口。

## ① 平台首选编队

1. **读取共享资源**：读取 `~/.coding-agent/agents/code-reviewer.md`（重档另读 `code-reviewer-deep.md`）和 `~/.coding-agent/skills/review-loop/references/angles.md`。
2. **并行启动 reviewer**：主会话按 `SKILL.md` Step 3 档位表并行调用 `task` 工具，为每个角度起独立子 agent（①②③，重档另加 ④⑤）。
3. **每份委派 prompt 必须自带**：
   - 绝对仓库根路径（要求一切 git 命令带 `-C <根>`、读文件用绝对路径）；
   - 对应的 `agents/code-reviewer.md` 或 `agents/code-reviewer-deep.md` 正文；
   - `references/angles.md` 对应角度的逐字原文；
   - 已定设计前提与反例完整性硬要求；
   - **明确写死「只读不写：不修改任何文件、不提交、不再派生子 agent」**。
4. **属性如实声明**：独立 context 已保留；只读由任务书约束（不宣称工具强制只读）；若当前 `task` 工具无独立模型 / 思考档参数或未固定配置，在结果顶部如实注明模型与思考档跟随当前会话。

## 失败与降级（对应 `SKILL.md` Step 5）

- 若 `task` 调用实际失败或不在工具列表中，按 `SKILL.md` Step 5 逐档核验并附失败证据（先尝试其他可用通用子 agent 类型，确认均不可用才落到 ③ 主会话结构化自审）。
