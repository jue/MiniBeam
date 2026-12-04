# MiniBeam（微束）

macOS 原生顶部菜单栏应用（SwiftUI + AppKit），面向使用远程 Linux 服务器 / 云开发机（VS Code Remote-SSH）编写 Taro、Uni-app 或原生微信小程序的 macOS 开发者。

屏蔽 `mutagen`、`ssh` 与微信开发者工具 CLI 的繁琐命令行操作，提供**一键单向镜像同步、自动拉起预览、状态可视化与异常自恢复**。

## 核心功能

- **轻量菜单栏 + 独立桌面控制台**：菜单栏保留极简快捷面板（356pt 宽，专注于状态查看、启停开关、一键微信预览与立即同步）；项目配置、运行日志与全局设置承载于独立原生桌面弹窗，切去终端或编辑器复制地址不会自动收起，打开期间支持 `⌘Tab` 切换、关闭后自动隐入菜单栏。
- **多项目管理**：支持 Taro / Uni-app / 原生 / 自定义预设，锁定 `one-way-replica` 单向镜像防止本地反向污染，自动解析 `~/.ssh/config`（含 `Include`）提供远程主机下拉选择。
- **Mutagen 同步引擎封装**：自动拉起 daemon、通过 `--label` 追踪配置签名（配置修改自动重建 session）、自适应轮询（弹窗打开 1~2s、收起 6s、全空闲暂停轮询）、支持 Flush 与优雅退出清理。
- **微信开发者工具联动**：首次同步进入 `watching` 且本地产物就绪后自动执行 `cli open --project`，内置中英文服务端口未开启识别与弹窗指引。
- **环境自检与运行日志**：自动检测 Mutagen / 微信 CLI，内置 SSH 免密与远程目录连通性测试，保留最近 200 条命令执行日志便于排障。
- **自动检查与一键升级**：后台静默检测 GitHub Releases 新版本并在菜单栏与控制台显示轻量 `Update` 提示，支持应用内下载、SHA-256 完整性校验与无缝替换重启（升级期间不中断后台同步会话）。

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
git tag v1.0.1
git push origin v1.0.1
```

也可以直接用 Xcode 打开 `Package.swift` 进行开发、调试与签名分发。
