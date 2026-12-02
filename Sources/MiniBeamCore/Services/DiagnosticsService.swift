import Foundation

public struct EnvironmentDiagnostics: Sendable, Equatable {
    public let mutagenInstalled: Bool
    public let mutagenPath: String?
    public let mutagenVersion: String?
    public let mutagenSource: MutagenSource
    public let weChatCLIInstalled: Bool
    public let weChatCLIPath: String
    public let checkedAt: Date

    public init(
        mutagenInstalled: Bool,
        mutagenPath: String?,
        mutagenVersion: String?,
        mutagenSource: MutagenSource = .missing,
        weChatCLIInstalled: Bool,
        weChatCLIPath: String,
        checkedAt: Date = Date()
    ) {
        self.mutagenInstalled = mutagenInstalled
        self.mutagenPath = mutagenPath
        self.mutagenVersion = mutagenVersion
        self.mutagenSource = mutagenSource
        self.weChatCLIInstalled = weChatCLIInstalled
        self.weChatCLIPath = weChatCLIPath
        self.checkedAt = checkedAt
    }

    public var isReadyForSync: Bool {
        mutagenInstalled
    }

    public var isFullyReady: Bool {
        mutagenInstalled && weChatCLIInstalled
    }
}

public struct DiagnosticsService: Sendable {
    private let mutagenService: MutagenService
    private let weChatService: WeChatDevToolsService

    public init(
        mutagenService: MutagenService,
        weChatService: WeChatDevToolsService
    ) {
        self.mutagenService = mutagenService
        self.weChatService = weChatService
    }

    public func runCheck() async -> EnvironmentDiagnostics {
        let resolution = mutagenService.resolveBinary()
        var mutagenVersion: String? = nil
        if resolution.isAvailable {
            mutagenVersion = try? await mutagenService.version()
        }

        let weChatPath = weChatService.resolvedCLIPath()
        let weChatOK = weChatService.isCLIAvailable()

        return EnvironmentDiagnostics(
            mutagenInstalled: resolution.isAvailable,
            mutagenPath: resolution.path,
            mutagenVersion: mutagenVersion,
            mutagenSource: resolution.source,
            weChatCLIInstalled: weChatOK,
            weChatCLIPath: weChatPath,
            checkedAt: Date()
        )
    }
}
