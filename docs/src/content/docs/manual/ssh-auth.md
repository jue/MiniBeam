---
title: SSH 连接与认证方式
description: 支持 ~/.ssh/config 自动解析、粘贴 SSH 命令智能拆分，以及免密、密钥文件、密码三种认证模式。
---

MiniBeam 针对日常远程开发中的各种 SSH 场景做了深度适配，无论你使用云厂商跳板机、自定义端口还是本地密钥文件，都能快速接入。

## 智能输入解析

在「远程主机」输入框中，你既可以手动填写，也可以**直接从终端或文档中复制整条 SSH 命令粘贴进来**，MiniBeam 会自动拆分出**用户名**、**主机地址**和**端口**：

| 粘贴的原始内容 | 自动解析结果 |
| --- | --- |
| `ssh -p 2222 root@192.168.1.10` | 用户名 `root`，主机 `192.168.1.10`，端口 `2222` |
| `ssh -l ubuntu -p 2200 10.0.0.5` | 用户名 `ubuntu`，主机 `10.0.0.5`，端口 `2200` |
| `root@192.168.1.10:2222` | 用户名 `root`，主机 `192.168.1.10`，端口 `2222` |
| `ssh://dev@example.com:22022` | 用户名 `dev`，主机 `example.com`，端口 `22022` |
| `` `ssh dev-server` `` 或 `$ ssh dev-server` | 自动去除反引号和提示符，识别主机 `dev-server` |
| `[2001:db8::1]:2222` | 正确识别 IPv6 地址与端口 `2222` |

:::tip[粘贴 `ssh -L` 端口转发命令]
如果你的命令里带有 `-L` 端口映射参数（如 `ssh -N -L 3000:localhost:8080 -L 5173:localhost:5173 root@dev`），在下方「远程端口本地隧道」的端口输入框粘贴该命令即可一次性批量提取所有转发规则。详见 [远程端口本地隧道](../port-forwarding/)。
:::

## 自动读取 `~/.ssh/config`

MiniBeam 会自动解析你本机的 `~/.ssh/config` 文件，并递归支持其中的 `Include` 指令（例如 `~/.ssh/config.d/*`），在表单中提供下拉主机别名列表。

如果你平时已经通过 VS Code Remote-SSH 连接远程主机，通常直接选择对应的 Host 别名即可。

## 三种认证模式

### 1. 默认免密（推荐）

直接使用你本机 OpenSSH 与 `~/.ssh/config` 的默认配置（包括已加入 `ssh-agent` 的密钥与跳板机 `ProxyJump` 配置）。

如果你能在终端里直接无交互执行以下命令且不需要输入密码，说明「默认免密」模式可直接使用：

```bash
ssh -o BatchMode=yes <你的主机别名> exit
```

### 2. 密钥文件

为单个项目显式指定私钥文件路径（例如 `~/.ssh/id_ed25519_work`）。

- 如果私钥设置了加密密码（Passphrase），可在表单中填写，MiniBeam 会将其加密保存在本地安全凭据库中，后台同步时通过 `SSH_ASKPASS` 无感解锁。
- 注意私钥文件权限必须为 `600`，否则 OpenSSH 会拒绝使用。可执行：

```bash
chmod 600 ~/.ssh/your_private_key
```

### 3. 密码登录

适合临时测试机或不方便部署公钥的远程服务器。填入用户名、端口与密码即可连接。

:::note[服务端限制说明]
- 部分云主机在 `/etc/ssh/sshd_config` 中默认关闭了 `PasswordAuthentication`。若测试连接提示服务端已禁用密码登录，请改用「密钥文件」或「默认免密」方式。
- 如果服务器在 `sshd_config` 中关闭了 `AllowTcpForwarding no`，MiniBeam 的 [远程端口本地隧道](../port-forwarding/) 依然可以正常使用——底层通过远端 Mutagen Agent 在标准 SSH 会话通道内转发流量，不依赖 OpenSSH 原生 TCP 转发权限。
:::

## 凭据如何安全存储？

如果你使用了「密码登录」或为加密私钥填写了 Passphrase：

- 密码与私钥口令**绝不会**以明文形式写入 `config.json` 或任何临时脚本文件。
- MiniBeam 在 `~/Library/Application Support/MiniBeam/credentials/`（目录权限 `0700`）下维护了一个独立的本地 **AES-256-GCM 加密保险箱**（主密钥 `.vault.key` 与密文 `vault.enc` 均采用 `0600` 仅属主可读写权限）。
- 这种设计既保证凭据本地加密落盘，又避免了 ad-hoc 签名应用在版本升级后频繁触发 macOS Keychain 弹窗阻塞后台 Mutagen 进程的问题。
