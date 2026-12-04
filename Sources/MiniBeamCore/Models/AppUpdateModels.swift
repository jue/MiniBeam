import Foundation

/// Semantic version representation supporting `v` prefixes, 2- or 3-component versions, and SemVer pre-release identifiers.
public struct SemanticVersion: Comparable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [String]

    public init(major: Int, minor: Int, patch: Int, prerelease: [String] = []) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    public init?(parsing raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }

        // Strip build metadata (+...)
        if let plusIndex = trimmed.firstIndex(of: "+") {
            trimmed = String(trimmed[..<plusIndex])
        }

        let dashParts = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let corePart = String(dashParts[0])
        let prereleasePart: [String]
        if dashParts.count > 1 {
            let rawIdentifiers = dashParts[1].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !rawIdentifiers.isEmpty, rawIdentifiers.allSatisfy({ !$0.isEmpty }) else {
                return nil
            }
            prereleasePart = rawIdentifiers
        } else {
            prereleasePart = []
        }

        let numericTokens = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard numericTokens.count >= 2 && numericTokens.count <= 3 else {
            return nil
        }

        guard let major = Int(numericTokens[0]), major >= 0,
              let minor = Int(numericTokens[1]), minor >= 0 else {
            return nil
        }

        let patch: Int
        if numericTokens.count == 3 {
            guard let parsedPatch = Int(numericTokens[2]), parsedPatch >= 0 else {
                return nil
            }
            patch = parsedPatch
        } else {
            patch = 0
        }

        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prereleasePart
    }

    public var normalizedString: String {
        let base = "\(major).\(minor).\(patch)"
        if prerelease.isEmpty {
            return base
        }
        return "\(base)-\(prerelease.joined(separator: "."))"
    }

    public var tagString: String {
        "v\(normalizedString)"
    }

    public var isPrerelease: Bool {
        !prerelease.isEmpty
    }

    public var description: String {
        normalizedString
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        // A normal release has higher precedence than a pre-release of the same major.minor.patch.
        if lhs.prerelease.isEmpty && rhs.prerelease.isEmpty { return false }
        if lhs.prerelease.isEmpty { return false }
        if rhs.prerelease.isEmpty { return true }

        let count = min(lhs.prerelease.count, rhs.prerelease.count)
        for index in 0..<count {
            let left = lhs.prerelease[index]
            let right = rhs.prerelease[index]
            if left == right { continue }

            let leftInt = Int(left)
            let rightInt = Int(right)
            switch (leftInt, rightInt) {
            case let (l?, r?):
                return l < r
            case (_?, nil):
                // Numeric identifiers always have lower precedence than non-numeric identifiers in SemVer 2.0
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return left < right
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}

public struct AppReleaseAsset: Codable, Sendable, Equatable {
    public let name: String
    public let downloadURL: URL
    public let size: Int64

    public init(name: String, downloadURL: URL, size: Int64) {
        self.name = name
        self.downloadURL = downloadURL
        self.size = size
    }
}

public struct AppReleaseInfo: Codable, Sendable, Equatable {
    public let version: SemanticVersion
    public let tagName: String
    public let title: String
    public let notes: String
    public let htmlURL: URL
    public let publishedAt: Date?
    public let zipAsset: AppReleaseAsset?
    public let dmgAsset: AppReleaseAsset?
    public let checksumAsset: AppReleaseAsset?

    public init(
        version: SemanticVersion,
        tagName: String,
        title: String,
        notes: String,
        htmlURL: URL,
        publishedAt: Date? = nil,
        zipAsset: AppReleaseAsset? = nil,
        dmgAsset: AppReleaseAsset? = nil,
        checksumAsset: AppReleaseAsset? = nil
    ) {
        self.version = version
        self.tagName = tagName
        self.title = title
        self.notes = notes
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.zipAsset = zipAsset
        self.dmgAsset = dmgAsset
        self.checksumAsset = checksumAsset
    }

    public var versionString: String {
        version.normalizedString
    }

    public var displayVersion: String {
        "v\(version.normalizedString)"
    }

    public var canInstallInApp: Bool {
        zipAsset != nil
    }

    public var preferredBrowserDownloadURL: URL {
        dmgAsset?.downloadURL ?? zipAsset?.downloadURL ?? htmlURL
    }
}

public enum AppUpdateCheckResult: Sendable, Equatable {
    case upToDate(currentVersion: SemanticVersion)
    case updateAvailable(AppReleaseInfo)
}

public struct PreparedAppUpdate: Sendable, Equatable {
    public let release: AppReleaseInfo
    public let stagingDirectory: URL
    public let extractedAppBundleURL: URL

    public init(release: AppReleaseInfo, stagingDirectory: URL, extractedAppBundleURL: URL) {
        self.release = release
        self.stagingDirectory = stagingDirectory
        self.extractedAppBundleURL = extractedAppBundleURL
    }
}

public enum AppUpdateError: Error, LocalizedError, Sendable, Equatable {
    case invalidRepository(String)
    case invalidCurrentVersion(String)
    case networkFailure(String)
    case rateLimited
    case invalidReleasePayload(String)
    case missingInstallableAsset
    case downloadFailed(String)
    case checksumMismatch(expected: String, actual: String)
    case extractionFailed(String)
    case invalidExtractedBundle(String)
    case notRunningFromAppBundle
    case readOnlyInstallLocation(path: String)
    case permissionDenied(path: String)
    case installerLaunchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRepository(let repo):
            return "更新源仓库配置无效：\(repo)"
        case .invalidCurrentVersion(let version):
            return "当前应用版本号格式无效：\(version)"
        case .networkFailure(let detail):
            return "检查或下载更新失败：\(detail)"
        case .rateLimited:
            return "GitHub API 请求过于频繁，请稍后再试或直接前往 Releases 页面查看。"
        case .invalidReleasePayload(let detail):
            return "解析版本发布信息失败：\(detail)"
        case .missingInstallableAsset:
            return "该版本未提供适用于当前架构的自动升级压缩包，请前往下载页面手动安装。"
        case .downloadFailed(let detail):
            return "下载更新包失败：\(detail)"
        case .checksumMismatch:
            return "更新包 SHA-256 完整性校验未通过，已中止升级以保障安全。"
        case .extractionFailed(let detail):
            return "解压更新包失败：\(detail)"
        case .invalidExtractedBundle(let detail):
            return "更新包校验未通过：\(detail)"
        case .notRunningFromAppBundle:
            return "当前实例未以 .app 应用包运行，无法执行原地替换升级。"
        case .readOnlyInstallLocation(let path):
            return "当前应用位于只读目录（\(path)），请先将 MiniBeam.app 拖入「应用程序」文件夹后再升级。"
        case .permissionDenied(let path):
            return "当前账户对安装目录无写入权限（\(path)），请前往 GitHub 下载新版手动覆盖。"
        case .installerLaunchFailed(let detail):
            return "启动更新替换助手失败：\(detail)"
        }
    }
}
