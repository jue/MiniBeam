---
title: 从源码构建与发布
description: 在本地编译、运行单元测试、打包 .dmg 安装包，以及通过 GitHub Actions 发布新版本。
---

MiniBeam 基于 **Swift 6** 与 **Swift Package Manager** 构建，仓库结构清晰，可直接通过命令行脚本或 Xcode 开发调试。

## 环境要求

- **macOS 14.0+**（Apple Silicon / `arm64`）
- **Swift 6 工具链**（Xcode 16+ 或对应 Command Line Tools）
- 如需本地预览官网与文档站，还需 **Node.js 20+**

## 克隆仓库与构建命令

```bash
git clone https://github.com/jue/MiniBeam.git
cd MiniBeam
```

### 运行单元测试

```bash
./scripts/test.sh
```

### 编译并打包应用

```bash
# 编译并打包为 dist/MiniBeam.app（自动准备内置 Mutagen）
./scripts/bundle.sh release

# 生成可分发的 .dmg、.zip 与 SHA256SUMS.txt（输出至 dist/release/）
./scripts/package.sh

# 启动刚构建好的菜单栏应用
open dist/MiniBeam.app
```

你也可以直接用 Xcode 打开仓库根目录的 `Package.swift` 进行断点调试与签名开发。

## 发布新版本

仓库已配置自动化发布工作流 `.github/workflows/release.yml`。推送语义化版本标签即可在 GitHub Actions (`macos-15`) 上自动运行测试、打包 `.dmg` / `.zip` / `SHA256SUMS.txt` 并发布至 GitHub Releases：

```bash
git tag v1.2.0
git push origin v1.2.0
```

## 本地预览官网与说明书文档

官网与使用说明书位于仓库的 `docs/` 目录下，基于 **Astro + Starlight** 构建：

```bash
cd docs
npm install
npm run dev
```

打开浏览器访问 `http://localhost:4321/` 即可实时预览修改；执行 `npm run build` 生成静态产物至 `docs/dist/`。
