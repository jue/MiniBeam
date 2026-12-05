import Foundation

public struct SSHConnectionTestResult: Sendable, Equatable {
    public let reachable: Bool
    public let remoteDirectoryExists: Bool?
    public let hasMiniProgramConfig: Bool?
    public let latencyMs: Int
    public let error: MiniBeamError?

    public init(
        reachable: Bool,
        remoteDirectoryExists: Bool? = nil,
        hasMiniProgramConfig: Bool? = nil,
        latencyMs: Int = 0,
        error: MiniBeamError? = nil
    ) {
        self.reachable = reachable
        self.remoteDirectoryExists = remoteDirectoryExists
        self.hasMiniProgramConfig = hasMiniProgramConfig
        self.latencyMs = latencyMs
        self.error = error
    }
}

public struct SSHService: Sendable {
    private let processRunner: any ProcessRunning
    private let connectTimeoutSeconds: Int
    private let credentialStore: any CredentialStoring
    private let sshRuntimeManager: SSHRuntimeManager

    public init(
        processRunner: any ProcessRunning,
        connectTimeoutSeconds: Int = 5,
        credentialStore: any CredentialStoring = CredentialStore.shared,
        sshRuntimeManager: SSHRuntimeManager = .shared
    ) {
        self.processRunner = processRunner
        self.connectTimeoutSeconds = connectTimeoutSeconds
        self.credentialStore = credentialStore
        self.sshRuntimeManager = sshRuntimeManager
    }

