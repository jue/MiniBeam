---
title: 常见问题与故障排查
description: 快速定位并解决首次启动提示、SSH 认证失败、远程目录缺失与微信开发者工具端口错误。
---

以下整理了使用 MiniBeam 过程中最常见的问题与对应解决方案。如仍无法定位，建议打开桌面控制台窗口的 **运行日志** 页面（或点击菜单栏面板底部的终端图标）查看最近 200 条命令输出。

## 安装与启动

### 双击打开提示“MiniBeam.app 已损坏”或“无法验证开发者”

这是因为当前开源版本使用本地 ad-hoc 签名（暂未接入 Apple 公证），macOS 会拦截从浏览器下载的未公证应用。执行一次以下命令移除隔离属性即可：

```bash
xattr -cr /Applications/MiniBeam.app
```

### 提示“内置同步引擎不可用”

说明应用包内缺失嵌入式 Mutagen 二进制或文件损坏。请从 [GitHub Releases](https://github.com/jue/MiniBeam/releases/latest) 重新下载完整 `.dmg` 覆盖安装，或检查是否在全局设置中误填了无效的「自定义 Mutagen 路径」。

---

## SSH 连接与认证

### SSH 认证失败（默认免密模式）

先在本地终端执行以下无交互命令验证免密登录是否正常：

```bash
ssh -o BatchMode=yes <你的主机名或别名> exit
```

- 如果该命令提示输入密码，请检查 `~/.ssh/config` 与服务端 `~/.ssh/authorized_keys`。
- 如果你的私钥设置了密码（Passphrase），可以执行一次 `ssh-add --apple-use-keychain ~/.ssh/your_key` 将其加入系统代理，或者在 MiniBeam 项目配置中切换为 **密钥文件** 并填写 Passphrase。

### 提示“私钥文件权限过于宽松”

OpenSSH 要求私钥文件仅当前用户可读。执行以下命令修复后重试：

```bash
chmod 600 ~/.ssh/你的私钥文件名
```

### 提示“远程主机指纹未受信任（Host key verification failed）”

首次连接一台新服务器或服务器重装系统后，OpenSSH 会要求人工确认主机指纹。在本地终端先手动连接一次并输入 `yes` 即可：

```bash
ssh <你的主机名或IP>
```

### 提示“远程主机已禁用密码登录”

目标服务器在 `/etc/ssh/sshd_config` 中设置了 `PasswordAuthentication no`。推荐将你的公钥添加到远程 `~/.ssh/authorized_keys` 后，在 MiniBeam 中改用 **密钥文件** 或 **默认免密** 方式。

---

## 同步与远程目录

### 提示“远程产物目录不存在”

MiniBeam 同步的是编译输出目录（例如 Taro 的 `dist` 或 Uni-app 的 `dist/dev/mp-weixin`）。请先在远程开发机运行对应的开发编译命令（如 `npm run dev:weapp`），等待产物目录生成后再点击重试。

### 为什么我修改了本地预览目录里的文件，过一会儿被还原了？

这是符合预期的行为。MiniBeam 强制锁定 `one-way-replica` 单向镜像模式，始终以远程开发机产物为准，防止本地工具缓存反向污染远程代码库。所有业务代码修改请在远程开发机完成。

---

## 微信开发者工具联动

### 提示“微信开发者工具服务端口未开启”

1. 打开 **微信开发者工具**。
2. 进入顶部菜单 **设置** → **安全设置**。
3. 开启 **服务端口**。
4. 回到 MiniBeam 点击重试或点击卡片上的「打开微信工具」。

### 提示“未找到微信开发者工具 CLI”

请确认本机已安装微信开发者工具。如果安装位置不是默认的 `/Applications/wechatwebdevtools.app`，请打开 MiniBeam 桌面控制台的 **全局设置**，重新指定 `.app` 路径或 `Contents/MacOS/cli` 路径。
