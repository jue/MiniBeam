import Foundation

public enum MutagenSource: String, Sendable, Equatable {
    case custom
    case bundled
    case system
    case missing

    public var displayTitle: String {
        switch self {
        case .custom:
            return "自定义路径"
        case .bundled:
            return "内置精简引擎"
        case .system:
            return "系统已安装"
        case .missing:
            return "未安装"
        }
    }
}

public struct MutagenResolution: Sendable, Equatable {
    public let source: MutagenSource
    public let path: String?

    public init(source: MutagenSource, path: String?) {
        self.source = source
        self.path = path
    }

    public var isAvailable: Bool {
        source != .missing && path != nil
    }
}

public struct EnvironmentResolver: Sendable {
    public static let preferredSearchPaths: [String] = [
        "/opt/homebrew/bin",
        "/opt/homebrew/sbin",
        "/usr/local/bin",
        "/usr/local/sbin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin",
    ]

    private let searchPaths: [String]
    private let includeProcessPath: Bool

    public init(
        searchPaths: [String] = EnvironmentResolver.preferredSearchPaths,
        includeProcessPath: Bool = true
    ) {
        self.searchPaths = searchPaths
        self.includeProcessPath = includeProcessPath
    }

    /// Builds a clean environment dictionary for child processes launched from a macOS GUI app.
    /// Prepends Homebrew & standard paths, disables interactive SSH password prompts,
    /// and overlays any per-invocation environment variables.
    public func buildEnvironment(
        base: [String: String] = ProcessInfo.processInfo.environment,
        extraPaths: [String] = [],
        extraEnvironment: [String: String] = [:]
    ) -> [String: String] {
        var env = base

        let existingParts: [String]
        if includeProcessPath {
            existingParts = (env["PATH"] ?? "")
                .split(separator: ":")
                .map(String.init)
                .filter { !$0.isEmpty }
        } else {
            existingParts = []
        }

        var merged: [String] = []
        var seen = Set<String>()
        for path in extraPaths + searchPaths + existingParts {
            let expanded = (path as NSString).expandingTildeInPath
            if seen.insert(expanded).inserted {
                merged.append(expanded)
            }
        }

        env["PATH"] = merged.joined(separator: ":")
        // Prevent SSH or Mutagen-invoked SSH from hanging on interactive password/passphrase prompts.
        env["SSH_ASKPASS_REQUIRE"] = "never"
        env["GIT_TERMINAL_PROMPT"] = "0"
        if env["LANG"] == nil {
            env["LANG"] = "en_US.UTF-8"
        }
        for (key, value) in extraEnvironment {
            env[key] = value
        }
        return env
    }

    /// Locates an executable either by explicit path or across the augmented PATH.
    public func resolveExecutable(
        named name: String,
        preferredPath: String? = nil,
        fileManager: FileManager = .default
    ) -> String? {
        if let validPreferred = validatedExecutablePath(preferredPath, fileManager: fileManager) {
            return validPreferred
        }

        if name.hasPrefix("/") || name.hasPrefix("~") {
            let expanded = (name as NSString).expandingTildeInPath
            return isExecutableRegularFile(atPath: expanded, fileManager: fileManager) ? expanded : nil
        }

        let env = buildEnvironment()
        let paths = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in paths {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if isExecutableRegularFile(atPath: candidate, fileManager: fileManager) {
                return candidate
            }
        }
        return nil
    }

    /// Resolves Mutagen with strict priority: custom > bundled > system > missing.
    public func resolveMutagen(
        customPath: String? = nil,
        bundledPath: String? = nil,
        fileManager: FileManager = .default
    ) -> MutagenResolution {
        if let validCustom = validatedExecutablePath(customPath, fileManager: fileManager) {
            return MutagenResolution(source: .custom, path: validCustom)
        }

        if let validBundled = validatedExecutablePath(bundledPath, fileManager: fileManager) {
            return MutagenResolution(source: .bundled, path: validBundled)
        }

        if let systemPath = resolveExecutable(named: "mutagen", preferredPath: nil, fileManager: fileManager) {
            return MutagenResolution(source: .system, path: systemPath)
        }

        return MutagenResolution(source: .missing, path: nil)
    }

    public func validatedExecutablePath(
        _ rawPath: String?,
        fileManager: FileManager = .default
    ) -> String? {
        guard let rawPath else { return nil }
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        return isExecutableRegularFile(atPath: expanded, fileManager: fileManager) ? expanded : nil
    }

    public func isExecutableRegularFile(atPath path: String, fileManager: FileManager = .default) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return false
        }
        return fileManager.isExecutableFile(atPath: path)
    }
}