    /// Tests SSH connectivity with full authentication support (`.sshConfig`, `.privateKey`, `.password`)
    /// and optionally verifies the remote dist directory and Mini Program config files.
    ///
    /// - Parameters:
    ///   - remote: Full remote configuration including host, username, port, authMode, identityFilePath, and distPath.
    ///   - secret: Optional transient/ephemeral password or key passphrase (e.g. from form input before saving).
    ///             When `nil` and `projectID` is provided, falls back to the stored secret in `credentialStore`.
    ///   - projectID: Optional project ID used to look up a persisted secret when `secret` is `nil`.
    public func testConnection(
        remote: RemoteConfig,
        secret: String? = nil,
        projectID: UUID? = nil
    ) async -> SSHConnectionTestResult {
        let trimmedHost = remote.trimmedHost
        guard !trimmedHost.isEmpty else {
            return SSHConnectionTestResult(
                reachable: false,
                error: .invalidConfiguration("SSH Host 不能为空")
            )
        }

        let displayHost = remote.effectiveUserHost
        let start = Date()

        // Resolve secret: explicit ephemeral secret takes precedence over persisted store.
        let resolvedSecret: String?
        if let secret, !secret.isEmpty {
            resolvedSecret = secret
        } else if let projectID {
            let key = CredentialStore.secretKey(for: projectID)
            let stored = credentialStore.loadSecret(for: key)
            resolvedSecret = (stored?.isEmpty == false) ? stored : nil
        } else {
            resolvedSecret = nil
        }

        var args: [String] = [
            "-o", "ConnectTimeout=\(connectTimeoutSeconds)",
            "-o", "StrictHostKeyChecking=accept-new",
        ]
        var extraEnvironment: [String: String] = [:]

        switch remote.authMode {
        case .sshConfig:
            args.insert(contentsOf: ["-o", "BatchMode=yes"], at: 0)
            if let keyPath = remote.expandedIdentityFilePath {
                args.append(contentsOf: ["-i", keyPath, "-o", "IdentitiesOnly=yes"])
            }

        case .privateKey:
            guard let rawKeyPath = remote.trimmedIdentityFilePath else {
                return SSHConnectionTestResult(
                    reachable: false,
                    error: .invalidConfiguration("请选择或输入 SSH 私钥文件路径")
                )
            }

            switch SSHRuntimeManager.validatePrivateKey(atPath: rawKeyPath) {
            case .valid(let expandedPath):
                args.append(contentsOf: [
                    "-i", expandedPath,
                    "-o", "IdentitiesOnly=yes",
                    "-o", "PubkeyAuthentication=yes",
                    "-o", "PasswordAuthentication=no",
                    "-o", "KbdInteractiveAuthentication=no",
                ])
                if let passphrase = resolvedSecret, !passphrase.isEmpty {
                    do {
                        try sshRuntimeManager.ensureAskpassHelperReady()
                    } catch {
                        return SSHConnectionTestResult(
                            reachable: false,
                            error: .unknown("无法准备 SSH 认证辅助脚本：\(error.localizedDescription)")
                        )
                    }
                    args.insert(contentsOf: ["-o", "BatchMode=no"], at: 0)
                    extraEnvironment = sshRuntimeManager.askpassEnvironment(ephemeralSecret: passphrase)
                } else {
                    args.insert(contentsOf: ["-o", "BatchMode=yes"], at: 0)
                }
            case .empty:
                return SSHConnectionTestResult(
                    reachable: false,
                    error: .invalidConfiguration("请选择或输入 SSH 私钥文件路径")
                )
            case .notFound(let expandedPath):
                return SSHConnectionTestResult(
                    reachable: false,
                    error: .sshKeyNotFound(path: expandedPath)
                )
            case .isDirectory(let expandedPath):
                return SSHConnectionTestResult(
                    reachable: false,
                    error: .invalidConfiguration("所选私钥路径是文件夹而非文件：\(expandedPath)")
                )
            case .permissionsTooOpen(let expandedPath, _):
                return SSHConnectionTestResult(
                    reachable: false,
                    error: .sshKeyPermissionsTooOpen(path: expandedPath)
                )
            case .unreadable(let expandedPath):
                return SSHConnectionTestResult(
                    reachable: false,
                    error: .invalidConfiguration("无法读取私钥文件：\(expandedPath)")
                )
            }

        case .password:
            guard let password = resolvedSecret, !password.isEmpty else {
                return SSHConnectionTestResult(
                    reachable: false,
                    error: .invalidConfiguration("请输入 SSH 登录密码")
                )
            }
            do {
                try sshRuntimeManager.ensureAskpassHelperReady()
            } catch {
                return SSHConnectionTestResult(
                    reachable: false,
                    error: .unknown("无法准备 SSH 认证辅助脚本：\(error.localizedDescription)")
                )
            }
            args.append(contentsOf: [
                "-o", "BatchMode=no",
                "-o", "PubkeyAuthentication=no",
                "-o", "PasswordAuthentication=yes",
                "-o", "KbdInteractiveAuthentication=yes",
                "-o", "PreferredAuthentications=keyboard-interactive,password",
                "-o", "NumberOfPasswordPrompts=1",
            ])
            extraEnvironment = sshRuntimeManager.askpassEnvironment(ephemeralSecret: password)
        }

        if let port = remote.validPort {
            args.append(contentsOf: ["-p", String(port)])
        }

        let trimmedPath = remote.trimmedDistPath
        let remoteCommand: String
        if trimmedPath.isEmpty {
            remoteCommand = "exit 0"
        } else {
            let escapedDir = Self.shellSingleQuote(trimmedPath)
            let baseDir = Self.stripTrailingSlashes(trimmedPath)
            let escapedProjectConfig = Self.shellSingleQuote("\(baseDir)/project.config.json")
            let escapedAppJSON = Self.shellSingleQuote("\(baseDir)/app.json")
            // Exit codes:
            // - 0: directory exists and has project.config.json or app.json
            // - 43: directory exists, but neither config file was found yet
            // - 42: directory does not exist
            remoteCommand = "test -d \(escapedDir) || exit 42; test -f \(escapedProjectConfig) || test -f \(escapedAppJSON) || exit 43"
        }

        let sshHost = Self.normalizeHostForSSH(displayHost)
        args.append(contentsOf: [sshHost, remoteCommand])

        do {
            let result = try await processRunner.run(
                executable: "ssh",
                arguments: args,
                timeout: TimeInterval(connectTimeoutSeconds + 3),
                logSource: "SSH",
                quietLog: false,
                extraEnvironment: extraEnvironment
            )
            let latencyMs = Int(Date().timeIntervalSince(start) * 1000)

            if result.exitCode == 0 {
                return SSHConnectionTestResult(
                    reachable: true,
                    remoteDirectoryExists: trimmedPath.isEmpty ? nil : true,
                    hasMiniProgramConfig: trimmedPath.isEmpty ? nil : true,
                    latencyMs: latencyMs,
                    error: nil
                )
            }

            if result.exitCode == 43 && !trimmedPath.isEmpty {
                return SSHConnectionTestResult(
                    reachable: true,
                    remoteDirectoryExists: true,
                    hasMiniProgramConfig: false,
                    latencyMs: latencyMs,
                    error: nil
                )
            }

            if result.exitCode == 42 && !trimmedPath.isEmpty {
                return SSHConnectionTestResult(
                    reachable: true,
                    remoteDirectoryExists: false,
                    hasMiniProgramConfig: nil,
                    latencyMs: latencyMs,
                    error: .remoteDirectoryNotFound(host: displayHost, path: trimmedPath)
                )
            }

            let classified = Self.classifySSHError(
                host: displayHost,
                stderr: result.stderr,
                stdout: result.stdout,
                authMode: remote.authMode,
                identityFilePath: remote.expandedIdentityFilePath
            )
            return SSHConnectionTestResult(
                reachable: false,
                remoteDirectoryExists: nil,
                hasMiniProgramConfig: nil,
                latencyMs: latencyMs,
                error: classified
            )
        } catch let error as MiniBeamError {
            let latencyMs = Int(Date().timeIntervalSince(start) * 1000)
            if case .processTimedOut = error {
                return SSHConnectionTestResult(
                    reachable: false,
                    latencyMs: latencyMs,
                    error: .sshHostUnreachable(host: displayHost, detail: "连接超时")
                )
            }
            return SSHConnectionTestResult(
                reachable: false,
                latencyMs: latencyMs,
                error: error
            )
        } catch {
            let latencyMs = Int(Date().timeIntervalSince(start) * 1000)
            return SSHConnectionTestResult(
                reachable: false,
                latencyMs: latencyMs,
                error: .unknown(error.localizedDescription)
            )
        }
    }

