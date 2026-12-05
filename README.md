# MiniBeam（微束）

macOS 原生顶部菜单栏应用（SwiftUI + AppKit），面向使用远程 Linux 服务器 / 云开发机（VS Code Remote-SSH / Cursor Remote-SSH）编写 Taro、Uni-app、原生微信小程序及全栈 Web 服务的 macOS 开发者。

屏蔽 `mutagen`、`ssh -L` 与微信开发者工具 CLI 的繁琐命令行操作，提供**一键单向镜像同步、远程端口本地隧道（`localhost:端口` / `仅端口隧道`）、局域网手机真机联调、自动拉起预览、状态可视化与异常自恢复**。

## 核心功能

- **轻量菜单栏 + 独立桌面控制台**：菜单栏保留极简快捷面板（356pt 宽，专注于状态查看、启停开关、一键微信预览、实时端口胶囊跳转与立即同步）；项目配置、运行日志与全局设置承载于独立原生桌面弹窗，切去终端或编辑器复制地址不会自动收起，打开期间支持 `⌘Tab` 切换、关闭后自动隐入菜单栏。
- **5 种项目模式（含「仅端口隧道」）**：支持 **Taro** / **Uni-app** / **原生小程序** / **自定义** / **仅端口隧道** 5 种预设。既可在同步项目中附带 0..N 条端口规则实现「产物镜像 + 接口联调」一步到位，也可使用 **仅端口隧道** 模式免目录映射 `3000`、`5173`、`8080`、`10086`、`3306`、`5432`、`6379` 等远程端口；文件同步锁定 `one-way-replica` 单向镜像防止本地反向污染，自动解析 `~/.ssh/config`（含 `Include`）并支持免密、密钥文件（含口令）与密码登录。
- **远程端口本地隧道与真机联调**：基于内置 `mutagen forward` 将远程 API、H5 开发服务器、容器内网地址或数据库端口安全映射到本机 `localhost:端口`。支持 `:3000` / `:5173` / `:8080` / `:10086` 一键预设、粘贴 `3000:8080` 或完整 `ssh -L` 命令自动拆解、Mac 休眠/切网自动重连、不受服务端 `AllowTcpForwarding no` 限制、`127.0.0.1` + `[::1]` 双栈本地端口冲突预检与单规则故障隔离，以及可选 **`0.0.0.0` 局域网访问**（自动展示 `http://<Mac局域网IP>:<端口>` 供同一 Wi-Fi 手机扫码真机调试）。
- **Mutagen 引擎深度封装**：自动拉起 daemon、通过 `--label` 分别追踪文件同步（`syncSignature`）与单条端口规则（`forwardSignature`）配置签名实现局部无感热对账、自适应低功耗轮询（弹窗打开 1~2s、收起 6s、全空闲暂停轮询）、支持强制 Flush 与优雅退出清理。
- **微信开发者工具联动**：首次同步进入 `watching` 且本地产物就绪后自动执行 `cli open --project`，内置中英文服务端口未开启识别与操作指引。
- **环境自检与运行日志**：自动检测 Mutagen / 微信 CLI，内置 SSH 连通性与远程目录测试，支持按项目/主机/端口号筛选检索，保留最近 200 条命令执行日志便于排障。
- **自动检查与一键升级**：后台静默检测 GitHub Releases 新版本并在菜单栏与控制台显示轻量 `Update` 提示，支持应用内下载、SHA-256 完整性校验与无缝替换重启（升级期间不中断后台文件同步与端口隧道会话）。

## 文档与使用指南

完整使用手册位于 [`docs/`](docs/) 目录，涵盖：

- [简介与适用场景](docs/src/content/docs/guides/introduction.md) · [安装与首次启动](docs/src/content/docs/guides/installation.md) · [3 分钟快速开始](docs/src/content/docs/guides/quick-start.md)
- [项目配置与框架预设](docs/src/content/docs/manual/projects.md) · [远程端口本地隧道](docs/src/content/docs/manual/port-forwarding.md) · [SSH 连接与认证方式](docs/src/content/docs/manual/ssh-auth.md)
- [微信开发者工具联动](docs/src/content/docs/manual/wechat-devtools.md) · [菜单栏面板与桌面控制台](docs/src/content/docs/manual/menubar-and-settings.md)
- [工作原理与安全架构](docs/src/content/docs/reference/architecture.md) · [常见问题与故障排查](docs/src/content/docs/reference/troubleshooting.md) · [从源码构建与发布](docs/src/content/docs/reference/development.md)

## 下载与安装

前往 [GitHub Releases](https://github.com/jue/MiniBeam/releases) 下载最新版本的 Apple Silicon (`arm64`) 安装包（支持 macOS 14.0+，已内置精简版 Mutagen 引擎，开箱即用）：

- `MiniBeam-<version>-macos-arm64.dmg`：推荐，双击打开后将 `MiniBeam.app` 拖入 `Applications`。
- `MiniBeam-<version>-macos-arm64.zip`：便携压缩包，解压后即可运行。
- `SHA256SUMS.txt`：构建产物 SHA-256 校验值。

此外，每次推送至 `main` 分支也会通过 [GitHub Actions](https://github.com/jue/MiniBeam/actions) 自动构建并归档最新产物（Artifact），可直接下载尝鲜。

> **首次启动提示**：当前版本使用本地 ad-hoc 签名（暂未公证），如果从浏览器下载后首次打开遇到“已损坏”或“无法验证开发者”提示，可在终端执行一次：
>
> ```bash
> xattr -cr /Applications/MiniBeam.app
> ```

## 构建与运行

需要 macOS 14.0+ 及 Swift 6 工具链：

```bash
# 运行核心引擎单元测试
./scripts/test.sh

# 编译并打包为 dist/MiniBeam.app
./scripts/bundle.sh release

# 生成可分发的 .dmg、.zip 与 SHA256SUMS.txt（输出至 dist/release/）
./scripts/package.sh

# 启动菜单栏应用
open dist/MiniBeam.app
```

### 发布新版本

推送语义化版本标签即可触发 GitHub Actions 自动测试、打包并发布至 GitHub Releases：

```bash
git tag v1.2.0
git push origin v1.2.0
```

也可以直接用 Xcode 打开 `Package.swift` 进行开发、调试与签名分发。
