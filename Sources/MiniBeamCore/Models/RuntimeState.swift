import Foundation

public enum SyncPhase: Sendable, Equatable {
    case idle
    case prechecking
    case starting
    case syncing(detail: String?)
    case watching
    case stopping
    case error(MiniBeamError)

    public var isActive: Bool {
        switch self {
        case .prechecking, .starting, .syncing, .watching, .stopping:
            return true
        case .idle, .error:
            return false
        }
    }

    public var isSyncingLike: Bool {
        switch self {
        case .prechecking, .starting, .syncing, .stopping:
            return true
        case .idle, .watching, .error:
            return false
        }
    }

    public var shortLabel: String {
        switch self {
        case .idle: return "已停止"
        case .prechecking: return "检查中"
        case .starting: return "启动中"
        case .syncing: return "同步中"
        case .watching: return "实时同步"
        case .stopping: return "停止中"
        case .error: return "同步异常"
        }
    }

    public var detailLabel: String? {
        switch self {
        case .prechecking:
            return "正在检查远程连接"
        case .starting:
            return "正在建立同步通道"
        case .syncing(let detail):
            if let trimmed = detail?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
            return nil
        case .stopping:
            return "正在停止同步"
        case .idle, .watching, .error:
            return nil
        }
    }
}

public struct ProjectRuntimeState: Sendable, Equatable {
    public var phase: SyncPhase
    public var lastSyncedAt: Date?
    public var activeConfigSignature: String?
    public var pendingAutoOpenDevTools: Bool
    public var isOpeningDevTools: Bool
    public var isFlushing: Bool
    public var rawMutagenStatus: String?

    public init(
        phase: SyncPhase = .idle,
        lastSyncedAt: Date? = nil,
        activeConfigSignature: String? = nil,
        pendingAutoOpenDevTools: Bool = false,
        isOpeningDevTools: Bool = false,
        isFlushing: Bool = false,
        rawMutagenStatus: String? = nil
    ) {
        self.phase = phase
        self.lastSyncedAt = lastSyncedAt
        self.activeConfigSignature = activeConfigSignature
        self.pendingAutoOpenDevTools = pendingAutoOpenDevTools
        self.isOpeningDevTools = isOpeningDevTools
        self.isFlushing = isFlushing
        self.rawMutagenStatus = rawMutagenStatus
    }
}

public enum GlobalMenuBarStatus: String, Sendable, Equatable {
    case idle
    case watching
    case syncing
    case error

    public var displayTitle: String {
        switch self {
        case .idle: return "空闲"
        case .watching: return "实时同步中"
        case .syncing: return "正在同步"
        case .error: return "存在异常"
        }
    }

    public static func aggregate(from states: [ProjectRuntimeState]) -> GlobalMenuBarStatus {
        var hasError = false
        var hasSyncing = false
        var hasWatching = false

        for state in states {
            switch state.phase {
            case .error:
                hasError = true
            case .prechecking, .starting, .syncing, .stopping:
                hasSyncing = true
            case .watching:
                hasWatching = true
            case .idle:
                break
            }
        }

        if hasError { return .error }
        if hasSyncing { return .syncing }
        if hasWatching { return .watching }
        return .idle
    }
}