    /// Backward-compatible convenience overload for default SSH config / passwordless connections.
    public func testConnection(
        host: String,
        port: Int? = nil,
        remotePath: String? = nil
    ) async -> SSHConnectionTestResult {
        let remote = RemoteConfig(
            host: host,
            port: port,
            authMode: .sshConfig,
            distPath: remotePath ?? ""
        )
        return await testConnection(remote: remote)
    }

    public func verifyRemoteDirectory(
        remote: RemoteConfig,
        secret: String? = nil,
        projectID: UUID? = nil
    ) async throws {
        let result = await testConnection(remote: remote, secret: secret, projectID: projectID)
        if let error = result.error {
            throw error
        }
    }

    /// Verifies SSH host reachability and authentication only (ignoring `remote.distPath`),
    /// used for `.portOnly` tunnel projects that do not sync a remote directory.
    public func verifySSHConnectivity(
        remote: RemoteConfig,
        secret: String? = nil,
        projectID: UUID? = nil
    ) async throws {
        var hostOnlyRemote = remote
        hostOnlyRemote.distPath = ""
        let result = await testConnection(remote: hostOnlyRemote, secret: secret, projectID: projectID)
        if let error = result.error {
            throw error
        }
    }

    public func verifyRemoteDirectory(host: String, port: Int? = nil, path: String) async throws {
        let result = await testConnection(host: host, port: port, remotePath: path)
        if let error = result.error {
            throw error
        }
    }

