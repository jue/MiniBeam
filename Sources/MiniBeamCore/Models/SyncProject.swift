import CryptoKit
import Foundation

public enum FrameworkType: String, Codable, CaseIterable, Sendable, Identifiable {
    case taro
    case uniapp
    case native
    case custom
    case portOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .taro: return "Taro"
        case .uniapp: return "Uni-app"
        case .native: return "原生小程序"
        case .custom: return "自定义"
        case .portOnly: return "仅端口隧道"
        }
    }

    public var requiresFileSync: Bool {
        self != .portOnly
    }

    public var defaultRemoteDistHint: String {
        switch self {
        case .taro: return "/workspace/app/dist"
        case .uniapp: return "/workspace/app/dist/dev/mp-weixin"
        case .native: return "/workspace/app"
        case .custom: return "/workspace/app/dist"
        case .portOnly: return ""
        }
    }

    public var defaultIgnoreRules: [String] {
        [".git", ".DS_Store", "*.map"]
    }
}

public enum SSHAuthMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case sshConfig
    case privateKey
    case password

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sshConfig: return "默认免密"
        case .privateKey: return "密钥文件"
        case .password: return "密码登录"
        }
    }
}

public struct RemoteConfig: Codable, Sendable, Equatable {
    public var host: String
    public var username: String?
    public var port: Int?
    public var authMode: SSHAuthMode
    public var identityFilePath: String?
    public var distPath: String

    private enum CodingKeys: String, CodingKey {
        case host
        case username
        case port
        case authMode
        case identityFilePath
        case distPath
    }

    public init(
        host: String,
        username: String? = nil,
        port: Int? = nil,
        authMode: SSHAuthMode = .sshConfig,
        identityFilePath: String? = nil,
        distPath: String
    ) {
        self.host = host
        self.username = username
        self.port = port
        self.authMode = authMode
        self.identityFilePath = identityFilePath
        self.distPath = distPath
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.host = try container.decode(String.self, forKey: .host)
        self.username = try container.decodeIfPresent(String.self, forKey: .username)
        self.port = try container.decodeIfPresent(Int.self, forKey: .port)
        self.authMode = try container.decodeIfPresent(SSHAuthMode.self, forKey: .authMode) ?? .sshConfig
        self.identityFilePath = try container.decodeIfPresent(String.self, forKey: .identityFilePath)
        self.distPath = try container.decode(String.self, forKey: .distPath)
    }

