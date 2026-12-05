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

public enum TunnelPhase: Sendable, Equatable {
    case idle
    case starting
    case connecting(detail: String?)
    case forwarding
    case stopping
    case error(MiniBeamError)

    public var isActive: Bool {
        switch self {
        case .starting, .connecting, .forwarding, .stopping:
            return true
        case .idle, .error:
            return false
        }
    }

    public var isTransitioning: Bool {
        switch self {
        case .starting, .connecting, .stopping:
            return true
        case .idle, .forwarding, .error:
            return false
        }
    }

    public var shortLabel: String {
        switch self {
        case .idle: return "已停止"
        case .starting: return "启动中"
        case .connecting: return "连接中"
        case .forwarding: return "隧道已通"
        case .stopping: return "停止中"
        case .error: return "隧道异常"
        }
    }

    public var detailLabel: String? {
        switch self {
        case .starting:
            return "正在建立端口隧道"
        case .connecting(let detail):
            if let trimmed = detail?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
            return "正在连接远程端口"
        case .stopping:
            return "正在关闭隧道"
        case .idle, .forwarding, .error:
            return nil
        }
    }
}

public struct TunnelRuntimeState: Sendable, Equatable {
    public var ruleID: UUID
    public var phase: TunnelPhase
    public var activeSignature: String?
    public var openConnections: Int
    public var totalConnections: Int
    public var rawMutagenStatus: String?

    public init(
        ruleID: UUID,
        phase: TunnelPhase = .idle,
        activeSignature: String? = nil,
        openConnections: Int = 0,
        totalConnections: Int = 0,
        rawMutagenStatus: String? = nil
    ) {
        self.ruleID = ruleID
        self.phase = phase
        self.activeSignature = activeSignature
        self.openConnections = openConnections
        self.totalConnections = totalConnections
        self.rawMutagenStatus = rawMutagenStatus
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
    public var tunnelStates: [UUID: TunnelRuntimeState]
    public var pendingAutoOpenBrowserRuleIDs: Set<UUID>

    public init(
        phase: SyncPhase = .idle,
        lastSyncedAt: Date? = nil,
        activeConfigSignature: String? = nil,
        pendingAutoOpenDevTools: Bool = false,
        isOpeningDevTools: Bool = false,
        isFlushing: Bool = false,
        rawMutagenStatus: String? = nil,
        tunnelStates: [UUID: TunnelRuntimeState] = [:],
        pendingAutoOpenBrowserRuleIDs: Set<UUID> = []
    ) {
        self.phase = phase
        self.lastSyncedAt = lastSyncedAt
        self.activeConfigSignature = activeConfigSignature
        self.pendingAutoOpenDevTools = pendingAutoOpenDevTools
        self.isOpeningDevTools = isOpeningDevTools
        self.isFlushing = isFlushing
        self.rawMutagenStatus = rawMutagenStatus
        self.tunnelStates = tunnelStates
        self.pendingAutoOpenBrowserRuleIDs = pendingAutoOpenBrowserRuleIDs
    }

    public func tunnelState(for ruleID: UUID) -> TunnelRuntimeState {
        tunnelStates[ruleID] ?? TunnelRuntimeState(ruleID: ruleID)
    }

    public var activeTunnelCount: Int {
        tunnelStates.values.filter { $0.phase.isActive }.count
    }

    public var forwardingTunnelCount: Int {
        tunnelStates.values.filter { $0.phase == .forwarding }.count
    }

    public var hasTunnelError: Bool {
        tunnelStates.values.contains {
            if case .error = $0.phase { return true }
            return false
        }
    }

    public var firstTunnelError: MiniBeamError? {
        for tunnel in tunnelStates.values {
            if case .error(let err) = tunnel.phase {
                return err
            }
        }
        return nil
    }

    /// Whether either file sync or any port tunnel is active for this project.
    public var hasAnyActiveSession: Bool {
        phase.isActive || activeTunnelCount > 0
    }

    /// Whether either file sync or any port tunnel is currently starting/connecting/stopping/syncing.
    public var hasAnyTransitioningOrSyncing: Bool {
        phase.isSyncingLike || tunnelStates.values.contains { $0.phase.isTransitioning }
    }

    public var hasAnyError: Bool {
        if case .error = phase { return true }
        return hasTunnelError
    }

    /// Effective phase for `.portOnly` projects (summarizing their port tunnels as a `SyncPhase` for compact badges)
    /// or returning `phase` directly for standard file-sync projects.
    public func effectiveDisplayPhase(for framework: FrameworkType) -> SyncPhase {
        guard framework == .portOnly else {
            return phase
        }
        if case .prechecking = phase { return .prechecking }
        if case .starting = phase { return .starting }
        if case .stopping = phase { return .stopping }
        if case .error(let err) = phase { return .error(err) }

        if let err = firstTunnelError {
            return .error(err)
        }
        if tunnelStates.values.contains(where: { $0.phase.isTransitioning }) {
            return .syncing(detail: "连接隧道")
        }
        if forwardingTunnelCount > 0 {
            return .watching
        }
        return .idle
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

            for tunnel in state.tunnelStates.values {
                switch tunnel.phase {
                case .error:
                    hasError = true
                case .starting, .connecting, .stopping:
                    hasSyncing = true
                case .forwarding:
                    hasWatching = true
                case .idle:
                    break
                }
            }
        }

        if hasError { return .error }
        if hasSyncing { return .syncing }
        if hasWatching { return .watching }
        return .idle
    }
}
