---
title: 工作原理与安全架构
description: 深入了解 MiniBeam 的文件镜像与端口转发 Session 隔离、双栈端口预检、自适应轮询机制与加密凭据存储位置。
---

本页介绍 MiniBeam 在底层如何统一编排 Mutagen 文件同步与端口转发会话、双栈端口可用性检测、SSH 运行时环境以及本地数据存储，方便进阶用户审计与排障。

## 核心同步与隧道架构

### 1. 命名空间隔离的 Mutagen Session

MiniBeam 为每个项目的文件同步与每条端口转发规则分配确定性的命名空间前缀：

```text
# 文件单向镜像会话（mutagen sync）
minibeam-<项目UUID前8位小写>

# 端口转发隧道会话（mutagen forward）
minibeam-fwd-<项目UUID前8位小写>-<规则UUID前8位小写>
```

所有列表查询、状态对账、清理与退出操作**只会作用于带 MiniBeam 命名空间前缀与专属标签的会话**，绝不会误触你在终端中自行创建的其它 Mutagen 会话。在 **仅端口隧道**（`portOnly`）模式下，协调器完全跳过文件同步会话与本地文件夹创建，仅维护 `minibeam-fwd-*` 转发会话。

### 2. 双配置签名与局部热对账（`syncSignature` & `forwardSignature`）

MiniBeam 将不可变参数的 SHA-256 摘要前 16 位十六进制字符写入 Mutagen `--label minibeam-sig=<签名>`：

- **`syncSignature`（文件镜像签名）**：由远程主机、SSH 端口、用户名、认证方式、私钥路径、远程目录、本地目录、`one-way-replica` 模式及排序后的忽略规则计算得出。
- **`forwardSignature`（单规则端口隧道签名）**：每条 `PortForwardRule` 独立计算，覆盖远程 SSH 连接参数、远端目标地址（`remoteHost`，默认 `127.0.0.1`）、远程端口、本地绑定地址（`127.0.0.1` 或 `0.0.0.0`）与本地端口。

当你修改配置并保存时，协调器 `SyncCoordinator` 会按签名逐一比对：若仅新增、停用或修改了某一条端口规则，**只会单独创建、终止或重建对应的 `minibeam-fwd-*` 会话**，正在运行的文件镜像会话与其他未变更的端口隧道全程零中断。

### 3. `mutagen forward` 传输韧性与 `AllowTcpForwarding` 兼容

端口隧道基于内置 `mutagen forward` 构建（源端点 `tcp:<127.0.0.1|0.0.0.0>:<localPort>`，目标端点 `<sshHost>:tcp:<remoteHost>:<remotePort>`）：

- **休眠与切网自动重连**：Mac 合盖休眠唤醒、Wi-Fi 热点切换或网络抖动后，守护进程会自动重连远端 Agent 恢复转发，无需手动重启隧道。
- **跨退出与升级存活**：选择「保留后台同步」退出主程序或执行应用内原地更新重启期间，后台 Mutagen 守护进程持续托管所有同步与转发连接，重启后 UI 自动按名称与签名无感接管状态。
- **无视服务端 `AllowTcpForwarding no`**：流量由远端用户态 Mutagen Agent 在标准 SSH 会话通道内多路复用转发，不依赖 OpenSSH 的 `-L` `direct-tcpip` 通道，即使加固服务器关闭了 `AllowTcpForwarding` 也可正常使用。

### 4. 双栈本地端口冲突预检与故障隔离（`PortAvailabilityChecker`）

在 macOS 上，`localhost` 默认同时解析至 IPv6 `::1` 与 IPv4 `127.0.0.1`。如果本机已有前端工具（如 Vite / Next.js）仅在 `[::1]:5173` 上监听，单纯在 `127.0.0.1:5173` 执行 `bind()` 不会报错，但浏览器访问 `http://localhost:5173` 时流量会被 `[::1]:5173` 优先截获，导致“隧道显示正常却连到了本地旧服务”的隐蔽故障。

为此，MiniBeam 在创建或恢复每条端口隧道前都会运行 `PortAvailabilityChecker` 三步预检：

1. 非阻塞探测 `127.0.0.1:<localPort>` 是否已有活跃 TCP 监听；
2. 非阻塞探测 `[::1]:<localPort>` 是否已有活跃 TCP 监听；
3. 在目标绑定地址（`127.0.0.1` 或 `0.0.0.0`）执行真实 Socket `bind` 探测（识别 `EADDRINUSE` 占用或 `1024` 以下特权端口 `EACCES` 权限不足）。

**严格故障隔离**：若某条端口预检未通过，仅将该条隧道标记为 `localPortInUse` 异常并提示可用替代端口，**绝不阻塞同一项目的文件单向镜像同步，也不会影响其余正常端口规则的启动**。

### 5. 托管 SSH 运行时（Managed SSH Config）

文件同步与端口隧道共享同一套 `SSHRuntimeManager`：

- 当项目使用 **默认免密** 且未覆盖用户名/私钥时，MiniBeam 直接透传主机端点给 Mutagen，完全复用你的 `~/.ssh/config`（含 `Include` 与 `ProxyJump`）。
- 当项目使用 **密钥文件**、**密码登录** 或单独指定用户名时，MiniBeam 会为该项目生成隔离的托管 Host 别名（`minibeam-host-<id>`）及受控 `SSH_ASKPASS` 辅助流程，不修改你的 `~/.ssh/config`。

## 自适应低功耗轮询

为在“实时反馈”与“MacBook 续航”之间取得平衡，内置调度器 `PollingScheduler` 根据文件同步与端口隧道的聚合活跃状态自动切换刷新频率：

| 当前状态 | 轮询间隔 | 触发条件 |
| --- | --- | --- |
| **Fast** | `1.0 秒` | 菜单栏面板或桌面控制台窗口处于打开状态，且存在正在启动、同步中或重连中的会话 |
| **Normal** | `2.0 秒` | 菜单栏面板或桌面控制台窗口处于打开状态，所有活跃会话处于稳定监听（`watching`）或转发（`forwarding`）状态 |
| **Background** | `6.0 秒` | 面板与控制台窗口均已收起，且存在活跃同步或隧道项目（用于更新菜单栏图标状态） |
| **Suspended** | 暂停轮询 | 所有项目均处于空闲或停止状态 |

## 本地文件与数据目录

MiniBeam 产生的所有配置、引擎状态与凭据都存放在标准 macOS 用户目录下：

| 路径 | 用途 | 权限 / 安全说明 |
| --- | --- | --- |
| `~/Library/Application Support/MiniBeam/config.json` | 全局设置、项目列表与端口规则配置 | JSON 格式，**不含任何密码或私钥口令** |
| `~/Library/Application Support/MiniBeam/credentials/` | 本地加密凭据保险箱 | 目录权限 `0700`；包含 `.vault.key`（256 位随机主密钥）与 `vault.enc`（AES-256-GCM 密文），文件权限均为 `0600` |
| `~/Library/Application Support/MiniBeam/mutagen/` | 内置 Mutagen 引擎独立数据目录 | 隔离存放守护进程套接字与会话元数据，不污染系统全局 `~/.mutagen` |
| `~/MiniBeam/<项目名>` | 默认本地小程序预览镜像目录 | 可在全局设置或单个项目配置中修改；**仅端口隧道** 项目不会创建此目录 |
