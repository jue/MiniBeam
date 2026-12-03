---
title: 微信开发者工具联动
description: 配置微信开发者工具 CLI 路径、开启服务端口，实现产物就绪自动拉起预览。
---

MiniBeam 可以自动调用微信开发者工具命令行（CLI）打开本地同步好的小程序目录，省去每次手动“导入项目”的步骤。

## 前提条件：开启微信开发者工具服务端口

微信开发者工具的 CLI 依赖本地 HTTP 服务端口通信，**默认是关闭的**。使用前请先开启一次：

1. 启动 **微信开发者工具**。
2. 点击顶部菜单栏 **设置** → **安全设置**。
3. 将 **服务端口** 切换为 **开启**。

:::tip[自动识别中英文报错]
如果你忘记开启服务端口，MiniBeam 在尝试拉起项目时会自动捕获微信 CLI 返回的中英文端口错误，并在界面中给出明确的操作引导，无需手动排查终端日志。
:::

## 自动拉起预览的触发时机

当项目配置中开启了「同步就绪后自动打开微信开发者工具」（默认开启）：

1. 启动项目同步后，MiniBeam 会等待 Mutagen 会话首次完成全量镜像并进入 **`watching`** 状态。
2. 同时确认本地预览目录已就绪（避免打开空目录导致微信开发者工具报错）。
3. 自动执行：

```bash
/Applications/wechatwebdevtools.app/Contents/MacOS/cli open --project <本地预览目录>
```

此后只要微信开发者工具保持开启，远程编译产生的任何文件变更在同步到本地后，微信开发者工具会自动监听磁盘变更并即时重新编译预览。

你也可以随时点击项目卡片上的「打开微信工具」按钮手动重新拉起对应项目窗口。

## 自定义微信开发者工具路径

默认 CLI 路径为：

```text
/Applications/wechatwebdevtools.app/Contents/MacOS/cli
```

如果你的微信开发者工具安装在非默认路径（例如测试版 `wechatwebdevtools-rc.app` 或安装在 `~/Applications`）：

1. 打开 MiniBeam **设置** 页面。
2. 在「微信开发者工具路径」中选择 `.app` 应用包或直接填入 CLI 路径。
3. 如果你选择的是 `.app` 包路径（例如 `/Applications/wechatwebdevtools.app`），MiniBeam 会自动规范化并补全为 `<bundle>.app/Contents/MacOS/cli`。