    public static func shellSingleQuote(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    private static func stripTrailingSlashes(_ path: String) -> String {
        var result = path
        while result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    /// Strips IPv6 brackets when invoking OpenSSH `ssh`, which expects raw IPv6 addresses.
    private static func normalizeHostForSSH(_ host: String) -> String {
        let userPrefix: String
        let hostPart: String
        if let atIndex = host.firstIndex(of: "@") {
            userPrefix = String(host[...atIndex])
            hostPart = String(host[host.index(after: atIndex)...])
        } else {
            userPrefix = ""
            hostPart = host
        }
        if hostPart.hasPrefix("["), hostPart.hasSuffix("]"), hostPart.count > 2 {
            let unbracketed = String(hostPart.dropFirst().dropLast())
            return "\(userPrefix)\(unbracketed)"
        }
        return host
    }

    public static func classifySSHError(
        host: String,
        stderr: String,
        stdout: String,
        authMode: SSHAuthMode = .sshConfig,
        identityFilePath: String? = nil
    ) -> MiniBeamError {
        let combined = "\(stderr)\n\(stdout)".trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = combined.lowercased()

        if lower.contains("host key verification failed") || lower.contains("offending") {
            return .sshHostKeyVerificationFailed(host: host)
        }

        if lower.contains("unprotected private key file")
            || lower.contains("bad permissions")
            || (lower.contains("permissions ") && lower.contains("are too open"))
        {
            return .sshKeyPermissionsTooOpen(path: identityFilePath ?? "私钥文件")
        }

        if lower.contains("incorrect passphrase")
            || lower.contains("bad passphrase")
            || lower.contains("enter passphrase")
            || (lower.contains("passphrase") && (authMode == .privateKey || lower.contains("load key")))
        {
            return .sshKeyPassphraseRequired(path: identityFilePath)
        }

        if lower.contains("no such identity")
            || (lower.contains("identity file") && lower.contains("not accessible"))
            || (lower.contains("load key") && lower.contains("no such file or directory"))
        {
            return .sshKeyNotFound(path: identityFilePath ?? "私钥文件")
        }

        if authMode == .password {
            if let methods = extractPermissionDeniedMethods(from: lower) {
                let supportsPassword = methods.contains("password") || methods.contains("keyboard-interactive")
                if !supportsPassword {
                    return .sshPasswordAuthDisabled(host: host)
                }
                return .sshWrongPassword(host: host)
            }
            if lower.contains("no more authentication methods") {
                return .sshPasswordAuthDisabled(host: host)
            }
            if lower.contains("permission denied")
                || lower.contains("authentication failed")
                || lower.contains("too many authentication failures")
            {
                return .sshWrongPassword(host: host)
            }
        }

        if lower.contains("permission denied")
            || lower.contains("authentication failed")
            || lower.contains("too many authentication failures")
            || lower.contains("passphrase")
            || lower.contains("no more authentication methods")
        {
            return .sshAuthFailed(host: host, detail: combined)
        }

        if lower.contains("could not resolve hostname")
            || lower.contains("operation timed out")
            || lower.contains("connection timed out")
            || lower.contains("connection refused")
            || lower.contains("network is unreachable")
            || lower.contains("no route to host")
            || lower.contains("connection closed")
        {
            return .sshHostUnreachable(host: host, detail: combined)
        }

        return .sshHostUnreachable(host: host, detail: combined.isEmpty ? "SSH 连接失败" : combined)
    }

    /// Extracts the auth methods list from `permission denied (publickey,password).`
    private static func extractPermissionDeniedMethods(from lowerOutput: String) -> String? {
        guard let markerRange = lowerOutput.range(of: "permission denied (") else {
            return nil
        }
        let afterOpen = lowerOutput[markerRange.upperBound...]
        guard let closeIndex = afterOpen.firstIndex(of: ")") else {
            return nil
        }
        return String(afterOpen[..<closeIndex])
    }
}
