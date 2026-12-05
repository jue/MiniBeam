---
title: 安装与首次启动
description: 下载 MiniBeam macOS 安装包、验证校验值并处理首次打开时的系统安全提示。
---

MiniBeam 为 **macOS 14.0+**（Apple Silicon / M 系列芯片）提供开箱即用的预编译安装包，已内置精简版 Mutagen 同步引擎，无需预先通过 Homebrew 安装 `mutagen`。

## 1. 下载安装包

前往 [GitHub Releases](https://github.com/jue/MiniBeam/releases/latest) 下载最新版本：

- **`MiniBeam-<version>-macos-arm64.dmg`**（推荐）：双击挂载镜像后，将 `MiniBeam.app` 拖入 `Applications`（应用程序）文件夹即可。
- **`MiniBeam-<version>-macos-arm64.zip`**：便携压缩包，解压后可直接将 `MiniBeam.app` 移动到 `Applications` 运行。
- **`SHA256SUMS.txt`**：用于校验下载文件完整性。

如需校验安装包 SHA-256，可在下载目录执行：

```bash
shasum -a 256 -c SHA256SUMS.txt
```

:::tip[尝鲜构建产物]
除正式 Release 外，每次推送至 `main` 分支都会通过 [GitHub Actions](https://github.com/jue/MiniBeam/actions) 自动构建并归档最新 Artifact，供提前体验新特性。
:::

## 2. 首次启动安全提示（必读）

当前开源版本使用本地 **ad-hoc 签名**（暂未接入 Apple Developer 公证）。从浏览器下载的安装包会被 macOS 加上 `com.apple.quarantine` 隔离属性，首次双击打开时可能会提示：

- “**MiniBeam.app 已损坏，无法打开**”
- 或 “**无法验证开发者**”

在终端执行一次以下命令清除隔离标记，然后重新打开即可：

```bash
xattr -cr /Applications/MiniBeam.app
```

:::note[为什么安全？]
MiniBeam 所有源码与构建脚本完全公开在 GitHub 仓库中，所有 Release 均由 GitHub Actions 在干净的 `macos-15` 环境中直接编译发布。你也可以参考 [从源码构建与发布](../../reference/development/) 在本机自行编译。
:::

## 3. 启动后在哪里找到 MiniBeam？

MiniBeam 采用**顶部菜单栏常驻 + 独立桌面控制台窗口**双形态运行：

- **首次启动（尚未添加项目时）**：会自动弹出**桌面控制台窗口**，引导你配置第一个远程同步项目，同时可直观查看内置同步引擎与微信开发者工具 CLI 的就绪状态。
- **顶部菜单栏图标**：常驻于屏幕右上角 macOS 菜单栏。左键点击展开轻量快捷面板（启停开关、一键微信预览、端口胶囊跳转、立即同步），点击右上角 **控制台** 或 **+** 可随时唤起桌面主窗口。
- **窗口与后台关系**：桌面控制台窗口打开期间支持 `⌘Tab` 切换并显示 Dock 图标；点击左上角关闭按钮（或按 `⌘W`）仅隐藏窗口与 Dock 图标，后台同步与端口隧道继续在菜单栏静默运行。

## 4. 后续版本升级

MiniBeam 内置了基于 GitHub Releases 的**自动更新检测与一键原地升级**功能：

- 后台驻留期间会自动静默检测新版本；有更新时，菜单栏快捷面板、控制台侧边栏及设置页会展示轻量 `Update` 提醒。
- 点击**「一键下载并升级」**即可在应用内完成 `.zip` 更新包下载、`SHA256SUMS.txt` 完整性校验、代码签名验证与原地自动重启替换（无需再次手动执行 `xattr -cr`，且升级重启期间正在运行的后台同步任务与端口隧道不会中断）。
- 你也可以随时通过菜单栏右键菜单「检查更新…」或「全局设置 → 版本与软件更新」手动检查。
