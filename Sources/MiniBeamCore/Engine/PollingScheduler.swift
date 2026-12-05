import Foundation

public enum PollingMode: Sendable, Equatable {
    case suspended
    case fast       // 1.0s - UI visible & syncing/starting
    case normal     // 2.0s - UI visible & watching
    case background // 6.0s - UI hidden & active sessions

    public var intervalSeconds: TimeInterval? {
        switch self {
        case .suspended: return nil
        case .fast: return 1.0
        case .normal: return 2.0
        case .background: return 6.0
        }
    }

    public static func resolve(
        uiVisible: Bool,
        states: [ProjectRuntimeState]
    ) -> PollingMode {
        let hasActive = states.contains { $0.hasAnyActiveSession }
        guard hasActive else { return .suspended }

        if !uiVisible {
            return .background
        }

        let hasSyncing = states.contains { $0.hasAnyTransitioningOrSyncing }
        return hasSyncing ? .fast : .normal
    }

    public static func resolve(
        popoverVisible: Bool,
        states: [ProjectRuntimeState]
    ) -> PollingMode {
        resolve(uiVisible: popoverVisible, states: states)
    }
}

public actor PollingScheduler {
    private var currentMode: PollingMode = .suspended
    private var loopTask: Task<Void, Never>?
    private let onTick: @Sendable () async -> Void

    public init(onTick: @escaping @Sendable () async -> Void) {
        self.onTick = onTick
    }

    public func updateMode(_ newMode: PollingMode) {
        guard newMode != currentMode else { return }
        currentMode = newMode
        restartLoopIfNeeded()
    }

    public func stop() {
        currentMode = .suspended
        loopTask?.cancel()
        loopTask = nil
    }

    private func restartLoopIfNeeded() {
        loopTask?.cancel()
        loopTask = nil

        guard let interval = currentMode.intervalSeconds else { return }

        let tickHandler = onTick
        loopTask = Task {
            while !Task.isCancelled {
                let nanos = UInt64(interval * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled else { break }
                await tickHandler()
            }
        }
    }
}
