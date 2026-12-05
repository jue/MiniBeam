---
title: 工作原理与安全架构
description: 深入了解 MiniBeam 的 Session 隔离策略、自适应轮询机制、配置文件与加密凭据存储位置。
---

本页介绍 MiniBeam 在底层如何管理 Mutagen 会话、SSH 运行时环境以及本地数据存储，方便进阶用户审计与排障。

## 核心同步机制

### 1. 命名空间隔离的 Mutagen Session

MiniBeam 为每个项目分配固定前缀的 Session 名称：

```text
minibeam-<项目UUID前8位小写>
```

所有列表查询、状态对账、清理与退出操作**只会作用于带 MiniBeam 命名空间与标签的会话**，绝不会误触你在终端中自行创建的其它 Mutagen 会话。

### 2. 配置签名（`syncSignature`）

MiniBeam 会对项目的不可变同步参数（远程主机、端口、用户名、认证方式、私钥路径、远程目录、本地目录、`one-way-replica` 模式、排序后的忽略规则）计算 SHA-256 摘要前 16 位十六进制字符作为签名，并在创建会话时写入 Mutagen `--label`。

当配置发生变化时，MiniBeam 检测到现有 Session 签名不匹配，会自动终止旧会话并重新创建，彻底避免“改了忽略规则或远程路径却没生效”的问题。

### 3. 托管 SSH 运行时（Managed SSH Config）

- 当项目使用 **默认免密** 且未覆盖用户名/私钥时，MiniBeam 直接透传主机端点给 Mutagen，完全复用你的 `~/.ssh/config`。
- 当项目使用 **密钥文件**、**密码登录** 或单独指定用户名时，MiniBeam 会为该项目生成隔离的托管 Host 别名（`minibeam-host-<id>`）及受控 `SSH_ASKPASS` 辅助流程，不修改你的 `~/.ssh/config`。

## 自适应低功耗轮询

为在“实时反馈”与“MacBook 续航”之间取得平衡，内置调度器 `PollingScheduler` 按当前状态自动切换刷新频率：

| 当前状态 | 轮询间隔 | 触发条件 |
| --- | --- | --- |
| **Fast** | `1.0 秒` | 菜单栏面板或桌面控制台窗口处于打开状态，且存在正在启动或同步中的项目 |
| **Normal** | `2.0 秒` | 菜单栏面板或桌面控制台窗口处于打开状态，所有活跃项目处于监听中（`watching`） |
| **Background** | `6.0 秒` | 面板与控制台窗口均已收起，且存在活跃项目（用于更新菜单栏图标状态） |
| **Suspended** | 暂停轮询 | 所有项目均处于空闲或停止状态 |

## 本地文件与数据目录

MiniBeam 产生的所有配置与凭据都存放在标准 macOS 用户目录下：

| 路径 | 用途 | 权限 / 安全说明 |
| --- | --- | --- |
| `~/Library/Application Support/MiniBeam/config.json` | 全局设置与项目列表配置 | JSON 格式，**不含任何密码或私钥口令** |
| `~/Library/Application Support/MiniBeam/credentials/` | 本地加密凭据保险箱 | 目录权限 `0700`；包含 `.vault.key`（256 位随机主密钥）与 `vault.enc`（AES-256-GCM 密文），文件权限均为 `0600` |
| `~/MiniBeam/<项目名>` | 默认本地小程序预览镜像目录 | 可在全局设置或单个项目配置中修改 |
