# 个人基础设施与部署环境约定

记录跨项目共享的机器拓扑、容器镜像仓库与部署约定。仅在涉及个人服务器、极空间 / NAS、容器镜像仓库（如阿里云 ACR）或跨设备部署时读取。

## 边界与脱敏

- **严禁记录真实凭据**：密码、AccessKey、Token、私钥一律不写进本文件或技能正文；只记录环境变量名、`~/.coding-agent/config.env` 键名、SSH `Host` 别名或本机登录方式（如 `docker login` 交互登录、环境变量注入）。
- **仓库可见性提醒**：非公开内网地址、域名或个人命名空间仅在 `coding-agent-config` 为 GitHub Private 仓库时记录；若仓库为 Public，使用占位符代替。
- **职责分工**：本文件保存跨项目共享的环境事实与约束；多步可重复执行的部署操作流（如构建推镜像到 ACR 并拉取到极空间 NAS）沉淀为独立 `skills/<name>/SKILL.md`。

## 设备与架构约定

- 通过 `/remember` 补充各设备的用途、CPU 架构（如 Apple Silicon arm64 与 NAS 实际架构）、SSH 别名及常用目录约定。
- 从 Mac（arm64）构建镜像发往远程主机或 NAS 前，显式核实目标平台架构（如 `docker buildx build --platform linux/amd64` 或对应目标架构），避免推送后出现 `exec format error`。

## 容器镜像与 NAS 部署约定

- **镜像构建与推送**：明确镜像仓库、命名空间、标签规范（避免只覆盖 `latest` 导致难以回退）；构建前确认未将 `.env.local` 或凭据打进镜像层。
- **NAS 拉取与更新**：通过 `/remember` 或收编既有 NAS 部署技能（`/remember --adopt`）补充极空间 / NAS 上的容器目录结构、compose 文件位置、网络/端口约定与更新验证步骤。
