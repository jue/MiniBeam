import Foundation
import os

/// Validation outcome for a user-selected SSH private key file.
public enum PrivateKeyValidationResult: Sendable, Equatable {
    case valid(expandedPath: String)
    case empty
    case notFound(expandedPath: String)
    case isDirectory(expandedPath: String)
    case permissionsTooOpen(expandedPath: String, mode: UInt16)
    case unreadable(expandedPath: String)

    public var isValid: Bool {
        if case .valid = self { return true }
        return false
    }

    public var warningMessage: String? {
        switch self {
        case .valid:
            return nil
        case .empty:
            return "请选择或输入私钥文件路径（如 ~/.ssh/id_ed25519）。"
        case .notFound(let path):
            return "找不到私钥文件：\(path)"
        case .isDirectory(let path):
            return "所选路径是文件夹而非私钥文件：\(path)"
        case .permissionsTooOpen(_, let mode):
            let octal = String(format: "%04o", mode)
            return "私钥文件权限过于宽松 (\(octal))，OpenSSH 将拒绝使用，请修改为 0600。"
        case .unreadable(let path):
            return "无法读取私钥文件：\(path)"
        }
    }

    public var fixCommand: String? {
        switch self {
        case .permissionsTooOpen(let path, _):
            return "chmod 600 \(SSHService.shellSingleQuote(path))"
        default:
            return nil
        }
    }
}

/// CLI handler invoked when `MiniBeam` is executed in `--ssh-askpass <key>` mode by OpenSSH `SSH_ASKPASS`.
///
/// Usage at the very top of `MiniBeamAppDelegate.main()` (before `NSApplication.shared`):
/// ```swift
/// if let exitCode = SSHAskpassCLI.runIfRequested() {
///     Foundation.exit(exitCode)
/// }
/// ```
public enum SSHAskpassCLI {
    public static let flag = "--ssh-askpass"
    public static let credentialDirEnvVar = "MINIBEAM_CRED_DIR"

    /// Checks whether `arguments` request `--ssh-askpass <key>`.
    /// - Returns: `nil` when normal GUI launch should proceed; otherwise the process exit code (`0` on success, `1` on error).
    public static func runIfRequested(
        arguments: [String] = CommandLine.arguments,
        credentialStore: (any CredentialStoring)? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        output: (String) -> Void = { secret in
            let data = Data("\(secret)\n".utf8)
            FileHandle.standardOutput.write(data)
        }
    ) -> Int32? {
        guard let flagIndex = arguments.firstIndex(of: flag) else {
            return nil
        }

        let keyIndex = arguments.index(after: flagIndex)
        guard keyIndex < arguments.endIndex else {
            return 1
        }
        let key = arguments[keyIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return 1
        }

        let store: any CredentialStoring
        if let credentialStore {
            store = credentialStore
        } else if let customDir = environment[credentialDirEnvVar]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !customDir.isEmpty
        {
            store = CredentialStore(directoryURL: URL(fileURLWithPath: customDir, isDirectory: true))
        } else {
            store = CredentialStore.shared
        }

        guard let secret = store.loadSecret(for: key), !secret.isEmpty else {
            return 1
        }

        output(secret)
        return 0
    }
}

/// Manages MiniBeam's isolated OpenSSH runtime under `~/Library/Application Support/MiniBeam/ssh/`:
/// - `config` (`0600`): generated host definitions + `Include ~/.ssh/config`
/// - `askpass-hosts.conf` (`0600`): non-secret mapping from managed alias to credential key
/// - `askpass.sh` (`0700`): `SSH_ASKPASS` helper supporting ephemeral test secrets & persistent vault lookups
/// - `bin/ssh` & `bin/scp` (`0700`): wrappers picked up by Mutagen via `MUTAGEN_SSH_PATH` / prepended `PATH`
public final class SSHRuntimeManager: Sendable {
    public static let shared = SSHRuntimeManager()

    public let baseDirectoryURL: URL
    public let configFileURL: URL
    public let askpassHostsFileURL: URL
    public let askpassScriptURL: URL
    public let binDirectoryURL: URL
    public let sshWrapperURL: URL
    public let scpWrapperURL: URL

    private let credentialStore: any CredentialStoring
    private let askpassExecutablePathProvider: @Sendable () -> String
    private let credentialDirectoryPath: String?
    private let lock = OSAllocatedUnfairLock<Void>(initialState: ())

