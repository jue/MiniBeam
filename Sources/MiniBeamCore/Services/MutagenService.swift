import Foundation

public struct MutagenSessionInfo: Sendable, Equatable {
    public let identifier: String
    public let name: String
    public let status: String
    public let paused: Bool
    public let lastError: String?
    public let labels: [String: String]
    public let alphaConnected: Bool
    public let betaConnected: Bool
    public let successfulCycles: Int
    public let conflictCount: Int

    public init(
        identifier: String,
        name: String,
        status: String,
        paused: Bool = false,
        lastError: String? = nil,
        labels: [String: String] = [:],
        alphaConnected: Bool = false,
        betaConnected: Bool = false,
        successfulCycles: Int = 0,
        conflictCount: Int = 0
    ) {
        self.identifier = identifier
        self.name = name
        self.status = status
        self.paused = paused
        self.lastError = lastError
        self.labels = labels
        self.alphaConnected = alphaConnected
        self.betaConnected = betaConnected
        self.successfulCycles = successfulCycles
        self.conflictCount = conflictCount
    }

    public static let signatureLabelKey = "minibeam-sig"

    public var configSignature: String? {
        labels[Self.signatureLabelKey]
    }

    public func toSyncPhase() -> SyncPhase {
        if paused {
            return .idle
        }

        let lower = status.lowercased()

        if let lastError, !lastError.isEmpty {
            return .error(MutagenService.classifyMutagenError(lastError))
        }

        if lower.hasPrefix("halted") || lower.contains("disconnected") {
            return .error(.mutagenSessionHalted(status: status, detail: lastError))
        }

        switch lower {
        case "watching":
            return .watching
        case "connecting-alpha":
            return .syncing(detail: "连接远程")
        case "connecting-beta":
            return .syncing(detail: "连接本地")
        case "scanning":
            return .syncing(detail: "扫描文件")
        case "staging-alpha", "staging-beta":
            return .syncing(detail: "传输文件")
        case "reconciling":
            return .syncing(detail: "比对差异")
        case "transitioning", "saving":
            return .syncing(detail: "写入文件")
        case "waiting-for-rescan":
            return .syncing(detail: "等待重扫")
        default:
            if lower.isEmpty {
                return .starting
            }
            return .syncing(detail: status)
        }
    }
}

public struct MutagenForwardSessionInfo: Sendable, Equatable {
    public let identifier: String
    public let name: String
    public let status: String
    public let paused: Bool
    public let lastError: String?
    public let labels: [String: String]
    public let sourceEndpoint: String
    public let destinationEndpoint: String
    public let sourceConnected: Bool
    public let destinationConnected: Bool
    public let openConnections: Int
    public let totalConnections: Int

    public init(
        identifier: String,
        name: String,
        status: String,
        paused: Bool = false,
        lastError: String? = nil,
        labels: [String: String] = [:],
        sourceEndpoint: String = "",
        destinationEndpoint: String = "",
        sourceConnected: Bool = false,
        destinationConnected: Bool = false,
        openConnections: Int = 0,
        totalConnections: Int = 0
    ) {
        self.identifier = identifier
        self.name = name
        self.status = status
        self.paused = paused
        self.lastError = lastError
        self.labels = labels
        self.sourceEndpoint = sourceEndpoint
        self.destinationEndpoint = destinationEndpoint
        self.sourceConnected = sourceConnected
        self.destinationConnected = destinationConnected
        self.openConnections = openConnections
        self.totalConnections = totalConnections
    }

    public var configSignature: String? {
        labels[MutagenSessionInfo.signatureLabelKey]
    }

    public func toTunnelPhase(localPort: Int) -> TunnelPhase {
        if paused {
            return .idle
        }

        if let lastError, !lastError.isEmpty {
            return .error(MutagenService.classifyForwardError(lastError, localPort: localPort))
        }

        let lower = status.lowercased()
        if lower.hasPrefix("halted") {
            return .error(.mutagenForwardHalted(port: localPort, detail: lastError))
        }

        switch lower {
        case "forwarding":
            return .forwarding
        case "connecting-source":
            return .connecting(detail: "绑定本地端口")
        case "connecting-destination":
            return .connecting(detail: "连接远程主机")
        case "disconnected":
            return .connecting(detail: "正在重连")
        default:
            if lower.isEmpty {
                return .starting
            }
            return .connecting(detail: status)
        }
    }
}

