import Foundation

public enum QuitBehavior: String, Codable, CaseIterable, Sendable {
    case ask
    case keepRunning
    case terminateAll

    public var displayName: String {
        switch self {
        case .ask: return "每次退出时询问"
        case .keepRunning: return "保留后台同步"
        case .terminateAll: return "停止所有同步任务"
        }
    }
}

public struct GlobalSettings: Codable, Sendable, Equatable {
    public var weChatCLIPath: String
    public var defaultLocalBaseDir: String
    public var mutagenBinaryPath: String?
    public var quitBehavior: QuitBehavior
    public var launchAtLogin: Bool
    public var autoCheckUpdates: Bool
    public var skippedUpdateVersion: String?

    public static let defaultWeChatCLIPath = "/Applications/wechatwebdevtools.app/Contents/MacOS/cli"
    public static let defaultLocalBaseDirectory = "~/MiniBeam"

    private enum CodingKeys: String, CodingKey {
        case weChatCLIPath
        case defaultLocalBaseDir
        case mutagenBinaryPath
        case quitBehavior
        case launchAtLogin
        case autoCheckUpdates
        case skippedUpdateVersion
    }

    public init(
        weChatCLIPath: String = GlobalSettings.defaultWeChatCLIPath,
        defaultLocalBaseDir: String = GlobalSettings.defaultLocalBaseDirectory,
        mutagenBinaryPath: String? = nil,
        quitBehavior: QuitBehavior = .ask,
        launchAtLogin: Bool = false,
        autoCheckUpdates: Bool = true,
        skippedUpdateVersion: String? = nil
    ) {
        self.weChatCLIPath = weChatCLIPath
        self.defaultLocalBaseDir = defaultLocalBaseDir
        self.mutagenBinaryPath = mutagenBinaryPath
        self.quitBehavior = quitBehavior
        self.launchAtLogin = launchAtLogin
        self.autoCheckUpdates = autoCheckUpdates
        self.skippedUpdateVersion = skippedUpdateVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawWeChat = try container.decodeIfPresent(String.self, forKey: .weChatCLIPath) ?? Self.defaultWeChatCLIPath
        self.weChatCLIPath = Self.normalizeWeChatCLIPath(rawWeChat)
        let rawBaseDir = try container.decodeIfPresent(String.self, forKey: .defaultLocalBaseDir)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultLocalBaseDir = (rawBaseDir?.isEmpty == false) ? rawBaseDir! : Self.defaultLocalBaseDirectory
        self.mutagenBinaryPath = try container.decodeIfPresent(String.self, forKey: .mutagenBinaryPath)
        self.quitBehavior = try container.decodeIfPresent(QuitBehavior.self, forKey: .quitBehavior) ?? .ask
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.autoCheckUpdates = try container.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? true
        let rawSkipped = try container.decodeIfPresent(String.self, forKey: .skippedUpdateVersion)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.skippedUpdateVersion = (rawSkipped?.isEmpty == false) ? rawSkipped : nil
    }

    /// Normalizes a WeChat DevTools path: trims whitespace, falls back to the default CLI path when empty,
    /// and converts `.app` bundle paths (with or without trailing `/`) to `<bundle>.app/Contents/MacOS/cli`.
    public static func normalizeWeChatCLIPath(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return defaultWeChatCLIPath
        }
        var stripped = trimmed
        while stripped.count > 1 && stripped.hasSuffix("/") {
            stripped.removeLast()
        }
        if stripped.lowercased().hasSuffix(".app") {
            return "\(stripped)/Contents/MacOS/cli"
        }
        return trimmed
    }
}

public struct AppConfig: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var globalSettings: GlobalSettings
    public var projects: [SyncProject]
    public var hasCompletedOnboarding: Bool

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case globalSettings
        case projects
        case hasCompletedOnboarding
    }

    public init(
        schemaVersion: Int = AppConfig.currentSchemaVersion,
        globalSettings: GlobalSettings = .init(),
        projects: [SyncProject] = [],
        hasCompletedOnboarding: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.globalSettings = globalSettings
        self.projects = projects
        self.hasCompletedOnboarding = hasCompletedOnboarding
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? AppConfig.currentSchemaVersion
        self.globalSettings = try container.decodeIfPresent(GlobalSettings.self, forKey: .globalSettings) ?? .init()
        let projects = try container.decodeIfPresent([SyncProject].self, forKey: .projects) ?? []
        self.projects = projects
        self.hasCompletedOnboarding = try container.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? !projects.isEmpty
    }
}