    public static func defaultBaseDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("MiniBeam", isDirectory: true)
            .appendingPathComponent("ssh", isDirectory: true)
    }

    public static func defaultAskpassExecutablePath() -> String {
        if let bundleExec = Bundle.main.executableURL?.path, !bundleExec.isEmpty {
            return bundleExec
        }
        return CommandLine.arguments.first ?? "/Applications/MiniBeam.app/Contents/MacOS/MiniBeam"
    }

    public init(
        baseDirectoryURL: URL? = nil,
        credentialStore: any CredentialStoring = CredentialStore.shared,
        askpassExecutablePathProvider: @escaping @Sendable () -> String = SSHRuntimeManager.defaultAskpassExecutablePath,
        credentialDirectoryPath: String? = nil
    ) {
        let base = baseDirectoryURL ?? Self.defaultBaseDirectoryURL()
        self.baseDirectoryURL = base
        self.configFileURL = base.appendingPathComponent("config")
        self.askpassHostsFileURL = base.appendingPathComponent("askpass-hosts.conf")
        self.askpassScriptURL = base.appendingPathComponent("askpass.sh")
        self.binDirectoryURL = base.appendingPathComponent("bin", isDirectory: true)
        self.sshWrapperURL = self.binDirectoryURL.appendingPathComponent("ssh")
        self.scpWrapperURL = self.binDirectoryURL.appendingPathComponent("scp")
        self.credentialStore = credentialStore
        self.askpassExecutablePathProvider = askpassExecutablePathProvider
        if let credentialDirectoryPath {
            self.credentialDirectoryPath = credentialDirectoryPath
        } else if let concreteStore = credentialStore as? CredentialStore {
            self.credentialDirectoryPath = concreteStore.directoryURL.path
        } else {
            self.credentialDirectoryPath = nil
        }
    }

    /// Regenerates managed SSH `config`, `askpass-hosts.conf`, `askpass.sh`, `bin/ssh`, and `bin/scp`.
    public func syncConfig(projects: [SyncProject]) throws {
        try lock.withLock {
            try ensureDirectoriesLocked()
            let configContent = generateConfig(for: projects)
            try writeFileAtomically(configContent, to: configFileURL, permissions: 0o600)

            let askpassMapContent = generateAskpassHostsMap(for: projects)
            try writeFileAtomically(askpassMapContent, to: askpassHostsFileURL, permissions: 0o600)

            try writeRuntimeScriptsLocked()
        }
    }

    /// Ensures the `askpass.sh` script (and runtime directories/wrappers) exist for ad-hoc SSH tests.
    public func ensureAskpassHelperReady() throws {
        try lock.withLock {
            try ensureDirectoriesLocked()
            if !FileManager.default.fileExists(atPath: configFileURL.path) {
                try writeFileAtomically(generateConfig(for: []), to: configFileURL, permissions: 0o600)
            }
            if !FileManager.default.fileExists(atPath: askpassHostsFileURL.path) {
                try writeFileAtomically("", to: askpassHostsFileURL, permissions: 0o600)
            }
            try writeRuntimeScriptsLocked()
        }
    }

    /// Builds the OpenSSH config content for all projects needing managed SSH configuration.
    public func generateConfig(for projects: [SyncProject]) -> String {
        var lines: [String] = [
            "# Managed by MiniBeam - DO NOT EDIT MANUALLY",
            "",
        ]

        for project in projects where project.remote.needsManagedSSHConfig {
            let remote = project.remote
            let hostName = Self.sanitizeSingleLine(remote.bareHostName)
            guard !hostName.isEmpty else { continue }

            let alias = remote.managedHostAlias(for: project.id)
            lines.append("Host \(alias)")
            lines.append("    HostName \(Self.formatSSHConfigToken(hostName))")

            if let user = remote.effectiveUsername.map(Self.sanitizeSingleLine), !user.isEmpty {
                lines.append("    User \(Self.formatSSHConfigToken(user))")
            }

            if let port = remote.validPort {
                lines.append("    Port \(port)")
            }

            switch remote.authMode {
            case .privateKey:
                if let keyPath = remote.expandedIdentityFilePath.map(Self.sanitizeSingleLine), !keyPath.isEmpty {
                    lines.append("    IdentityFile \(Self.quoteSSHConfigPath(keyPath))")
                }
                lines.append("    IdentitiesOnly yes")
                lines.append("    PubkeyAuthentication yes")
                lines.append("    PasswordAuthentication no")
                lines.append("    KbdInteractiveAuthentication no")
                lines.append("    BatchMode no")
                lines.append("    StrictHostKeyChecking accept-new")

            case .password:
                lines.append("    BatchMode no")
                lines.append("    PubkeyAuthentication no")
                lines.append("    PasswordAuthentication yes")
                lines.append("    KbdInteractiveAuthentication yes")
                lines.append("    PreferredAuthentications keyboard-interactive,password")
                lines.append("    NumberOfPasswordPrompts 1")
                lines.append("    StrictHostKeyChecking accept-new")

            case .sshConfig:
                if let keyPath = remote.expandedIdentityFilePath.map(Self.sanitizeSingleLine), !keyPath.isEmpty {
                    lines.append("    IdentityFile \(Self.quoteSSHConfigPath(keyPath))")
                    lines.append("    IdentitiesOnly yes")
                }
                lines.append("    StrictHostKeyChecking accept-new")
            }

            lines.append("")
        }

        lines.append("Include ~/.ssh/config")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// Generates a non-secret `alias=credentialKey` map for hosts that have a stored secret in `CredentialStore`.
    public func generateAskpassHostsMap(for projects: [SyncProject]) -> String {
        var lines: [String] = []
        for project in projects where project.remote.needsManagedSSHConfig {
            guard project.remote.authMode == .password || project.remote.authMode == .privateKey else {
                continue
            }
            let key = CredentialStore.secretKey(for: project.id)
            if credentialStore.hasSecret(for: key) {
                let alias = project.remote.managedHostAlias(for: project.id)
                lines.append("\(alias)=\(key)")
            }
        }
        return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }

    /// Builds environment variables to inject into `ssh` when authenticating with an ephemeral or stored secret.
    public func askpassEnvironment(
        ephemeralSecret: String? = nil,
        credentialKey: String? = nil
    ) -> [String: String] {
        var env: [String: String] = [
            "SSH_ASKPASS": askpassScriptURL.path,
            "SSH_ASKPASS_REQUIRE": "force",
        ]
        if let credentialDirectoryPath, !credentialDirectoryPath.isEmpty {
            env[SSHAskpassCLI.credentialDirEnvVar] = credentialDirectoryPath
        }
        if let ephemeralSecret, !ephemeralSecret.isEmpty {
            let b64 = Data(ephemeralSecret.utf8).base64EncodedString()
            env["MINIBEAM_EPHEMERAL_SECRET_B64"] = b64
        } else if let credentialKey, !credentialKey.isEmpty {
            env["MINIBEAM_CRED_KEY"] = credentialKey
        }
        return env
    }

    /// Validates an SSH private key file's existence and POSIX permissions (`(mode & 0o077) == 0`).
    public static func validatePrivateKey(
        atPath rawPath: String,
        fileManager: FileManager = .default
    ) -> PrivateKeyValidationResult {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .empty
        }

        let expanded = (trimmed as NSString).expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: expanded, isDirectory: &isDirectory) else {
            return .notFound(expandedPath: expanded)
        }
        if isDirectory.boolValue {
            return .isDirectory(expandedPath: expanded)
        }
        guard fileManager.isReadableFile(atPath: expanded) else {
            return .unreadable(expandedPath: expanded)
        }

        if let attrs = try? fileManager.attributesOfItem(atPath: expanded),
           let posix = attrs[.posixPermissions] as? NSNumber
        {
            let mode = UInt16(posix.uint16Value & 0o777)
            if (mode & 0o077) != 0 {
                return .permissionsTooOpen(expandedPath: expanded, mode: mode)
            }
        }

        return .valid(expandedPath: expanded)
    }

    /// Restricts a private key file's permissions to `0600` (owner read/write only).
    public static func fixPrivateKeyPermissions(
        atPath rawPath: String,
        fileManager: FileManager = .default
    ) throws {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MiniBeamError.invalidConfiguration("私钥文件路径不能为空")
        }
        let expanded = (trimmed as NSString).expandingTildeInPath
        guard fileManager.fileExists(atPath: expanded) else {
            throw MiniBeamError.sshKeyNotFound(path: expanded)
        }
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: expanded)
    }

    // MARK: - Private Script Generation & File Helpers

    private func ensureDirectoriesLocked() throws {
        let fm = FileManager.default
        for dir in [baseDirectoryURL, binDirectoryURL] {
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(
                    at: dir,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            }
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
    }

    private func writeRuntimeScriptsLocked() throws {
        let askpassScript = renderAskpassScript()
        try writeFileAtomically(askpassScript, to: askpassScriptURL, permissions: 0o700)

        let sshWrapper = renderWrapperScript(binary: "/usr/bin/ssh")
        try writeFileAtomically(sshWrapper, to: sshWrapperURL, permissions: 0o700)

        let scpWrapper = renderWrapperScript(binary: "/usr/bin/scp")
        try writeFileAtomically(scpWrapper, to: scpWrapperURL, permissions: 0o700)
    }

    private func renderAskpassScript() -> String {
        let quotedExec = SSHService.shellSingleQuote(askpassExecutablePathProvider())
        let credDirExport: String
        if let credDir = credentialDirectoryPath, !credDir.isEmpty {
            credDirExport = "export \(SSHAskpassCLI.credentialDirEnvVar)=\(SSHService.shellSingleQuote(credDir))\n"
        } else {
            credDirExport = ""
        }

        return """
        #!/bin/sh
        set -eu

        PROMPT="${1:-}"
        case "$PROMPT" in
          *"continue connecting"*|*"yes/no"*|*"fingerprint"*)
            exit 1
            ;;
        esac

        if [ -n "${MINIBEAM_EPHEMERAL_SECRET_B64:-}" ]; then
          printf '%s' "$MINIBEAM_EPHEMERAL_SECRET_B64" | /usr/bin/base64 -D
          printf '\\n'
          exit 0
        fi

        if [ -n "${MINIBEAM_CRED_KEY:-}" ]; then
          \(credDirExport)exec \(quotedExec) \(SSHAskpassCLI.flag) "$MINIBEAM_CRED_KEY"
        fi

        exit 1
        """
    }

    private func renderWrapperScript(binary: String) -> String {
        let quotedConfig = SSHService.shellSingleQuote(configFileURL.path)
        let quotedMap = SSHService.shellSingleQuote(askpassHostsFileURL.path)
        let quotedAskpass = SSHService.shellSingleQuote(askpassScriptURL.path)

        return """
        #!/bin/sh
        set -eu

        CONFIG_FILE=\(quotedConfig)
        MAP_FILE=\(quotedMap)
        ASKPASS_SCRIPT=\(quotedAskpass)

        MANAGED_ALIAS=""
        for arg in "$@"; do
          candidate="${arg##*@}"
          candidate="${candidate%%:*}"
          case "$candidate" in
            minibeam-host-*)
              MANAGED_ALIAS="$candidate"
              break
              ;;
          esac
        done

        CRED_KEY=""
        if [ -n "$MANAGED_ALIAS" ] && [ -r "$MAP_FILE" ]; then
          while IFS='=' read -r alias key || [ -n "$alias" ]; do
            if [ "$alias" = "$MANAGED_ALIAS" ] && [ -n "$key" ]; then
              CRED_KEY="$key"
              break
            fi
          done < "$MAP_FILE"
        fi

        if [ -n "$CRED_KEY" ]; then
          export SSH_ASKPASS="$ASKPASS_SCRIPT"
          export SSH_ASKPASS_REQUIRE=force
          export MINIBEAM_CRED_KEY="$CRED_KEY"
          unset DISPLAY
        else
          export SSH_ASKPASS_REQUIRE=never
          unset SSH_ASKPASS
          unset MINIBEAM_CRED_KEY
          unset DISPLAY
        fi

        exec \(binary) -F "$CONFIG_FILE" "$@"
        """
    }

    private func writeFileAtomically(_ content: String, to destination: URL, permissions: Int) throws {
        let fm = FileManager.default
        let data = Data(content.utf8)
        let tempURL = destination
            .deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).tmp-\(UUID().uuidString)")

        let created = fm.createFile(
            atPath: tempURL.path,
            contents: data,
            attributes: [.posixPermissions: permissions]
        )
        guard created else {
            throw MiniBeamError.unknown("无法写入 SSH 运行时文件：\(destination.lastPathComponent)")
        }

        do {
            try fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: tempURL.path)
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: destination)
            }
            try fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: destination.path)
        } catch {
            try? fm.removeItem(at: tempURL)
            throw error
        }
    }

    private static func sanitizeSingleLine(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func formatSSHConfigToken(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\"", with: "")
        if escaped.contains(where: \.isWhitespace) {
            return "\"\(escaped)\""
        }
        return escaped
    }

    private static func quoteSSHConfigPath(_ path: String) -> String {
        let sanitized = path.replacingOccurrences(of: "\"", with: "")
        return "\"\(sanitized)\""
    }
}