public struct MutagenService: Sendable {
    public static let bundledBinaryRelativePath = "bin/mutagen"

    private let processRunner: any ProcessRunning
    private let environmentResolver: EnvironmentResolver
    private let binaryPathProvider: @Sendable () -> String?
    private let bundledMutagenPath: String?
    private let bundledDataDirectory: String?
    private let sshRuntimeManager: SSHRuntimeManager?

    public static func defaultBundledBinaryPath(in bundle: Bundle = .main) -> String? {
        bundle.resourceURL?
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("mutagen")
            .path
    }

    public static func defaultBundledDataDirectory() -> String {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("MiniBeam", isDirectory: true)
            .appendingPathComponent("mutagen", isDirectory: true)
            .path
    }

    public init(
        processRunner: any ProcessRunning,
        environmentResolver: EnvironmentResolver = .init(),
        binaryPathProvider: @escaping @Sendable () -> String? = { nil },
        bundledMutagenPath: String? = MutagenService.defaultBundledBinaryPath(),
        bundledDataDirectory: String? = MutagenService.defaultBundledDataDirectory(),
        sshRuntimeManager: SSHRuntimeManager? = nil
    ) {
        self.processRunner = processRunner
        self.environmentResolver = environmentResolver
        self.binaryPathProvider = binaryPathProvider
        self.bundledMutagenPath = bundledMutagenPath
        self.bundledDataDirectory = bundledDataDirectory
        self.sshRuntimeManager = sshRuntimeManager
    }

    public func resolveBinary() -> MutagenResolution {
        environmentResolver.resolveMutagen(
            customPath: binaryPathProvider(),
            bundledPath: bundledMutagenPath
        )
    }

    public func resolvedBinaryPath() -> String? {
        resolveBinary().path
    }

    public func resolvedSource() -> MutagenSource {
        resolveBinary().source
    }

    private struct CommandInvocation {
        let executable: String
        let extraEnvironment: [String: String]
    }

    private func resolveInvocation() -> CommandInvocation {
        let resolution = resolveBinary()
        var env: [String: String] = [:]

        if let sshRuntimeManager {
            let binDir = sshRuntimeManager.binDirectoryURL.path
            env["MUTAGEN_SSH_PATH"] = binDir
            let augmented = environmentResolver.buildEnvironment(extraPaths: [binDir])
            if let path = augmented["PATH"] {
                env["PATH"] = path
            }
        }

        switch resolution.source {
        case .custom:
            return CommandInvocation(
                executable: resolution.path ?? "mutagen",
                extraEnvironment: env
            )
        case .bundled:
            if let dataDir = bundledDataDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
               !dataDir.isEmpty {
                env["MUTAGEN_DATA_DIRECTORY"] = (dataDir as NSString).expandingTildeInPath
            }
            return CommandInvocation(
                executable: resolution.path ?? "mutagen",
                extraEnvironment: env
            )
        case .system, .missing:
            return CommandInvocation(
                executable: "mutagen",
                extraEnvironment: env
            )
        }
    }

    private func runMutagen(
        arguments: [String],
        timeout: TimeInterval,
        quietLog: Bool = false
    ) async throws -> ProcessResult {
        let invocation = resolveInvocation()
        return try await processRunner.run(
            executable: invocation.executable,
            arguments: arguments,
            timeout: timeout,
            logSource: "Mutagen",
            quietLog: quietLog,
            extraEnvironment: invocation.extraEnvironment
        )
    }

