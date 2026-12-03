---
title: 项目配置与框架预设
description: 详细了解 MiniBeam 的多项目管理、框架默认路径、单向同步模式与忽略规则。
---

MiniBeam 支持同时管理多个远程小程序项目，每个项目拥有独立的 Mutagen Session、本地预览目录与忽略规则，互不干扰。

## 框架预设

创建项目时可以选择以下 4 种预设，用于提供默认远程目录提示与视觉标签区分：

| 框架类型 | 默认远程产物路径提示 | 常见说明 |
| --- | --- | --- |
| **Taro** | `/workspace/app/dist` | 对应 `taro build --type weapp --watch` 输出目录 |
| **Uni-app** | `/workspace/app/dist/dev/mp-weixin` | 对应 Vite/CLI 版 Uni-app 微信小程序开发模式产物 |
| **原生小程序** | `/workspace/app` | 直接同步包含 `app.json` / `project.config.json` 的项目目录 |
| **自定义** | `/workspace/app/dist` | 适用于自研构建工具、Monorepo 子包等自定义路径 |

## 本地预览目录与智能命名

- 默认根目录为 `~/MiniBeam`，可在 **设置** 中修改为任意目录。
- 当你填写或粘贴远程路径（例如 `/home/dev/mall-app/dist/dev/mp-weixin`）时，MiniBeam 会自动跳过 `dist`、`build`、`dev`、`prod`、`release`、`mp-weixin`、`miniprogram`、`unpackage`、`weapp`、`output` 等通用构建段，智能推断出 `mall-app` 作为建议项目名与本地目录名 `~/MiniBeam/mall-app`。
- 粘贴路径时如果带有 Finder“拷贝路径名称”或终端复制产生的首尾单引号、双引号、反引号或换行符，MiniBeam 会自动清理。

## 为什么锁定 `one-way-replica` 单向镜像？

MiniBeam 将所有项目的同步模式锁定为 Mutagen 的 **`one-way-replica`**（单向只读副本）：

- **远程 → 本地完全镜像**：远程新增、修改、删除的文件都会准确同步到本地。
- **本地修改绝不回传**：微信开发者工具经常会在项目目录下改写 `project.private.config.json` 或写入临时缓存。单向镜像模式保证了本地变化永远不会反向污染你的远程 Git 工作区。

:::caution[不要在本地预览目录直接改业务代码]
由于采用了 `one-way-replica`，你在本地预览目录手工修改的代码在下次同步或 Flush 时会被远程版本覆盖。请始终在远程开发机编辑源码。
:::

## 默认忽略规则

每个项目默认忽略以下无需同步到微信开发者工具的文件，以降低 I/O 开销并提升同步速度：

```text
.git
.DS_Store
*.map
```

你可以在项目编辑表单中按需追加自定义忽略项（例如 `node_modules`、`*.log` 等）。

## 配置变更与自动重建 Session

每个项目都会根据核心不可变参数（远程主机、端口、用户名、认证方式、私钥路径、远程目录、本地目录、同步模式、忽略列表）计算一个 16 位十六进制 **配置签名（`syncSignature`）** 并写入 Mutagen Session 的 `--label` 中。

当你编辑项目并修改了上述任意参数后，下次启动或对账时 MiniBeam 会自动识别签名变化，安全终止旧 Session 并用新参数重建，无需你手动执行命令行清理。
