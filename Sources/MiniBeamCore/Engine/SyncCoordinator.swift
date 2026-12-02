import Foundation

public struct SyncCoordinatorCallbacks: Sendable {
    public let onStatesUpdated: @Sendable ([UUID: ProjectRuntimeState]) -> Void
    public let onWeChatError: @Sendable (UUID, MiniBeamError) -> Void

    public init(
        onStatesUpdated: @escaping @Sendable ([UUID: ProjectRuntimeState]) -> Void = { _ in },
        onWeChatError: @escaping @Sendable (UUID, MiniBeamError) -> Void = { _, _ in }
    ) {
        self.onStatesUpdated = onStatesUpdated
        self.onWeChatError = onWeChatError
    }
}

public actor SyncCoordinator {
    private let mutagenService: MutagenService
    private let sshService: SSHService
    private let weChatService: WeChatDevToolsService
    private let sshRuntimeManager: SSHRuntimeManager?
    private let projectsProvider: (@Sendable () -> [SyncProject])?
    private let managedProcesses: ManagedProcessGroup
    private let logBuffer: LogBuffer
    private let localDirectoryReadyCheck: @Sendable (String) -> Bool

    private var states: [UUID: ProjectRuntimeState] = [:]
    private var lastCycleCounts: [UUID: Int] = [:]
    private var callbacks: SyncCoordinatorCallbacks

    public init(
        mutagenService: MutagenService,
        sshService: SSHService,
        weChatService: WeChatDevToolsService,
        sshRuntimeManager: SSHRuntimeManager? = nil,
        projectsProvider: (@Sendable () -> [SyncProject])? = nil,
        managedProcesses: ManagedProcessGroup = .init(),
        logBuffer: LogBuffer = .init(),
        callbacks: SyncCoordinatorCallbacks = .init(),
        localDirectoryReadyCheck: @escaping @Sendable (String) -> Bool = SyncCoordinator.defaultLocalDirectoryReadyCheck
    ) {
        self.mutagenService = mutagenService
        self.sshService = sshService
        self.weChatService = weChatService
        self.sshRuntimeManager = sshRuntimeManager
        self.projectsProvider = projectsProvider
        self.managedProcesses = managedProcesses
        self.logBuffer = logBuffer
        self.callbacks = callbacks
        self.localDirectoryReadyCheck = localDirectoryReadyCheck
    }

    public func setCallbacks(_ callbacks: SyncCoordinatorCallbacks) {
        self.callbacks = callbacks
    }

    public func snapshot() -> [UUID: ProjectRuntimeState] {
        states
    }

    public func state(for projectID: UUID) -> ProjectRuntimeState {
        states[projectID] ?? ProjectRuntimeState()
    }

    /// Reconciles initial state on app launch from any already-running Mutagen sessions.
    public func reconcileOnLaunch(projects: [SyncProject]) async {
        if let sshRuntimeManager {
            try? sshRuntimeManager.syncConfig(projects: projects)
        }
        await refreshStatuses(projects: projects, allowAutoOpen: false)
    }

    public func startProject(_ project: SyncProject, allProjects: [SyncProject]? = nil) async {
        var current = states[project.id] ?? ProjectRuntimeState()
        if case .prechecking = current.phase { return }
        if case .starting = current.phase { return }

        // 0. Ensure managed SSH config & askpass scripts are synchronized before precheck & Mutagen start
        if let sshRuntimeManager {
            var mergedProjects = allProjects ?? projectsProvider?() ?? []
            if let existingIndex = mergedProjects.firstIndex(where: { $0.id == project.id }) {
                mergedProjects[existingIndex] = project
            } else {
                mergedProjects.append(project)
            }
            try? sshRuntimeManager.syncConfig(projects: mergedProjects)
        }

        // 1. Validate local directory & ensure it exists
        let localPath = project.local.expandedPreviewPath
        do {
            try FileManager.default.createDirectory(
                atPath: localPath,
                withIntermediateDirectories: true
            )
        } catch {
            current.phase = .error(.localDirectoryCreationFailed(path: localPath, detail: error.localizedDescription))
            updateState(current, for: project.id)
            return
        }

        // 2. Fast SSH precheck (verifies auth + remote dist path exists)
        current.phase = .prechecking
        current.pendingAutoOpenDevTools = false
        updateState(current, for: project.id)

        do {
            try await sshService.verifyRemoteDirectory(
                remote: project.remote,
                projectID: project.id
            )
        } catch let error as MiniBeamError {
            current.phase = .error(error)
            updateState(current, for: project.id)
            await logBuffer.append(
                level: .error,
                source: project.name,
                message: "启动预检失败",
                detail: error.errorDescription
            )
            return
        } catch {
            current.phase = .error(.unknown(error.localizedDescription))
            updateState(current, for: project.id)
            return
        }

        // 3. Ensure Mutagen daemon & create or resume session
        current.phase = .starting
        updateState(current, for: project.id)

        do {
            try await mutagenService.ensureDaemonRunning()
            let existingSessions = try await mutagenService.listManagedSessions(quietLog: true)
            let sessionName = project.mutagenSessionName
            let targetSignature = project.syncSignature

            if let existing = existingSessions.first(where: { $0.name == sessionName }) {
                if existing.configSignature == targetSignature {
                    if existing.paused {
                        try await mutagenService.resumeSession(named: sessionName)
                    }
                } else {
                    await logBuffer.append(
                        level: .info,
                        source: project.name,
                        message: "检测到同步配置变更，正在重建 Mutagen Session"
                    )
                    try await mutagenService.terminateSession(named: sessionName)
                    try await mutagenService.createSession(for: project)
                }
            } else {
                try await mutagenService.createSession(for: project)
            }

            current.phase = .syncing(detail: "初始化")
            current.activeConfigSignature = targetSignature
            current.pendingAutoOpenDevTools = project.syncOptions.autoOpenDevTools
            updateState(current, for: project.id)

            await logBuffer.append(
                level: .info,
                source: project.name,
                message: "同步已启动 (\(project.remote.displayEndpoint) -> \(localPath))"
            )
        } catch let error as MiniBeamError {
            current.phase = .error(error)
            updateState(current, for: project.id)
            await logBuffer.append(
                level: .error,
                source: project.name,
                message: "启动同步失败",
                detail: error.errorDescription
            )
        } catch {
            current.phase = .error(.unknown(error.localizedDescription))
            updateState(current, for: project.id)
        }
    }

    public func stopProject(_ project: SyncProject, terminate: Bool = false) async {
        var current = states[project.id] ?? ProjectRuntimeState()
        current.phase = .stopping
        current.pendingAutoOpenDevTools = false
        updateState(current, for: project.id)

        do {
            if terminate {
                try await mutagenService.terminateSession(named: project.mutagenSessionName)
            } else {
                try await mutagenService.pauseSession(named: project.mutagenSessionName)
            }
            await managedProcesses.stop(key: project.mutagenSessionName)

            current.phase = .idle
            current.rawMutagenStatus = nil
            updateState(current, for: project.id)

            await logBuffer.append(
                level: .info,
                source: project.name,
                message: terminate ? "同步会话已彻底终止" : "同步已暂停"
            )
        } catch let error as MiniBeamError {
            current.phase = .error(error)
            updateState(current, for: project.id)
        } catch {
            current.phase = .error(.unknown(error.localizedDescription))
            updateState(current, for: project.id)
        }
    }

    public func flushProject(_ project: SyncProject) async {
        var current = states[project.id] ?? ProjectRuntimeState()
        guard !current.isFlushing else { return }

        current.isFlushing = true
        updateState(current, for: project.id)

        defer {
            var latest = states[project.id] ?? current
            latest.isFlushing = false
            updateState(latest, for: project.id)
        }

        do {
            try await mutagenService.flushSession(named: project.mutagenSessionName)
            var latest = states[project.id] ?? current
            latest.lastSyncedAt = Date()
            updateState(latest, for: project.id)
        } catch let error as MiniBeamError {
            var latest = states[project.id] ?? current
            latest.phase = .error(error)
            updateState(latest, for: project.id)
        } catch {
            var latest = states[project.id] ?? current
            latest.phase = .error(.unknown(error.localizedDescription))
            updateState(latest, for: project.id)
        }
    }

    public func openInWeChat(_ project: SyncProject) async {
        var current = states[project.id] ?? ProjectRuntimeState()
        guard !current.isOpeningDevTools else { return }

        current.isOpeningDevTools = true
        updateState(current, for: project.id)

        defer {
            var latest = states[project.id] ?? current
            latest.isOpeningDevTools = false
            updateState(latest, for: project.id)
        }

        do {
            try await weChatService.openProject(atPath: project.local.expandedPreviewPath)
            await logBuffer.append(
                level: .info,
                source: project.name,
                message: "已调用微信开发者工具打开项目"
            )
        } catch let error as MiniBeamError {
            await logBuffer.append(
                level: .error,
                source: project.name,
                message: "打开微信开发者工具失败",
                detail: error.errorDescription
            )
            callbacks.onWeChatError(project.id, error)
        } catch {
            callbacks.onWeChatError(project.id, .weChatOpenFailed(error.localizedDescription))
        }
    }

    public func refreshStatuses(
        projects: [SyncProject],
        allowAutoOpen: Bool = true
    ) async {
        let sessions: [MutagenSessionInfo]
        do {
            sessions = try await mutagenService.listManagedSessions(quietLog: true)
        } catch {
            return
        }

        let byName = Dictionary(uniqueKeysWithValues: sessions.map { ($0.name, $0) })
        var projectsToAutoOpen: [SyncProject] = []
        var changed = false

        let validIDs = Set(projects.map(\.id))
        for existingID in Array(states.keys) where !validIDs.contains(existingID) {
            states.removeValue(forKey: existingID)
            lastCycleCounts.removeValue(forKey: existingID)
            changed = true
        }

        for project in projects {
            var state = states[project.id] ?? ProjectRuntimeState()

            // Do not overwrite transient local states while a start/stop command is in flight.
            switch state.phase {
            case .prechecking, .starting, .stopping:
                continue
            default:
                break
            }

            if let session = byName[project.mutagenSessionName] {
                let newPhase = session.toSyncPhase()
                let previousPhase = state.phase
                let prevCycles = lastCycleCounts[project.id] ?? 0

                state.phase = newPhase
                state.rawMutagenStatus = session.status
                state.activeConfigSignature = session.configSignature

                if case .watching = newPhase {
                    if previousPhase != .watching || session.successfulCycles > prevCycles || state.lastSyncedAt == nil {
                        state.lastSyncedAt = Date()
                    }
                    lastCycleCounts[project.id] = session.successfulCycles

                    if allowAutoOpen
                        && state.pendingAutoOpenDevTools
                        && localDirectoryReadyCheck(project.local.expandedPreviewPath)
                    {
                        state.pendingAutoOpenDevTools = false
                        projectsToAutoOpen.append(project)
                    }
                }
            } else {
                // No Mutagen session exists; keep local error state if user hasn't retried yet.
                if case .error = state.phase {
                    // preserve error until user retries or stops
                } else if state.phase != .idle {
                    state.phase = .idle
                    state.rawMutagenStatus = nil
                }
            }

            if states[project.id] != state {
                states[project.id] = state
                changed = true
            }
        }

        if changed {
            callbacks.onStatesUpdated(states)
        }

        for project in projectsToAutoOpen {
            Task { [weak self] in
                await self?.openInWeChat(project)
            }
        }
    }

    public func terminateAllManagedSessions(projects: [SyncProject]) async {
        for project in projects {
            try? await mutagenService.terminateSession(named: project.mutagenSessionName)
            var current = states[project.id] ?? ProjectRuntimeState()
            current.phase = .idle
            current.pendingAutoOpenDevTools = false
            states[project.id] = current
        }
        await managedProcesses.stopAll()
        callbacks.onStatesUpdated(states)
    }

    public func cleanupAuxProcessesOnly() async {
        await managedProcesses.stopAll()
    }

    public func removeState(for projectID: UUID) {
        states.removeValue(forKey: projectID)
        lastCycleCounts.removeValue(forKey: projectID)
        callbacks.onStatesUpdated(states)
    }

    private func updateState(_ state: ProjectRuntimeState, for projectID: UUID) {
        states[projectID] = state
        callbacks.onStatesUpdated(states)
    }

    public static func defaultLocalDirectoryReadyCheck(atPath path: String) -> Bool {
        let fm = FileManager.default
        let projectConfig = (path as NSString).appendingPathComponent("project.config.json")
        if fm.fileExists(atPath: projectConfig) {
            return true
        }
        guard let contents = try? fm.contentsOfDirectory(atPath: path) else {
            return false
        }
        return contents.contains { !$0.hasPrefix(".") }
    }
}