    public func version() async throws -> String {
        let result = try await runMutagen(
            arguments: ["version"],
            timeout: 5,
            quietLog: true
        )
        guard result.succeeded else {
            throw MiniBeamError.mutagenCommandFailed(command: "version", message: result.combinedOutput)
        }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Ensures the Mutagen daemon is running (idempotent).
    public func ensureDaemonRunning() async throws {
        let result = try await runMutagen(
            arguments: ["daemon", "start"],
            timeout: 10
        )
        // `mutagen daemon start` returns 0 even if already running; some versions print "already running".
        if !result.succeeded {
            let combined = result.combinedOutput
            if !combined.lowercased().contains("already running") {
                throw MiniBeamError.mutagenDaemonFailed(combined)
            }
        }
    }

    /// Lists all Mutagen sessions managed by MiniBeam (prefixed with `minibeam-`).
    public func listManagedSessions(quietLog: Bool = true) async throws -> [MutagenSessionInfo] {
        let result = try await runMutagen(
            arguments: ["sync", "list", "--template", "{{json .}}"],
            timeout: 10,
            quietLog: quietLog
        )

        if !result.succeeded {
            let combined = result.combinedOutput
            let lower = combined.lowercased()
            if lower.contains("unable to connect to daemon") || lower.contains("daemon is not running") {
                return []
            }
            if lower.contains("no sessions") {
                return []
            }
            throw MiniBeamError.mutagenCommandFailed(command: "sync list", message: combined)
        }

        let all = try Self.parseSessionsJSON(result.stdout)
        return all.filter {
            $0.name.hasPrefix("minibeam-") && !$0.name.hasPrefix(SyncProject.forwardSessionNamespacePrefix)
        }
    }

    // MARK: - Network Forwarding Sessions (`mutagen forward`)

    /// Lists all Mutagen network forwarding sessions managed by MiniBeam (`minibeam-fwd-*`).
    public func listManagedForwardSessions(quietLog: Bool = true) async throws -> [MutagenForwardSessionInfo] {
        let result = try await runMutagen(
            arguments: ["forward", "list", "--template", "{{json .}}"],
            timeout: 10,
            quietLog: quietLog
        )

        if !result.succeeded {
            let combined = result.combinedOutput
            let lower = combined.lowercased()
            if lower.contains("unable to connect to daemon") || lower.contains("daemon is not running") {
                return []
            }
            if lower.contains("no sessions") {
                return []
            }
            throw MiniBeamError.mutagenCommandFailed(command: "forward list", message: combined)
        }

        let all = try Self.parseForwardSessionsJSON(result.stdout)
        return all.filter { $0.name.hasPrefix(SyncProject.forwardSessionNamespacePrefix) }
    }

    public func createForwardSession(for project: SyncProject, rule: PortForwardRule) async throws {
        let sessionName = project.mutagenForwardSessionName(for: rule.id)
        let signature = project.forwardSignature(for: rule)
        let source = rule.localMutagenSourceEndpoint
        let destination = project.remote.mutagenForwardEndpoint(
            for: project.id,
            remoteTargetHost: rule.effectiveRemoteHost,
            remotePort: rule.remotePort
        )

        let args: [String] = [
            "forward", "create",
            "--name=\(sessionName)",
            "--label=\(MutagenSessionInfo.signatureLabelKey)=\(signature)",
            source,
            destination,
        ]

        var result = try await runMutagen(
            arguments: args,
            timeout: 20
        )

        if !result.succeeded,
           project.remote.needsManagedSSHConfig,
           sshRuntimeManager != nil
        {
            let alias = project.remote.managedHostAlias(for: project.id).lowercased()
            let lowerOutput = result.combinedOutput.lowercased()
            if lowerOutput.contains("could not resolve hostname \(alias)") {
                try await restartDaemon()
                result = try await runMutagen(
                    arguments: args,
                    timeout: 20
                )
            }
        }

        guard result.succeeded else {
            throw Self.classifyForwardError(
                result.combinedOutput,
                localPort: rule.localPort,
                host: project.remote.effectiveUserHost,
                authMode: project.remote.authMode,
                identityFilePath: project.remote.expandedIdentityFilePath
            )
        }
    }

    public func resumeForwardSession(named name: String, localPort: Int) async throws {
        let result = try await runMutagen(
            arguments: ["forward", "resume", name],
            timeout: 15
        )
        guard result.succeeded else {
            throw Self.classifyForwardError(result.combinedOutput, localPort: localPort)
        }
    }

    public func pauseForwardSession(named name: String) async throws {
        let result = try await runMutagen(
            arguments: ["forward", "pause", name],
            timeout: 15
        )
        guard result.succeeded else {
            let lower = result.combinedOutput.lowercased()
            if lower.contains("unable to locate") || lower.contains("no matching") {
                return
            }
            throw MiniBeamError.mutagenCommandFailed(command: "forward pause", message: result.combinedOutput)
        }
    }

    public func terminateForwardSession(named name: String) async throws {
        let result = try await runMutagen(
            arguments: ["forward", "terminate", name],
            timeout: 15
        )
        guard result.succeeded else {
            let lower = result.combinedOutput.lowercased()
            if lower.contains("unable to locate") || lower.contains("no matching") {
                return
            }
            throw MiniBeamError.mutagenCommandFailed(command: "forward terminate", message: result.combinedOutput)
        }
    }

    /// Restarts the Mutagen daemon so updated SSH wrapper environment variables (`MUTAGEN_SSH_PATH` / `PATH`) take effect.
    public func restartDaemon() async throws {
        _ = try? await runMutagen(arguments: ["daemon", "stop"], timeout: 10)
        try await ensureDaemonRunning()
    }

    public func createSession(for project: SyncProject) async throws {
        var args: [String] = [
            "sync", "create",
            "--name=\(project.mutagenSessionName)",
            "--sync-mode=\(project.syncOptions.mode.rawValue)",
            "--label=\(MutagenSessionInfo.signatureLabelKey)=\(project.syncSignature)",
        ]

        for pattern in project.syncOptions.normalizedIgnores {
            args.append("--ignore=\(pattern)")
        }

        let endpoint = project.remote.mutagenEndpoint(for: project.id)
        args.append(endpoint)
        args.append(project.local.expandedPreviewPath)

        var result = try await runMutagen(
            arguments: args,
            timeout: 20
        )

        // If an older Mutagen daemon was already running before MUTAGEN_SSH_PATH was injected,
        // it will fail to resolve our managed `minibeam-host-*` alias. Restart the daemon once and retry.
        if !result.succeeded,
           project.remote.needsManagedSSHConfig,
           sshRuntimeManager != nil
        {
            let alias = project.remote.managedHostAlias(for: project.id).lowercased()
            let lowerOutput = result.combinedOutput.lowercased()
            if lowerOutput.contains("could not resolve hostname \(alias)") {
                try await restartDaemon()
                result = try await runMutagen(
                    arguments: args,
                    timeout: 20
                )
            }
        }

        guard result.succeeded else {
            throw Self.classifyMutagenError(
                result.combinedOutput,
                host: project.remote.effectiveUserHost,
                remotePath: project.remote.trimmedDistPath,
                authMode: project.remote.authMode,
                identityFilePath: project.remote.expandedIdentityFilePath
            )
        }
    }

    public func resumeSession(named name: String) async throws {
        let result = try await runMutagen(
            arguments: ["sync", "resume", name],
            timeout: 15
        )
        guard result.succeeded else {
            throw Self.classifyMutagenError(result.combinedOutput)
        }
    }

    public func pauseSession(named name: String) async throws {
        let result = try await runMutagen(
            arguments: ["sync", "pause", name],
            timeout: 15
        )
        guard result.succeeded else {
            let lower = result.combinedOutput.lowercased()
            if lower.contains("unable to locate") || lower.contains("no matching") {
                return
            }
            throw MiniBeamError.mutagenCommandFailed(command: "sync pause", message: result.combinedOutput)
        }
    }

    public func flushSession(named name: String) async throws {
        let result = try await runMutagen(
            arguments: ["sync", "flush", name],
            timeout: 30
        )
        guard result.succeeded else {
            throw Self.classifyMutagenError(result.combinedOutput)
        }
    }

    public func terminateSession(named name: String) async throws {
        let result = try await runMutagen(
            arguments: ["sync", "terminate", name],
            timeout: 15
        )
        guard result.succeeded else {
            let lower = result.combinedOutput.lowercased()
            if lower.contains("unable to locate") || lower.contains("no matching") {
                return
            }
            throw MiniBeamError.mutagenCommandFailed(command: "sync terminate", message: result.combinedOutput)
        }
    }

    // MARK: - JSON Parsing (handles PascalCase / camelCase across Mutagen versions)

    public static func parseSessionsJSON(_ rawOutput: String) throws -> [MutagenSessionInfo] {
        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "null" || trimmed == "[]" {
            return []
        }

        guard let data = trimmed.data(using: .utf8) else {
            return []
        }

        let jsonObject = try JSONSerialization.jsonObject(with: data)
        guard let array = jsonObject as? [[String: Any]] else {
            return []
        }

        return array.compactMap { dict -> MutagenSessionInfo? in
            let identifier = stringValue(dict, keys: ["identifier", "Identifier"]) ?? ""
            let name = stringValue(dict, keys: ["name", "Name"]) ?? ""
            guard !identifier.isEmpty || !name.isEmpty else { return nil }

            let status = stringValue(dict, keys: ["status", "Status"]) ?? ""
            let paused = boolValue(dict, keys: ["paused", "Paused"]) ?? false
            let lastError = stringValue(dict, keys: ["lastError", "LastError"])

            var labels: [String: String] = [:]
            if let rawLabels = (dict["labels"] ?? dict["Labels"]) as? [String: Any] {
                for (k, v) in rawLabels {
                    if let str = v as? String {
                        labels[k] = str
                    }
                }
            }

            let alphaDict = (dict["alpha"] ?? dict["Alpha"]) as? [String: Any]
            let betaDict = (dict["beta"] ?? dict["Beta"]) as? [String: Any]
            let alphaConnected = alphaDict.flatMap { boolValue($0, keys: ["connected", "Connected"]) } ?? false
            let betaConnected = betaDict.flatMap { boolValue($0, keys: ["connected", "Connected"]) } ?? false

            let cycles = intValue(dict, keys: ["successfulCycles", "SuccessfulCycles", "successfulSynchronizationCycles", "SuccessfulSynchronizationCycles"]) ?? 0
            let conflicts = ((dict["conflicts"] ?? dict["Conflicts"]) as? [Any])?.count ?? 0

            return MutagenSessionInfo(
                identifier: identifier,
                name: name,
                status: status,
                paused: paused,
                lastError: lastError?.isEmpty == true ? nil : lastError,
                labels: labels,
                alphaConnected: alphaConnected,
                betaConnected: betaConnected,
                successfulCycles: cycles,
                conflictCount: conflicts
            )
        }
    }

    public static func classifyMutagenError(
        _ rawMessage: String,
        host: String = "",
        remotePath: String = "",
        authMode: SSHAuthMode = .sshConfig,
        identityFilePath: String? = nil
    ) -> MiniBeamError {
        let trimmed = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let displayHost = host.isEmpty ? "远程主机" : host

        if lower.contains("no such file or directory")
            || lower.contains("root does not exist")
            || lower.contains("unable to locate root")
        {
            return .remoteDirectoryNotFound(host: displayHost, path: remotePath.isEmpty ? "远程目录" : remotePath)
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
        {
            return .sshKeyPassphraseRequired(path: identityFilePath)
        }

        if lower.contains("permission denied") || lower.contains("authentication failed") {
            if authMode == .password {
                return SSHService.classifySSHError(
                    host: displayHost,
                    stderr: trimmed,
                    stdout: "",
                    authMode: authMode,
                    identityFilePath: identityFilePath
                )
            }
            return .sshAuthFailed(host: displayHost, detail: trimmed)
        }

        if lower.contains("could not resolve hostname")
            || lower.contains("connection refused")
            || lower.contains("operation timed out")
            || lower.contains("unable to connect to alpha")
        {
            return .sshHostUnreachable(host: displayHost, detail: trimmed)
        }

        return .mutagenCommandFailed(command: "sync", message: trimmed.isEmpty ? "未知错误" : trimmed)
    }

    public static func parseForwardSessionsJSON(_ rawOutput: String) throws -> [MutagenForwardSessionInfo] {
        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "null" || trimmed == "[]" {
            return []
        }

        guard let data = trimmed.data(using: .utf8) else {
            return []
        }

        let jsonObject = try JSONSerialization.jsonObject(with: data)
        guard let array = jsonObject as? [[String: Any]] else {
            return []
        }

        return array.compactMap { dict -> MutagenForwardSessionInfo? in
            let identifier = stringValue(dict, keys: ["identifier", "Identifier"]) ?? ""
            let name = stringValue(dict, keys: ["name", "Name"]) ?? ""
            guard !identifier.isEmpty || !name.isEmpty else { return nil }

            let status = stringValue(dict, keys: ["status", "Status"]) ?? ""
            let paused = boolValue(dict, keys: ["paused", "Paused"]) ?? false
            let lastError = stringValue(dict, keys: ["lastError", "LastError"])

            var labels: [String: String] = [:]
            if let rawLabels = (dict["labels"] ?? dict["Labels"]) as? [String: Any] {
                for (k, v) in rawLabels {
                    if let str = v as? String {
                        labels[k] = str
                    }
                }
            }

            let sourceDict = (dict["source"] ?? dict["Source"]) as? [String: Any]
            let destDict = (dict["destination"] ?? dict["Destination"]) as? [String: Any]
            let sourceEndpoint = sourceDict.flatMap { stringValue($0, keys: ["endpoint", "Endpoint"]) } ?? ""
            let destEndpoint = destDict.flatMap { stringValue($0, keys: ["endpoint", "Endpoint"]) } ?? ""
            let sourceConnected = sourceDict.flatMap { boolValue($0, keys: ["connected", "Connected"]) } ?? false
            let destConnected = destDict.flatMap { boolValue($0, keys: ["connected", "Connected"]) } ?? false

            let openConns = intValue(dict, keys: ["openConnections", "OpenConnections"]) ?? 0
            let totalConns = intValue(dict, keys: ["totalConnections", "TotalConnections"]) ?? 0

            return MutagenForwardSessionInfo(
                identifier: identifier,
                name: name,
                status: status,
                paused: paused,
                lastError: lastError?.isEmpty == true ? nil : lastError,
                labels: labels,
                sourceEndpoint: sourceEndpoint,
                destinationEndpoint: destEndpoint,
                sourceConnected: sourceConnected,
                destinationConnected: destConnected,
                openConnections: openConns,
                totalConnections: totalConns
            )
        }
    }

    public static func classifyForwardError(
        _ rawMessage: String,
        localPort: Int,
        host: String = "",
        authMode: SSHAuthMode = .sshConfig,
        identityFilePath: String? = nil
    ) -> MiniBeamError {
        let trimmed = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if lower.contains("address already in use")
            || lower.contains("unable to create listener")
            || lower.contains("bind:")
        {
            return .localPortInUse(port: localPort, detail: nil)
        }

        if lower.contains("permission denied") && lower.contains("listen") {
            return .localPortInUse(port: localPort, detail: "无权限绑定特权端口")
        }

        let delegated = classifyMutagenError(
            trimmed,
            host: host,
            remotePath: "",
            authMode: authMode,
            identityFilePath: identityFilePath
        )
        if case .mutagenCommandFailed(_, let msg) = delegated {
            return .mutagenCommandFailed(command: "forward", message: msg)
        }
        return delegated
    }

    private static func stringValue(_ dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key] as? String {
                return value
            }
        }
        return nil
    }

    private static func boolValue(_ dict: [String: Any], keys: [String]) -> Bool? {
        for key in keys {
            if let value = dict[key] as? Bool {
                return value
            }
        }
        return nil
    }

    private static func intValue(_ dict: [String: Any], keys: [String]) -> Int? {
        for key in keys {
            if let value = dict[key] as? Int {
                return value
            }
        }
        return nil
    }
}
