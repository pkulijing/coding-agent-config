# 个人基础设施与部署环境通用约定

本文件位于公开仓，仅存放跨项目通用的容器构建、跨架构与凭据脱敏原则，**不写入任何个人或公司私有地址、域名、命名空间或内网路径**。

> **私有叠加层**：若本机已挂载 `~/.coding-agent/private-repo/playbooks/infra.md`，在涉及个人服务器、极空间 / NAS、阿里云 ACR 或跨设备部署时，必须一并读取该文件获取真实的设备拓扑、仓库地址与目录约定。

## 边界与脱敏

- **严禁记录真实凭据**：密码、AccessKey、Token、私钥一律不写进任何仓库（含私有叠加仓）；只记录环境变量名、`~/.coding-agent/config.env` 键名、SSH `Host` 别名或本机登录方式（如 `docker login` 交互登录、环境变量注入）。
- **公私物理隔离**：涉及私有 ACR 命名空间、内网地址、极空间目录、公司内部环境的经验与部署流，统一写入 `~/.coding-agent/private-repo`（通过 `/remember` 分流），严禁写入公开仓 `coding-agent-config`。
- **职责分工**：`playbooks/` 保存跨项目共享的环境事实与约束；多步可重复执行的部署操作流沉淀为独立 `skills/<name>/SKILL.md`（私有部署流放 `~/.coding-agent/private-repo/skills/`）。

## 通用跨设备与容器约定

- **跨架构镜像构建**：从 Apple Silicon（arm64）Mac 构建镜像发往 x86/arm 远程主机或 NAS 前，显式核实目标平台架构（如 `docker buildx build --platform linux/amd64` 或目标主机实际架构），避免推送后出现 `exec format error`。
- **镜像标签与层安全**：使用可回退的版本或提交标签（避免只覆盖 `latest`）；构建前确认 `.dockerignore` 已排除 `.env.local` 与本地凭据，避免打进镜像层。
- **NAS 拉取与更新验证**：在目标机更新容器后核实镜像 digest / 版本标签、挂载卷、端口与健康状态，不把拉取命令退出码 0 单独当成服务可用证明。