    public var trimmedHost: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var trimmedUsername: String? {
        guard let username else { return nil }
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Valid TCP port (1...65535) if configured; otherwise `nil`.
    public var validPort: Int? {
        guard let port, (1...65535).contains(port) else { return nil }
        return port
    }

    public var trimmedIdentityFilePath: String? {
        guard let identityFilePath else { return nil }
        let trimmed = identityFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public var expandedIdentityFilePath: String? {
        guard let trimmed = trimmedIdentityFilePath else { return nil }
        return (trimmed as NSString).expandingTildeInPath
    }

    public var trimmedDistPath: String {
        distPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Combines `username` and `host` unless `trimmedHost` already contains an explicit `user@` prefix.
    public var effectiveUserHost: String {
        let hostValue = trimmedHost
        guard !hostValue.isEmpty else { return "" }
        if hostValue.contains("@") {
            return hostValue
        }
        if let user = trimmedUsername {
            return "\(user)@\(hostValue)"
        }
        return hostValue
    }

    /// Effective SSH username, preferring inline `user@host` if present, otherwise `trimmedUsername`.
    public var effectiveUsername: String? {
        let hostValue = trimmedHost
        if let atIndex = hostValue.firstIndex(of: "@") {
            let inlineUser = String(hostValue[..<atIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !inlineUser.isEmpty {
                return inlineUser
            }
        }
        return trimmedUsername
    }

    /// Bare hostname or IP (without `user@` prefix and without IPv6 brackets), suitable for SSH `HostName`.
    public var bareHostName: String {
        let hostValue = trimmedHost
        let hostPart: String
        if let atIndex = hostValue.firstIndex(of: "@") {
            hostPart = String(hostValue[hostValue.index(after: atIndex)...])
        } else {
            hostPart = hostValue
        }
        if hostPart.hasPrefix("["), hostPart.hasSuffix("]"), hostPart.count > 2 {
            return String(hostPart.dropFirst().dropLast())
        }
        return hostPart
    }

    /// Human-friendly SSH host display without remote path: `[user@]host[:port]`.
    public var sshDisplayEndpoint: String {
        let formattedHost = Self.formatHostForMutagen(effectiveUserHost)
        if let validPort {
            return "\(formattedHost):\(validPort)"
        }
        return formattedHost
    }

    /// Human-friendly endpoint display for UI cards: `[user@]host[:port][:path]`.
    public var displayEndpoint: String {
        if trimmedDistPath.isEmpty {
            return sshDisplayEndpoint
        }
        return "\(sshDisplayEndpoint):\(trimmedDistPath)"
    }

    /// Whether this remote requires a MiniBeam-managed SSH config host alias and wrapper.
    public var needsManagedSSHConfig: Bool {
        authMode != .sshConfig
            || (trimmedUsername != nil && !trimmedHost.contains("@"))
            || trimmedIdentityFilePath != nil
    }

    /// Deterministic SSH config `Host` alias for a project managed by MiniBeam.
    public func managedHostAlias(for projectID: UUID) -> String {
        "minibeam-host-\(projectID.uuidString.prefix(8).lowercased())"
    }

    /// Mutagen SSH endpoint format: `[user@]host[:port]:path` (with IPv6 literals bracketed).
    public var mutagenEndpoint: String {
        let formattedHost = Self.formatHostForMutagen(effectiveUserHost)
        if let validPort {
            return "\(formattedHost):\(validPort):\(trimmedDistPath)"
        }
        return "\(formattedHost):\(trimmedDistPath)"
    }

    /// Endpoint passed to Mutagen: uses the managed host alias when custom auth/identity/username is active.
    public func mutagenEndpoint(for projectID: UUID) -> String {
        if needsManagedSSHConfig {
            return "\(managedHostAlias(for: projectID)):\(trimmedDistPath)"
        }
        return mutagenEndpoint
    }

    /// Remote TCP forwarding endpoint passed to `mutagen forward create`:
    /// `minibeam-host-<id>:tcp:<targetHost>:<remotePort>` or `[user@]host[:sshPort]:tcp:<targetHost>:<remotePort>`.
    public func mutagenForwardEndpoint(
        for projectID: UUID,
        remoteTargetHost: String = "127.0.0.1",
        remotePort: Int
    ) -> String {
        let trimmedTarget = remoteTargetHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTarget = trimmedTarget.isEmpty ? "127.0.0.1" : trimmedTarget
        let formattedTarget = Self.formatTCPHost(effectiveTarget)
        let tcpEndpoint = "tcp:\(formattedTarget):\(remotePort)"

        if needsManagedSSHConfig {
            return "\(managedHostAlias(for: projectID)):\(tcpEndpoint)"
        }
        return "\(sshDisplayEndpoint):\(tcpEndpoint)"
    }

    public static func formatTCPHost(_ host: String) -> String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "127.0.0.1" }
        if trimmed.contains(":"), !(trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) {
            let colonCount = trimmed.reduce(0) { $0 + ($1 == ":" ? 1 : 0) }
            if colonCount >= 2 {
                return "[\(trimmed)]"
            }
        }
        return trimmed
    }

    private static func formatHostForMutagen(_ host: String) -> String {
        guard !host.isEmpty else { return host }
        let userPrefix: String
        let hostPart: String
        if let atIndex = host.firstIndex(of: "@") {
            userPrefix = String(host[...atIndex])
            hostPart = String(host[host.index(after: atIndex)...])
        } else {
            userPrefix = ""
            hostPart = host
        }

        // Bare IPv6 literals contain at least two colons and must be bracketed for Mutagen URLs.
        if hostPart.contains(":"), !(hostPart.hasPrefix("[") && hostPart.hasSuffix("]")) {
            let colonCount = hostPart.reduce(0) { $0 + ($1 == ":" ? 1 : 0) }
            if colonCount >= 2 {
                return "\(userPrefix)[\(hostPart)]"
            }
        }
        return host
    }
}

public struct LocalConfig: Codable, Sendable, Equatable {
    public var previewPath: String

    public init(previewPath: String) {
        self.previewPath = previewPath
    }

    public var expandedPreviewPath: String {
        let trimmed = previewPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed as NSString).expandingTildeInPath
    }
}

public enum SyncMode: String, Codable, Sendable, Equatable {
    case oneWayReplica = "one-way-replica"
}

public struct SyncOptions: Codable, Sendable, Equatable {
    public var mode: SyncMode
    public var ignore: [String]
    public var autoOpenDevTools: Bool

    public init(
        mode: SyncMode = .oneWayReplica,
        ignore: [String] = [".git", ".DS_Store", "*.map"],
        autoOpenDevTools: Bool = true
    ) {
        self.mode = mode
        self.ignore = ignore
        self.autoOpenDevTools = autoOpenDevTools
    }

    public var normalizedIgnores: [String] {
        ignore
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

/// SSH TCP port forwarding rule mapping a remote server port to local `localhost:<localPort>`.
public struct PortForwardRule: Codable, Identifiable, Sendable, Equatable {
    public static let knownNonHTTPPorts: Set<Int> = [
        22, 1433, 1521, 3306, 5432, 6379, 9092, 11211, 27017,
    ]

    public let id: UUID
    public var localPort: Int
    public var remotePort: Int
    public var enabled: Bool
    public var label: String
    public var remoteHost: String
    public var localBindAddress: String
    public var autoOpenInBrowser: Bool

    private enum CodingKeys: String, CodingKey {
        case id
        case localPort
        case remotePort
        case enabled
        case label
        case remoteHost
        case localBindAddress
        case autoOpenInBrowser
    }

    public init(
        id: UUID = UUID(),
        localPort: Int,
        remotePort: Int,
        enabled: Bool = true,
        label: String = "",
        remoteHost: String = "127.0.0.1",
        localBindAddress: String = "127.0.0.1",
        autoOpenInBrowser: Bool = false
    ) {
        self.id = id
        self.localPort = localPort
        self.remotePort = remotePort
        self.enabled = enabled
        self.label = label
        self.remoteHost = remoteHost
        self.localBindAddress = localBindAddress
        self.autoOpenInBrowser = autoOpenInBrowser
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.localPort = try container.decode(Int.self, forKey: .localPort)
        self.remotePort = try container.decode(Int.self, forKey: .remotePort)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        self.remoteHost = try container.decodeIfPresent(String.self, forKey: .remoteHost) ?? "127.0.0.1"
        self.localBindAddress = try container.decodeIfPresent(String.self, forKey: .localBindAddress) ?? "127.0.0.1"
        self.autoOpenInBrowser = try container.decodeIfPresent(Bool.self, forKey: .autoOpenInBrowser) ?? false
    }

    public var trimmedLabel: String {
        label.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var effectiveRemoteHost: String {
        let trimmed = remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "127.0.0.1" : trimmed
    }

    public var effectiveLocalBindAddress: String {
        let trimmed = localBindAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == "0.0.0.0" ? "0.0.0.0" : "127.0.0.1"
    }

    public var allowsLANAccess: Bool {
        get { effectiveLocalBindAddress == "0.0.0.0" }
        set { localBindAddress = newValue ? "0.0.0.0" : "127.0.0.1" }
    }

    public var isValid: Bool {
        (1...65535).contains(localPort) && (1...65535).contains(remotePort)
    }

    /// Source endpoint passed to `mutagen forward create` (e.g. `tcp:127.0.0.1:8080` or `tcp:0.0.0.0:8080`).
    public var localMutagenSourceEndpoint: String {
        "tcp:\(RemoteConfig.formatTCPHost(effectiveLocalBindAddress)):\(localPort)"
    }

    public var looksLikeHTTPPort: Bool {
        !Self.knownNonHTTPPorts.contains(remotePort) && !Self.knownNonHTTPPorts.contains(localPort)
    }

    public var localHTTPURL: URL? {
        guard (1...65535).contains(localPort) else { return nil }
        return URL(string: "http://localhost:\(localPort)")
    }

    public var localAccessString: String {
        looksLikeHTTPPort ? "http://localhost:\(localPort)" : "127.0.0.1:\(localPort)"
    }

    public func lanAccessString(lanIP: String) -> String {
        looksLikeHTTPPort ? "http://\(lanIP):\(localPort)" : "\(lanIP):\(localPort)"
    }

    public var compactBadgeTitle: String {
        if !trimmedLabel.isEmpty {
            return "\(trimmedLabel) :\(localPort)"
        }
        if localPort == remotePort {
            return ":\(localPort)"
        }
        return ":\(localPort)←:\(remotePort)"
    }

    public var mappingSummary: String {
        let targetHost = effectiveRemoteHost
        let remoteSegment: String
        if targetHost == "127.0.0.1" || targetHost.lowercased() == "localhost" {
            remoteSegment = ":\(remotePort)"
        } else {
            remoteSegment = "\(targetHost):\(remotePort)"
        }
        return "localhost:\(localPort) ← \(remoteSegment)"
    }
}

public struct SyncProject: Codable, Identifiable, Sendable, Equatable {
    public static let forwardSessionNamespacePrefix = "minibeam-fwd-"

    public let id: UUID
    public var name: String
    public var framework: FrameworkType
    public var remote: RemoteConfig
    public var local: LocalConfig
    public var syncOptions: SyncOptions
    public var portForwards: [PortForwardRule]
    public var createdAt: Date
    public var updatedAt: Date

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case framework
        case remote
        case local
        case syncOptions
        case portForwards
        case createdAt
        case updatedAt
    }

    public init(
        id: UUID = UUID(),
        name: String,
        framework: FrameworkType = .taro,
        remote: RemoteConfig,
        local: LocalConfig = LocalConfig(previewPath: ""),
        syncOptions: SyncOptions = .init(),
        portForwards: [PortForwardRule] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.framework = framework
        self.remote = remote
        self.local = local
        self.syncOptions = syncOptions
        self.portForwards = portForwards
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.framework = try container.decodeIfPresent(FrameworkType.self, forKey: .framework) ?? .taro
        self.remote = try container.decode(RemoteConfig.self, forKey: .remote)
        self.local = try container.decodeIfPresent(LocalConfig.self, forKey: .local) ?? LocalConfig(previewPath: "")
        self.syncOptions = try container.decodeIfPresent(SyncOptions.self, forKey: .syncOptions) ?? .init()
        self.portForwards = try container.decodeIfPresent([PortForwardRule].self, forKey: .portForwards) ?? []
        self.createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    public var requiresFileSync: Bool {
        framework.requiresFileSync
    }

    public var enabledPortForwards: [PortForwardRule] {
        portForwards.filter { $0.enabled && $0.isValid }
    }

    /// Namespaced Mutagen session name to avoid touching user-created sessions.
    public var mutagenSessionName: String {
        "minibeam-\(id.uuidString.prefix(8).lowercased())"
    }

    /// Prefix shared by all Mutagen forwarding sessions owned by this project.
    public var mutagenForwardProjectPrefix: String {
        "\(Self.forwardSessionNamespacePrefix)\(id.uuidString.prefix(8).lowercased())-"
    }

    /// Deterministic Mutagen forwarding session name for a specific port rule.
    public func mutagenForwardSessionName(for ruleID: UUID) -> String {
        "\(mutagenForwardProjectPrefix)\(ruleID.uuidString.prefix(8).lowercased())"
    }

    /// Stable hash of Mutagen-immutable parameters for a single forwarding rule.
    public func forwardSignature(for rule: PortForwardRule) -> String {
        var components = [
            remote.trimmedHost,
            "targetHost=\(rule.effectiveRemoteHost)",
            "remotePort=\(rule.remotePort)",
            "localBind=\(rule.effectiveLocalBindAddress)",
            "localPort=\(rule.localPort)",
        ]
        if let validPort = remote.validPort {
            components.append("sshPort=\(validPort)")
        }
        if let username = remote.trimmedUsername {
            components.append("user=\(username)")
        }
        if remote.authMode != .sshConfig {
            components.append("auth=\(remote.authMode.rawValue)")
        }
        if let identityPath = remote.expandedIdentityFilePath {
            components.append("identity=\(identityPath)")
        }
        let payload = components.joined(separator: "\n")
        let digest = SHA256.hash(data: Data(payload.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Stable hash of Mutagen-immutable parameters. If this changes, session must be recreated.
    /// Keeps signature unchanged for legacy `.sshConfig` projects (`username == nil`, `port == nil`, `identityFilePath == nil`).
    public var syncSignature: String {
        let normalizedIgnores = syncOptions.normalizedIgnores.sorted().joined(separator: "|")
        var components = [
            remote.trimmedHost,
            remote.trimmedDistPath,
            local.expandedPreviewPath,
            syncOptions.mode.rawValue,
            normalizedIgnores,
        ]
        if let validPort = remote.validPort {
            components.append("port=\(validPort)")
        }
        if let username = remote.trimmedUsername {
            components.append("user=\(username)")
        }
        if remote.authMode != .sshConfig {
            components.append("auth=\(remote.authMode.rawValue)")
        }
        if let identityPath = remote.expandedIdentityFilePath {
            components.append("identity=\(identityPath)")
        }
        let payload = components.joined(separator: "\n")
        let digest = SHA256.hash(data: Data(payload.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public static func suggestedLocalPath(projectName: String, baseDir: String) -> String {
        let trimmedBase = baseDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveBase = trimmedBase.isEmpty ? GlobalSettings.defaultLocalBaseDirectory : trimmedBase
        let sanitized = sanitizeFolderName(projectName)
        let folder = sanitized.isEmpty ? "project" : sanitized
        if effectiveBase.hasSuffix("/") {
            return "\(effectiveBase)\(folder)"
        }
        return "\(effectiveBase)/\(folder)"
    }

    public static func sanitizeFolderName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        var result = ""
        for scalar in trimmed.unicodeScalars {
            if allowed.contains(scalar) {
                result.unicodeScalars.append(scalar)
            } else if scalar == " " || scalar == "/" || scalar == "\\" {
                result.append("-")
            } else {
                // Keep CJK and other non-ASCII letters for friendly folder names, drop control chars
                if !CharacterSet.controlCharacters.contains(scalar) && scalar != ":" {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
    }
}
