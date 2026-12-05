import Foundation

public struct SyncCoordinatorCallbacks: Sendable {
    public let onStatesUpdated: @Sendable ([UUID: ProjectRuntimeState]) -> Void
    public let onWeChatError: @Sendable (UUID, MiniBeamError) -> Void
    public let onOpenBrowserURL: @Sendable (URL) -> Void

    public init(
        onStatesUpdated: @escaping @Sendable ([UUID: ProjectRuntimeState]) -> Void = { _ in },
        onWeChatError: @escaping @Sendable (UUID, MiniBeamError) -> Void = { _, _ in },
        onOpenBrowserURL: @escaping @Sendable (URL) -> Void = { _ in }
    ) {
        self.onStatesUpdated = onStatesUpdated
        self.onWeChatError = onWeChatError
        self.onOpenBrowserURL = onOpenBrowserURL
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
    private let portAvailabilityCheck: @Sendable (Int, String) -> LocalPortCheckResult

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
        localDirectoryReadyCheck: @escaping @Sendable (String) -> Bool = SyncCoordinator.defaultLocalDirectoryReadyCheck,
        portAvailabilityCheck: @escaping @Sendable (Int, String) -> LocalPortCheckResult = { port, bindAddress in
            PortAvailabilityChecker.checkLocalTCPPort(port, bindAddress: bindAddress)
        }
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
        self.portAvailabilityCheck = portAvailabilityCheck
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

    /// Reconciles initial state on app launch from any already-running Mutagen sync and forward sessions.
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

        // Validate pure-tunnel configuration upfront
        if !project.requiresFileSync && project.enabledPortForwards.isEmpty {
            current.phase = .error(.invalidConfiguration("请至少添加并启用一条端口转发规则"))
            updateState(current, for: project.id)
            return
        }

        // 0. Ensure managed SSH config & askpass scripts are synchronized before precheck & Mutagen start
        syncSSHRuntime(for: project, allProjects: allProjects)

        // 1. Validate local directory & ensure it exists (only when file sync is enabled)
        let localPath = project.local.expandedPreviewPath
        if project.requiresFileSync {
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
        }

        // 2. Fast SSH precheck (verifies auth + remote dist path if syncing files, or auth-only if portOnly)
        current.phase = .prechecking
        current.pendingAutoOpenDevTools = false
        updateState(current, for: project.id)

        do {
            if project.requiresFileSync {
                try await sshService.verifyRemoteDirectory(
                    remote: project.remote,
                    projectID: project.id
                )
            } else {
                try await sshService.verifySSHConnectivity(
                    remote: project.remote,
                    projectID: project.id
                )
            }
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

        // 3. Ensure Mutagen daemon & create or resume sync + forward sessions
        current.phase = .starting
        updateState(current, for: project.id)

        do {
            try await mutagenService.ensureDaemonRunning()

            if project.requiresFileSync {
                try await startOrResumeFileSync(for: project, state: &current, localPath: localPath)
            } else {
                // Ensure any stale file sync session from a previous framework mode is terminated
                try? await mutagenService.terminateSession(named: project.mutagenSessionName)
                current.phase = .idle
                current.rawMutagenStatus = nil
                current.activeConfigSignature = nil
                current.pendingAutoOpenDevTools = false
            }

            await reconcileForwardSessions(for: project, state: &current)
            updateState(current, for: project.id)
        } catch let error as MiniBeamError {
            current.phase = .error(error)
            updateState(current, for: project.id)
            await logBuffer.append(
                level: .error,
                source: project.name,
                message: project.requiresFileSync ? "启动同步失败" : "启动端口隧道失败",
                detail: error.errorDescription
            )
        } catch {
            current.phase = .error(.unknown(error.localizedDescription))
            updateState(current, for: project.id)
        }
    }

    /// Reconciles an already-active project when its configuration (sync options or port rules) is edited and saved.
    public func reconcileActiveProjectAfterSave(
        _ project: SyncProject,
        previousProject: SyncProject?,
        allProjects: [SyncProject]? = nil
    ) async {
        syncSSHRuntime(for: project, allProjects: allProjects)

        let syncChanged = previousProject?.requiresFileSync != project.requiresFileSync
            || (project.requiresFileSync && previousProject?.syncSignature != project.syncSignature)

        if syncChanged {
            await startProject(project, allProjects: allProjects)
            return
        }

        // Only port forward rules (or non-signature options like labels/autoOpen) changed:
        // reconcile port forward sessions in-place without disturbing the running file sync session.
        do {
            try await mutagenService.ensureDaemonRunning()
            var current = states[project.id] ?? ProjectRuntimeState()
            if !project.requiresFileSync && project.enabledPortForwards.isEmpty {
                await stopProject(project, terminate: true)
                return
            }
            if !project.requiresFileSync, case .error = current.phase {
                current.phase = .idle
            }
            await reconcileForwardSessions(for: project, state: &current)
            updateState(current, for: project.id)
        } catch let error as MiniBeamError {
            await logBuffer.append(
                level: .error,
                source: project.name,
                message: "更新端口隧道失败",
                detail: error.errorDescription
            )
        } catch {
            await logBuffer.append(
                level: .error,
                source: project.name,
                message: "更新端口隧道失败",
                detail: error.localizedDescription
            )
        }
    }

    /// Starts or retries a single port forwarding rule independently.
    public func startTunnelRule(
        project: SyncProject,
        ruleID: UUID,
        allProjects: [SyncProject]? = nil
    ) async {
        guard let rule = project.portForwards.first(where: { $0.id == ruleID }), rule.isValid else {
            return
        }

        syncSSHRuntime(for: project, allProjects: allProjects)

        var current = states[project.id] ?? ProjectRuntimeState()
        current.tunnelStates[rule.id] = TunnelRuntimeState(
            ruleID: rule.id,
            phase: .starting,
            activeSignature: project.forwardSignature(for: rule)
        )
        updateState(current, for: project.id)

        do {
            try await mutagenService.ensureDaemonRunning()
            let existingForwards = (try? await mutagenService.listManagedForwardSessions(quietLog: true)) ?? []
            var latest = states[project.id] ?? current
            await startOrResumeSingleForward(
                project: project,
                rule: rule,
                existingForwards: existingForwards,
                state: &latest
            )
            updateState(latest, for: project.id)
        } catch let error as MiniBeamError {
            var latest = states[project.id] ?? current
            latest.tunnelStates[rule.id] = TunnelRuntimeState(
                ruleID: rule.id,
                phase: .error(error),
                activeSignature: project.forwardSignature(for: rule)
            )
            updateState(latest, for: project.id)
        } catch {
            var latest = states[project.id] ?? current
            latest.tunnelStates[rule.id] = TunnelRuntimeState(
                ruleID: rule.id,
                phase: .error(.unknown(error.localizedDescription)),
                activeSignature: project.forwardSignature(for: rule)
            )
            updateState(latest, for: project.id)
        }
    }

    /// Stops (pauses or terminates) a single port forwarding rule without affecting file sync or sibling tunnels.
    public func stopTunnelRule(
        project: SyncProject,
        ruleID: UUID,
        terminate: Bool = false
    ) async {
        let sessionName = project.mutagenForwardSessionName(for: ruleID)
        var current = states[project.id] ?? ProjectRuntimeState()
        if var existingTunnel = current.tunnelStates[ruleID] {
            existingTunnel.phase = .stopping
            current.tunnelStates[ruleID] = existingTunnel
            updateState(current, for: project.id)
        }

        do {
            if terminate {
                try await mutagenService.terminateForwardSession(named: sessionName)
            } else {
                try await mutagenService.pauseForwardSession(named: sessionName)
            }
            var latest = states[project.id] ?? current
            latest.tunnelStates.removeValue(forKey: ruleID)
            latest.pendingAutoOpenBrowserRuleIDs.remove(ruleID)
            updateState(latest, for: project.id)

            if let rule = project.portForwards.first(where: { $0.id == ruleID }) {
                await logBuffer.append(
                    level: .info,
                    source: project.name,
                    message: "端口隧道已停止 (\(rule.mappingSummary))"
                )
            }
        } catch let error as MiniBeamError {
            var latest = states[project.id] ?? current
            latest.tunnelStates[ruleID] = TunnelRuntimeState(ruleID: ruleID, phase: .error(error))
            updateState(latest, for: project.id)
        } catch {
            var latest = states[project.id] ?? current
            latest.tunnelStates[ruleID] = TunnelRuntimeState(
                ruleID: ruleID,
                phase: .error(.unknown(error.localizedDescription))
            )
            updateState(latest, for: project.id)
        }
    }

    public func stopProject(_ project: SyncProject, terminate: Bool = false) async {
        var current = states[project.id] ?? ProjectRuntimeState()
        current.phase = .stopping
        current.pendingAutoOpenDevTools = false
        current.pendingAutoOpenBrowserRuleIDs.removeAll()
        updateState(current, for: project.id)

        do {
            if project.requiresFileSync || terminate {
                if terminate {
                    try await mutagenService.terminateSession(named: project.mutagenSessionName)
                } else {
                    try await mutagenService.pauseSession(named: project.mutagenSessionName)
                }
            }

            // Stop all configured and any orphaned Mutagen forward sessions belonging to this project
            var sessionNamesToStop = Set(project.portForwards.map { project.mutagenForwardSessionName(for: $0.id) })
            if let activeForwards = try? await mutagenService.listManagedForwardSessions(quietLog: true) {
                for fwd in activeForwards where fwd.name.hasPrefix(project.mutagenForwardProjectPrefix) {
                    sessionNamesToStop.insert(fwd.name)
                }
            }

            for fwdName in sessionNamesToStop {
                if terminate {
                    try? await mutagenService.terminateForwardSession(named: fwdName)
                } else {
                    try? await mutagenService.pauseForwardSession(named: fwdName)
                }
            }

            await managedProcesses.stop(key: project.mutagenSessionName)

            current.phase = .idle
            current.rawMutagenStatus = nil
            current.tunnelStates = [:]
            updateState(current, for: project.id)

            await logBuffer.append(
                level: .info,
                source: project.name,
                message: terminate ? "项目会话已彻底终止" : (project.requiresFileSync ? "同步与端口隧道已暂停" : "端口隧道已暂停")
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
        guard project.requiresFileSync else { return }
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
        guard project.requiresFileSync else { return }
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

        let forwardSessions = (try? await mutagenService.listManagedForwardSessions(quietLog: true)) ?? []

        let syncByName = Dictionary(uniqueKeysWithValues: sessions.map { ($0.name, $0) })
        let forwardByName = Dictionary(uniqueKeysWithValues: forwardSessions.map { ($0.name, $0) })
        var projectsToAutoOpen: [SyncProject] = []
        var browserURLsToAutoOpen: [URL] = []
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

            if project.requiresFileSync {
                if let session = syncByName[project.mutagenSessionName] {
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
                    if case .error = state.phase {
                        // preserve error until user retries or stops
                    } else if state.phase != .idle {
                        state.phase = .idle
                        state.rawMutagenStatus = nil
                    }
                }
            } else {
                if case .error = state.phase {
                    // preserve precheck/config error until user retries or stops
                } else if state.phase != .idle {
                    state.phase = .idle
                    state.rawMutagenStatus = nil
                }
            }

            // Reconcile port forward tunnel states
            let validRuleIDs = Set(project.portForwards.map(\.id))
            for staleRuleID in Array(state.tunnelStates.keys) where !validRuleIDs.contains(staleRuleID) {
                state.tunnelStates.removeValue(forKey: staleRuleID)
                state.pendingAutoOpenBrowserRuleIDs.remove(staleRuleID)
            }

            for rule in project.portForwards {
                let fwdName = project.mutagenForwardSessionName(for: rule.id)
                let existingTunnelState = state.tunnelStates[rule.id]

                if let existingTunnelState, case .stopping = existingTunnelState.phase {
                    continue
                }

                if let fwdSession = forwardByName[fwdName] {
                    let newPhase = fwdSession.toTunnelPhase(localPort: rule.localPort)
                    if newPhase == .idle {
                        state.tunnelStates.removeValue(forKey: rule.id)
                    } else {
                        state.tunnelStates[rule.id] = TunnelRuntimeState(
                            ruleID: rule.id,
                            phase: newPhase,
                            activeSignature: fwdSession.configSignature,
                            openConnections: fwdSession.openConnections,
                            totalConnections: fwdSession.totalConnections,
                            rawMutagenStatus: fwdSession.status
                        )

                        if allowAutoOpen,
                           newPhase == .forwarding,
                           state.pendingAutoOpenBrowserRuleIDs.contains(rule.id)
                        {
                            state.pendingAutoOpenBrowserRuleIDs.remove(rule.id)
                            if let url = rule.localHTTPURL {
                                browserURLsToAutoOpen.append(url)
                            }
                        }
                    }
                } else {
                    if let existingTunnelState, case .error = existingTunnelState.phase {
                        // Preserve local port-in-use or creation error until user retries or disables rule
                        if !rule.enabled {
                            state.tunnelStates.removeValue(forKey: rule.id)
                        }
                    } else {
                        state.tunnelStates.removeValue(forKey: rule.id)
                    }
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

        for url in browserURLsToAutoOpen {
            callbacks.onOpenBrowserURL(url)
        }
    }

    public func terminateAllManagedSessions(projects: [SyncProject]) async {
        for project in projects {
            try? await mutagenService.terminateSession(named: project.mutagenSessionName)
            for rule in project.portForwards {
                let fwdName = project.mutagenForwardSessionName(for: rule.id)
                try? await mutagenService.terminateForwardSession(named: fwdName)
            }
            var current = states[project.id] ?? ProjectRuntimeState()
            current.phase = .idle
            current.pendingAutoOpenDevTools = false
            current.pendingAutoOpenBrowserRuleIDs.removeAll()
            current.tunnelStates = [:]
            states[project.id] = current
        }

        if let remainingForwards = try? await mutagenService.listManagedForwardSessions(quietLog: true) {
            for fwd in remainingForwards {
                try? await mutagenService.terminateForwardSession(named: fwd.name)
            }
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

    // MARK: - Private Helpers

    private func syncSSHRuntime(for project: SyncProject, allProjects: [SyncProject]?) {
        guard let sshRuntimeManager else { return }
        var mergedProjects = allProjects ?? projectsProvider?() ?? []
        if let existingIndex = mergedProjects.firstIndex(where: { $0.id == project.id }) {
            mergedProjects[existingIndex] = project
        } else {
            mergedProjects.append(project)
        }
        try? sshRuntimeManager.syncConfig(projects: mergedProjects)
    }

    private func startOrResumeFileSync(
        for project: SyncProject,
        state: inout ProjectRuntimeState,
        localPath: String
    ) async throws {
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

        state.phase = .syncing(detail: "初始化")
        state.activeConfigSignature = targetSignature
        state.pendingAutoOpenDevTools = project.syncOptions.autoOpenDevTools

        await logBuffer.append(
            level: .info,
            source: project.name,
            message: "同步已启动 (\(project.remote.displayEndpoint) -> \(localPath))"
        )
    }

    private func reconcileForwardSessions(
        for project: SyncProject,
        state: inout ProjectRuntimeState
    ) async {
        let existingForwards = (try? await mutagenService.listManagedForwardSessions(quietLog: true)) ?? []
        let desiredEnabledNames = Set(
            project.enabledPortForwards.map { project.mutagenForwardSessionName(for: $0.id) }
        )

        // 1. Terminate removed or disabled forward sessions for this project first so freed ports become immediately available
        for fwd in existingForwards where fwd.name.hasPrefix(project.mutagenForwardProjectPrefix) {
            if !desiredEnabledNames.contains(fwd.name) {
                try? await mutagenService.terminateForwardSession(named: fwd.name)
            }
        }

        let validRuleIDs = Set(project.enabledPortForwards.map(\.id))
        for key in Array(state.tunnelStates.keys) where !validRuleIDs.contains(key) {
            state.tunnelStates.removeValue(forKey: key)
            state.pendingAutoOpenBrowserRuleIDs.remove(key)
        }

        // 2. Start, resume, or recreate each enabled rule independently
        var claimedPortsInBatch = Set<Int>()
        for rule in project.enabledPortForwards {
            if !claimedPortsInBatch.insert(rule.localPort).inserted {
                let duplicateErr = MiniBeamError.localPortInUse(
                    port: rule.localPort,
                    detail: "当前项目存在重复的本地端口规则"
                )
                state.tunnelStates[rule.id] = TunnelRuntimeState(
                    ruleID: rule.id,
                    phase: .error(duplicateErr),
                    activeSignature: project.forwardSignature(for: rule)
                )
                continue
            }

            await startOrResumeSingleForward(
                project: project,
                rule: rule,
                existingForwards: existingForwards,
                state: &state
            )
        }
    }

    private func startOrResumeSingleForward(
        project: SyncProject,
        rule: PortForwardRule,
        existingForwards: [MutagenForwardSessionInfo],
        state: inout ProjectRuntimeState
    ) async {
        let fwdName = project.mutagenForwardSessionName(for: rule.id)
        let targetSignature = project.forwardSignature(for: rule)
        let existing = existingForwards.first(where: { $0.name == fwdName })

        // Already running with up-to-date signature: keep running without disturbing active connections
        if let existing, existing.configSignature == targetSignature, !existing.paused {
            state.tunnelStates[rule.id] = TunnelRuntimeState(
                ruleID: rule.id,
                phase: existing.toTunnelPhase(localPort: rule.localPort),
                activeSignature: targetSignature,
                openConnections: existing.openConnections,
                totalConnections: existing.totalConnections,
                rawMutagenStatus: existing.status
            )
            return
        }

        do {
            if let existing {
                if existing.configSignature != targetSignature {
                    try await mutagenService.terminateForwardSession(named: fwdName)
                    if case .inUse(let detail) = portAvailabilityCheck(rule.localPort, rule.effectiveLocalBindAddress) {
                        throw MiniBeamError.localPortInUse(port: rule.localPort, detail: detail)
                    }
                    try await mutagenService.createForwardSession(for: project, rule: rule)
                } else {
                    if case .inUse(let detail) = portAvailabilityCheck(rule.localPort, rule.effectiveLocalBindAddress) {
                        throw MiniBeamError.localPortInUse(port: rule.localPort, detail: detail)
                    }
                    try await mutagenService.resumeForwardSession(named: fwdName, localPort: rule.localPort)
                }
            } else {
                if case .inUse(let detail) = portAvailabilityCheck(rule.localPort, rule.effectiveLocalBindAddress) {
                    throw MiniBeamError.localPortInUse(port: rule.localPort, detail: detail)
                }
                try await mutagenService.createForwardSession(for: project, rule: rule)
            }

            state.tunnelStates[rule.id] = TunnelRuntimeState(
                ruleID: rule.id,
                phase: .starting,
                activeSignature: targetSignature
            )
            if rule.autoOpenInBrowser && rule.looksLikeHTTPPort {
                state.pendingAutoOpenBrowserRuleIDs.insert(rule.id)
            }

            await logBuffer.append(
                level: .info,
                source: project.name,
                message: "端口隧道已启动 (\(rule.mappingSummary))"
            )
        } catch let error as MiniBeamError {
            state.tunnelStates[rule.id] = TunnelRuntimeState(
                ruleID: rule.id,
                phase: .error(error),
                activeSignature: targetSignature
            )
            await logBuffer.append(
                level: .error,
                source: project.name,
                message: "端口隧道启动失败 (\(rule.mappingSummary))",
                detail: error.errorDescription
            )
        } catch {
            state.tunnelStates[rule.id] = TunnelRuntimeState(
                ruleID: rule.id,
                phase: .error(.unknown(error.localizedDescription)),
                activeSignature: targetSignature
            )
            await logBuffer.append(
                level: .error,
                source: project.name,
                message: "端口隧道启动失败 (\(rule.mappingSummary))",
                detail: error.localizedDescription
            )
        }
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
