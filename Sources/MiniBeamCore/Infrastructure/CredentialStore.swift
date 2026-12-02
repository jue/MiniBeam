import CryptoKit
import Foundation
import os

public protocol CredentialStoring: Sendable {
    func saveSecret(_ secret: String, for key: String) throws
    func loadSecret(for key: String) -> String?
    func hasSecret(for key: String) -> Bool
    func deleteSecret(for key: String)
}

/// Zero-prompt, AES-256-GCM encrypted local credential vault for SSH passwords and key passphrases.
///
/// Security architecture:
/// - Secrets are NEVER written to `config.json` or any plaintext script/file.
/// - Vault directory (`~/Library/Application Support/MiniBeam/credentials/`) uses POSIX `0700`
///   and both `.vault.key` (256-bit random master key) and `vault.enc` (AES-GCM sealed JSON map)
///   are written atomically with POSIX `0600` (owner-only read/write, matching `~/.ssh/id_*`).
/// - Avoids macOS login Keychain `SecItemCopyMatching` ACL prompts on ad-hoc signed binaries
///   across rebuilds and allows headless background Mutagen daemon `SSH_ASKPASS` subprocesses
///   to retrieve secrets reliably with zero blocking system password modals.
public final class CredentialStore: CredentialStoring, Sendable {
    public static let shared = CredentialStore()

    public let directoryURL: URL
    private let keyFileURL: URL
    private let vaultFileURL: URL
    private let lock = OSAllocatedUnfairLock<Void>(initialState: ())

    public static func defaultDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("MiniBeam", isDirectory: true)
            .appendingPathComponent("credentials", isDirectory: true)
    }

    public static func secretKey(for projectID: UUID) -> String {
        "project-\(projectID.uuidString.lowercased())"
    }

    public init(directoryURL: URL? = nil) {
        let dir = directoryURL ?? Self.defaultDirectoryURL()
        self.directoryURL = dir
        self.keyFileURL = dir.appendingPathComponent(".vault.key")
        self.vaultFileURL = dir.appendingPathComponent("vault.enc")
    }

    public func saveSecret(_ secret: String, for key: String) throws {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw MiniBeamError.invalidConfiguration("凭据键不能为空")
        }

        try lock.withLock {
            try ensureSecureDirectory()
            let masterKey = try loadOrCreateMasterKey()
            var entries = (try? readVaultLocked(using: masterKey)) ?? [:]
            entries[trimmedKey] = secret
            try writeVaultLocked(entries, using: masterKey)
        }
    }

    public func loadSecret(for key: String) -> String? {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return nil }

        return lock.withLock {
            guard let masterKey = loadExistingMasterKey(),
                  let entries = try? readVaultLocked(using: masterKey)
            else {
                return nil
            }
            return entries[trimmedKey]
        }
    }

    public func hasSecret(for key: String) -> Bool {
        guard let value = loadSecret(for: key) else { return false }
        return !value.isEmpty
    }

    public func deleteSecret(for key: String) {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return }

        lock.withLock {
            guard let masterKey = loadExistingMasterKey(),
                  var entries = try? readVaultLocked(using: masterKey),
                  entries.removeValue(forKey: trimmedKey) != nil
            else {
                return
            }
            try? writeVaultLocked(entries, using: masterKey)
        }
    }

    // MARK: - Internal Encrypted Vault Operations

    private func ensureSecureDirectory() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directoryURL.path) {
            try fm.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)
    }

    private func loadExistingMasterKey() -> SymmetricKey? {
        guard let keyData = try? Data(contentsOf: keyFileURL), keyData.count == 32 else {
            return nil
        }
        return SymmetricKey(data: keyData)
    }

    private func loadOrCreateMasterKey() throws -> SymmetricKey {
        if let existing = loadExistingMasterKey() {
            return existing
        }

        let newKey = SymmetricKey(size: .bits256)
        let keyData = newKey.withUnsafeBytes { Data($0) }
        try writeSecureFileAtomically(keyData, to: keyFileURL, permissions: 0o600)
        return newKey
    }

    private func readVaultLocked(using key: SymmetricKey) throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: vaultFileURL.path) else {
            return [:]
        }
        let sealedData = try Data(contentsOf: vaultFileURL)
        guard !sealedData.isEmpty else { return [:] }
        let sealedBox = try AES.GCM.SealedBox(combined: sealedData)
        let plaintext = try AES.GCM.open(sealedBox, using: key)
        return try JSONDecoder().decode([String: String].self, from: plaintext)
    }

    private func writeVaultLocked(_ entries: [String: String], using key: SymmetricKey) throws {
        let plaintext = try JSONEncoder().encode(entries)
        let sealedBox = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealedBox.combined else {
            throw MiniBeamError.unknown("无法生成加密凭据数据")
        }
        try writeSecureFileAtomically(combined, to: vaultFileURL, permissions: 0o600)
    }

    /// Writes data to a temporary sibling file with strict permissions before atomically replacing destination.
    private func writeSecureFileAtomically(_ data: Data, to destination: URL, permissions: Int) throws {
        let fm = FileManager.default
        let tempURL = destination
            .deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).tmp-\(UUID().uuidString)")

        let created = fm.createFile(
            atPath: tempURL.path,
            contents: data,
            attributes: [.posixPermissions: permissions]
        )
        guard created else {
            throw MiniBeamError.unknown("无法写入安全凭据文件：\(destination.lastPathComponent)")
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
}
