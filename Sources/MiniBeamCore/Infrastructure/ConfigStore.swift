import Foundation

public final class ConfigStore: Sendable {
    public let configFileURL: URL

    public init(configFileURL: URL? = nil) {
        if let configFileURL {
            self.configFileURL = configFileURL
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.configFileURL = appSupport
                .appendingPathComponent("MiniBeam", isDirectory: true)
                .appendingPathComponent("config.json")
        }
    }

    public func load() throws -> AppConfig {
        let fm = FileManager.default
        guard fm.fileExists(atPath: configFileURL.path) else {
            return AppConfig()
        }

        let data = try Data(contentsOf: configFileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(AppConfig.self, from: data)
    }

    public func save(_ config: AppConfig) throws {
        let fm = FileManager.default
        let dir = configFileURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(config)
        try data.write(to: configFileURL, options: [.atomic])
    }
}
