import Foundation

public enum MiniBeamError: Error, LocalizedError, Sendable, Equatable {
    case mutagenNotFound
    case mutagenDaemonFailed(String)
    case mutagenCommandFailed(command: String, message: String)
    case mutagenSessionHalted(status: String, detail: String?)
    case sshAuthFailed(host: String, detail: String?)
    case sshWrongPassword(host: String)
    case sshPasswordAuthDisabled(host: String)
    case sshKeyPermissionsTooOpen(path: String)
    case sshKeyPassphraseRequired(path: String?)
    case sshKeyNotFound(path: String)
    case sshHostUnreachable(host: String, detail: String?)
    case sshHostKeyVerificationFailed(host: String)
    case remoteDirectoryNotFound(host: String, path: String)
    case localDirectoryCreationFailed(path: String, detail: String)
    case localPortInUse(port: Int, detail: String?)
    case mutagenForwardHalted(port: Int, detail: String?)
    case weChatCLINotFound(path: String)
    case weChatServicePortDisabled
    case weChatOpenFailed(String)
    case processTimedOut(command: String, seconds: TimeInterval)
    case invalidConfiguration(String)
    case unknown(String)

    public var errorDescription: String? {
        switch self {
        case .mutagenNotFound:
            return "内置同步引擎不可用，请重新安装 MiniBeam 应用。"
        case .mutagenDaemonFailed(let detail):
            return "同步服务启动失败：\(detail)"
        case .mutagenCommandFailed(_, let message):
            return "同步操作失败：\(message)"
        case .mutagenSessionHalted(let status, let detail):
            if let detail, !detail.isEmpty {
                return "同步已中断 (\(status))：\(detail)"
            }
            return "同步已中断：\(status)"
        case .sshAuthFailed(let host, _):
            return "SSH 认证失败 (\(host))，请检查用户名、公钥配置或密钥密码。"
        case .sshWrongPassword(let host):
            return "SSH 密码认证失败 (\(host))，请检查用户名或密码是否正确。"
        case .sshPasswordAuthDisabled(let host):
            return "远程主机 \(host) 已禁用密码登录，请改用「密钥文件」或「默认免密」方式。"
        case .sshKeyPermissionsTooOpen(let path):
            return "私钥文件权限过于宽松 (\(path))，OpenSSH 已拒绝使用。请执行 chmod 600 修复权限。"
        case .sshKeyPassphraseRequired(let path):
            if let path, !path.isEmpty {
                return "私钥文件已加密 (\(path))，请填写正确的私钥密码（Passphrase）。"
            }
            return "私钥文件已加密，请填写正确的私钥密码（Passphrase）。"
        case .sshKeyNotFound(let path):
            return "找不到私钥文件 (\(path))，请确认路径是否存在。"
        case .sshHostUnreachable(let host, _):
            return "无法连接到远程主机 \(host)，请检查网络、VPN 或 Host 配置。"
        case .sshHostKeyVerificationFailed(let host):
            return "远程主机 \(host) 指纹未受信任，请先在终端执行 ssh \(host) 确认。"
        case .remoteDirectoryNotFound(_, let path):
            return "远程产物目录不存在 (\(path))，请先在远程启动编译（如 npm run dev）。"
        case .localDirectoryCreationFailed(let path, let detail):
            return "无法创建本地同步目录 (\(path))：\(detail)"
        case .localPortInUse(let port, let detail):
            if let detail, !detail.isEmpty {
                return "本地端口 \(port) 已被占用（\(detail)），无法建立隧道。"
            }
            return "本地端口 \(port) 已被其他程序占用，无法建立隧道。"
        case .mutagenForwardHalted(let port, let detail):
            if let detail, !detail.isEmpty {
                return "端口 \(port) 隧道已中断：\(detail)"
            }
            return "端口 \(port) 隧道已中断。"
        case .weChatCLINotFound(let path):
            return "未找到微信开发者工具 CLI (\(path))，请在设置中确认路径。"
        case .weChatServicePortDisabled:
            return "微信开发者工具服务端口未开启。"
        case .weChatOpenFailed(let detail):
            return "打开微信开发者工具失败：\(detail)"
        case .processTimedOut(let command, let seconds):
            return "命令执行超时 (\(Int(seconds))s)：\(command)"
        case .invalidConfiguration(let detail):
            return "配置无效：\(detail)"
        case .unknown(let detail):
            return detail
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .mutagenNotFound:
            return "请重新下载或重新构建完整的 MiniBeam.app 后再试。"
        case .sshAuthFailed(let host, _):
            return "确保终端执行 ssh -o BatchMode=yes \(host) exit 无需输入密码；若私钥设了密码，请执行 ssh-add --apple-use-keychain 或切换为「密钥文件」填写密码。"
        case .sshWrongPassword:
            return "确认远程服务器的用户名与密码无误，或改用 SSH 密钥文件认证。"
        case .sshPasswordAuthDisabled:
            return "在服务端 sshd_config 中开启 PasswordAuthentication，或在 MiniBeam 中改用「密钥文件」认证。"
        case .sshKeyPermissionsTooOpen(let path):
            return "在终端执行：chmod 600 \(SSHService.shellSingleQuote(path))"
        case .sshKeyPassphraseRequired:
            return "在项目配置中填写该私钥的解锁密码（Passphrase），或使用无密码的专用开发私钥。"
        case .sshKeyNotFound:
            return "重新选择本地存在的私钥文件（通常位于 ~/.ssh/ 目录）。"
        case .remoteDirectoryNotFound:
            return "在远程开发机运行对应框架的编译命令生成产物目录后，点击重试。"
        case .localPortInUse(let port, _):
            let suggested = port < 65535 ? port + 1 : 8080
            return "请关闭本机占用 \(port) 端口的程序，或在配置中将本地端口改为其他空闲端口（如 \(suggested)）。"
        case .mutagenForwardHalted:
            return "请检查网络连接或远程 SSH 服务状态后重试。"
        case .weChatServicePortDisabled:
            return "打开微信开发者工具 -> 设置 -> 安全设置 -> 开启「服务端口」，然后再试。"
        default:
            return nil
        }
    }

    public var isWeChatPortError: Bool {
        if case .weChatServicePortDisabled = self { return true }
        return false
    }
}
