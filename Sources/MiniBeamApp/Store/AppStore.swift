import AppKit
import Foundation
import MiniBeamCore
import Observation

public enum ProjectFormMode: Hashable, Equatable, Sendable {
    case create
    case edit(UUID)
}

public enum PopoverRoute: Equatable, Sendable {
    case dashboard
    case projectForm(ProjectFormMode)
    case settings
    case logs
    case onboarding
}

public enum ProjectSecretUpdate: Equatable, Sendable {
    case keepExisting
    case set(String)
    case clear
}

public struct ProjectFormDraft: Equatable, Sendable {
    public let mode: ProjectFormMode
    public var projectID: UUID
    public var name: String
    public var nameManuallyEdited: Bool
    public var framework: FrameworkType
    public var remoteHost: String
    public var remoteUsername: String
    public var remotePortText: String
    public var authMode: SSHAuthMode
    public var identityFilePath: String
    public var passwordInput: String
    public var passphraseInput: String
    public var hasExistingSavedSecret: Bool
    public let originalAuthMode: SSHAuthMode?
    public let originalHadSavedSecret: Bool
    public var clearSavedSecretRequested: Bool
    public var remoteDistPath: String
    public var remoteDistPathManuallyEdited: Bool
    public var localPreviewPath: String
    public var localPathManuallyEdited: Bool
    public var ignoreRulesText: String
    public var ignoreRulesManuallyEdited: Bool
    public var autoOpenDevTools: Bool
    public var createdAt: Date
    public var sshTestResult: SSHConnectionTestResult?
    public var isAdvancedExpanded: Bool

    public init(
        mode: ProjectFormMode,
        projectID: UUID,
        name: String,
        nameManuallyEdited: Bool,
        framework: FrameworkType,
        remoteHost: String,
        remoteUsername: String = "",
        remotePortText: String,
        authMode: SSHAuthMode = .sshConfig,
        identityFilePath: String = "",
        passwordInput: String = "",
        passphraseInput: String = "",
        hasExistingSavedSecret: Bool = false,
        originalAuthMode: SSHAuthMode? = nil,
        originalHadSavedSecret: Bool = false,
        clearSavedSecretRequested: Bool = false,
        remoteDistPath: String,
        remoteDistPathManuallyEdited: Bool,
        localPreviewPath: String,
        localPathManuallyEdited: Bool,
        ignoreRulesText: String,
        ignoreRulesManuallyEdited: Bool,
        autoOpenDevTools: Bool,
        createdAt: Date,
        sshTestResult: SSHConnectionTestResult? = nil,
        isAdvancedExpanded: Bool = false
    ) {
        self.mode = mode
        self.projectID = projectID
        self.name = name
        self.nameManuallyEdited = nameManuallyEdited
        self.framework = framework
        self.remoteHost = remoteHost
        self.remoteUsername = remoteUsername
        self.remotePortText = remotePortText
        self.authMode = authMode
        self.identityFilePath = identityFilePath
        self.passwordInput = passwordInput
        self.passphraseInput = passphraseInput
        self.hasExistingSavedSecret = hasExistingSavedSecret
        self.originalAuthMode = originalAuthMode
        self.originalHadSavedSecret = originalHadSavedSecret
        self.clearSavedSecretRequested = clearSavedSecretRequested
        self.remoteDistPath = remoteDistPath
        self.remoteDistPathManuallyEdited = remoteDistPathManuallyEdited
        self.localPreviewPath = localPreviewPath
        self.localPathManuallyEdited = localPathManuallyEdited
        self.ignoreRulesText = ignoreRulesText
        self.ignoreRulesManuallyEdited = ignoreRulesManuallyEdited
        self.autoOpenDevTools = autoOpenDevTools
        self.createdAt = createdAt
        self.sshTestResult = sshTestResult
        self.isAdvancedExpanded = isAdvancedExpanded
    }
}

@MainActor
@Observable
public final class AppStore {
    public private(set) var config: AppConfig
    public private(set) var runtimeStates: [UUID: ProjectRuntimeState] = [:]
    public private(set) var diagnostics: EnvironmentDiagnostics?
    public private(set) var sshHostEntries: [SSHHostEntry] = []
    public private(set) var logs: [LogEntry] = []

    public var route: PopoverRoute = .dashboard
    public var activeFormDraft: ProjectFormDraft?
    public private(set) var shouldShowOnboardingSteps: Bool = false
    public var isCheckingDiagnostics: Bool = false
    public var isPresentingModalPanel: Bool = false
    public var showWeChatPortGuide: Bool = false
    public var toastMessage: String? = nil

    public private(set) var isPopoverVisible: Bool = false

    private var settingsReturnRoute: PopoverRoute = .dashboard
    private let configStore: ConfigStore
    private let credentialStore: any CredentialStoring
    private let sshRuntimeManager: SSHRuntimeManager
    private let logBuffer: LogBuffer
    private let environmentResolver: EnvironmentResolver
    private let processRunner: SystemProcessRunner
    private let sshConfigParser: SSHConfigParser
    private let sshService: SSHService
    private let mutagenService: MutagenService
    private let weChatService: WeChatDevToolsService
    private let diagnosticsService: DiagnosticsService
    private let coordinator: SyncCoordinator
    private var pollingScheduler: PollingScheduler?
    private var toastDismissTask: Task<Void, Never>?

    public var onRequestQuit: (() -> Void)?
    public var onModalPanelPresentationChanged: ((Bool) -> Void)?

    public init(
        configStore: ConfigStore = ConfigStore(),
        credentialStore: any CredentialStoring = CredentialStore.shared,
        sshRuntimeManager: SSHRuntimeManager = .shared
    ) {
        self.configStore = configStore
        self.credentialStore = credentialStore
        self.sshRuntimeManager = sshRuntimeManager
        let loadedConfig = (try? configStore.load()) ?? AppConfig()
        self.config = loadedConfig

        let logBuffer = LogBuffer(capacity: 200)
        self.logBuffer = logBuffer

        let envResolver = EnvironmentResolver()
        self.environmentResolver = envResolver

        let runner = SystemProcessRunner(environmentResolver: envResolver, logBuffer: logBuffer)
        self.processRunner = runner

        self.sshConfigParser = SSHConfigParser()
        self.sshService = SSHService(
            processRunner: runner,
            credentialStore: credentialStore,
            sshRuntimeManager: sshRuntimeManager
        )

        // Thread-safe snapshots of dynamic paths read from config store;
        // falls back to the slim embedded Mutagen bundled in MiniBeam.app, then system PATH.
        let mutagenService = MutagenService(
            processRunner: runner,
            environmentResolver: envResolver,
            binaryPathProvider: {
                (try? configStore.load().globalSettings.mutagenBinaryPath) ?? nil
            },
            bundledMutagenPath: MutagenService.defaultBundledBinaryPath(),
            bundledDataDirectory: MutagenService.defaultBundledDataDirectory(),
            sshRuntimeManager: sshRuntimeManager
        )
        self.mutagenService = mutagenService

        let weChatService = WeChatDevToolsService(
            processRunner: runner,
            cliPathProvider: {
                (try? configStore.load().globalSettings.weChatCLIPath)
                    ?? GlobalSettings.defaultWeChatCLIPath
            }
        )
        self.weChatService = weChatService

        self.diagnosticsService = DiagnosticsService(
            mutagenService: mutagenService,
            weChatService: weChatService
        )

        let coordinator = SyncCoordinator(
            mutagenService: mutagenService,
            sshService: sshService,
            weChatService: weChatService,
            sshRuntimeManager: sshRuntimeManager,
            projectsProvider: {
                (try? configStore.load().projects) ?? []
            },
            logBuffer: logBuffer
        )
        self.coordinator = coordinator

        let scheduler = PollingScheduler { [weak self] in
            await self?.pollOnce()
        }
        self.pollingScheduler = scheduler

        // On first launch (no projects and onboarding not completed), go straight to creating the first project.
        if loadedConfig.projects.isEmpty && !loadedConfig.hasCompletedOnboarding {
            self.shouldShowOnboardingSteps = false
            self.sshHostEntries = sshConfigParser.parseDefaultConfig()
            self.ensureFormDraft(for: .create)
            self.route = .projectForm(.create)
        } else {
            self.shouldShowOnboardingSteps = false
            self.route = .dashboard
        }

        Task {
            await self.bootstrap()
        }
    }

    // MARK: - Computed Properties

    public var projects: [SyncProject] {
        config.projects
    }

    public var shouldAutoOpenOnLaunch: Bool {
        config.projects.isEmpty || !config.hasCompletedOnboarding
    }

    public var isFirstRunGuidedSetup: Bool {
        config.projects.isEmpty && !config.hasCompletedOnboarding
    }

    public var mutagenSource: MutagenSource {
        diagnostics?.mutagenSource ?? mutagenService.resolvedSource()
    }

    public var isMutagenInstalled: Bool {
        diagnostics?.mutagenInstalled ?? (mutagenSource != .missing)
    }

    public var mutagenStatusSummary: String {
        Self.formatMutagenStatus(
            source: mutagenSource,
            version: diagnostics?.mutagenVersion
        )
    }

    public static func mutagenSourceLabel(for source: MutagenSource) -> String {
        switch source {
        case .bundled:
            return "内置精简引擎"
        case .system:
            return "系统安装"
        case .custom:
            return "自定义路径"
        case .missing:
            return "未安装"
        }
    }

    public static func formatMutagenVersion(_ rawVersion: String?) -> String? {
        guard let trimmed = rawVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return trimmed
        }
        return "v\(trimmed)"
    }

    public static func formatMutagenStatus(source: MutagenSource, version: String?) -> String {
        let label = mutagenSourceLabel(for: source)
        guard source != .missing else {
            return "内置同步引擎不可用，请重新安装 MiniBeam"
        }
        if let versionText = formatMutagenVersion(version) {
            return "\(label) · \(versionText)"
        }
        return label
    }

    public var globalStatus: GlobalMenuBarStatus {
        GlobalMenuBarStatus.aggregate(from: Array(runtimeStates.values))
    }

    public var activeProjectCount: Int {
        runtimeStates.values.filter { $0.phase.isActive }.count
    }

    public var hasRunningSessions: Bool {
        activeProjectCount > 0
    }

    public func runtimeState(for projectID: UUID) -> ProjectRuntimeState {
        runtimeStates[projectID] ?? ProjectRuntimeState()
    }

    // MARK: - Modal Panel Helper

    public func withModalPanel<T>(_ action: () -> T) -> T {
        isPresentingModalPanel = true
        onModalPanelPresentationChanged?(true)
        defer {
            isPresentingModalPanel = false
            onModalPanelPresentationChanged?(false)
        }
        return action()
    }

    // MARK: - Navigation & Form Draft Persistence

    public func openProjectForm(_ mode: ProjectFormMode) {
        reloadSSHHosts()
        ensureFormDraft(for: mode)
        route = .projectForm(mode)
    }

    @discardableResult
    public func ensureFormDraft(for mode: ProjectFormMode) -> ProjectFormDraft? {
        if let existing = activeFormDraft, existing.mode == mode {
            return existing
        }

        let created: ProjectFormDraft?
        switch mode {
        case .create:
            let defaultFramework: FrameworkType = .taro
            created = ProjectFormDraft(
                mode: .create,
                projectID: UUID(),
                name: "",
                nameManuallyEdited: false,
                framework: defaultFramework,
                remoteHost: "",
                remoteUsername: "",
                remotePortText: "",
                authMode: .sshConfig,
                identityFilePath: "",
                passwordInput: "",
                passphraseInput: "",
                hasExistingSavedSecret: false,
                originalAuthMode: nil,
                originalHadSavedSecret: false,
                clearSavedSecretRequested: false,
                remoteDistPath: "",
                remoteDistPathManuallyEdited: false,
                localPreviewPath: SyncProject.suggestedLocalPath(
                    projectName: "my-app",
                    baseDir: config.globalSettings.defaultLocalBaseDir
                ),
                localPathManuallyEdited: false,
                ignoreRulesText: defaultFramework.defaultIgnoreRules.joined(separator: "\n"),
                ignoreRulesManuallyEdited: false,
                autoOpenDevTools: true,
                createdAt: Date(),
                sshTestResult: nil,
                isAdvancedExpanded: false
            )
        case .edit(let id):
            guard let project = config.projects.first(where: { $0.id == id }) else {
                activeFormDraft = nil
                return nil
            }
            let secretKey = CredentialStore.secretKey(for: project.id)
            let hasSavedSecret = project.remote.authMode != .sshConfig
                && credentialStore.hasSecret(for: secretKey)
            created = ProjectFormDraft(
                mode: .edit(id),
                projectID: project.id,
                name: project.name,
                nameManuallyEdited: true,
                framework: project.framework,
                remoteHost: project.remote.host,
                remoteUsername: project.remote.username ?? "",
                remotePortText: project.remote.validPort.map(String.init) ?? "",
                authMode: project.remote.authMode,
                identityFilePath: project.remote.identityFilePath ?? "",
                passwordInput: "",
                passphraseInput: "",
                hasExistingSavedSecret: hasSavedSecret,
                originalAuthMode: project.remote.authMode,
                originalHadSavedSecret: hasSavedSecret,
                clearSavedSecretRequested: false,
                remoteDistPath: project.remote.distPath,
                remoteDistPathManuallyEdited: true,
                localPreviewPath: project.local.previewPath,
                localPathManuallyEdited: true,
                ignoreRulesText: project.syncOptions.ignore.joined(separator: "\n"),
                ignoreRulesManuallyEdited: true,
                autoOpenDevTools: project.syncOptions.autoOpenDevTools,
                createdAt: project.createdAt,
                sshTestResult: nil,
                isAdvancedExpanded: false
            )
        }

        activeFormDraft = created
        return created
    }

    public func cancelProjectForm() {
        activeFormDraft = nil
        if isFirstRunGuidedSetup {
            completeOnboarding(goToDashboard: true)
        } else {
            route = .dashboard
        }
    }

    public func completeOnboarding(goToDashboard: Bool = true) {
        if !config.hasCompletedOnboarding {
            config.hasCompletedOnboarding = true
            persistConfig()
        }
        if goToDashboard {
            activeFormDraft = nil
            route = .dashboard
        }
    }

    public func openSettings(returnTo: PopoverRoute? = nil) {
        let targetReturn = returnTo ?? route
        if targetReturn != .settings {
            settingsReturnRoute = targetReturn
        }
        Task { await runDiagnostics() }
        route = .settings
    }

    public func closeSettings() {
        if settingsReturnRoute == .settings {
            route = .dashboard
        } else {
            route = settingsReturnRoute
        }
        settingsReturnRoute = .dashboard
    }

    @discardableResult
    public func updateCustomMutagenPath(_ path: String?) async -> Bool {
        let previousPath = config.globalSettings.mutagenBinaryPath
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed?.isEmpty ?? true) ? nil : trimmed

        guard let candidate = normalized else {
            var settings = config.globalSettings
            settings.mutagenBinaryPath = nil
            config.globalSettings = settings
            persistConfig()
            await runDiagnostics()
            return diagnostics?.mutagenInstalled == true
        }

        let expandedCandidate = (candidate as NSString).expandingTildeInPath
        guard FileManager.default.isExecutableFile(atPath: expandedCandidate) else {
            return false
        }

        var settings = config.globalSettings
        settings.mutagenBinaryPath = candidate
        config.globalSettings = settings
        persistConfig()
        await runDiagnostics()

        let resolvedPath = diagnostics?.mutagenPath.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        let candidateStandardized = URL(fileURLWithPath: expandedCandidate).standardizedFileURL.path
        let version = diagnostics?.mutagenVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isValidMutagen = diagnostics?.mutagenInstalled == true
            && resolvedPath == candidateStandardized
            && !version.isEmpty

        if !isValidMutagen {
            var reverted = config.globalSettings
            reverted.mutagenBinaryPath = previousPath
            config.globalSettings = reverted
            persistConfig()
            await runDiagnostics()
            return false
        }

        return true
    }

    // MARK: - Lifecycle

    private func bootstrap() async {
        await coordinator.setCallbacks(
            SyncCoordinatorCallbacks(
                onStatesUpdated: { [weak self] updatedStates in
                    Task { @MainActor [weak self] in
                        self?.applyRuntimeStates(updatedStates)
                    }
                },
                onWeChatError: { [weak self] _, error in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if error.isWeChatPortError {
                            self.showWeChatPortGuide = true
                        } else if let desc = error.errorDescription {
                            self.showToast(desc)
                        }
                    }
                }
            )
        )

        reloadSSHHosts()
        syncManagedSSHConfig(showErrorToast: false)
        await runDiagnostics(initialLaunch: true)
        await coordinator.reconcileOnLaunch(projects: config.projects)
        await refreshLogs()
        await updatePollingSchedule()
    }

    public func setPopoverVisible(_ visible: Bool) {
        isPopoverVisible = visible
        Task {
            if visible {
                reloadSSHHosts()
                await pollOnce()
                await refreshLogs()
            }
            await updatePollingSchedule()
        }
    }

    // MARK: - Diagnostics & SSH Helpers

    public func runDiagnostics(initialLaunch: Bool = false) async {
        isCheckingDiagnostics = true
        defer { isCheckingDiagnostics = false }

        let result = await diagnosticsService.runCheck()
        diagnostics = result

        if initialLaunch && isFirstRunGuidedSetup {
            shouldShowOnboardingSteps = false
            if route == .onboarding || route == .dashboard {
                openProjectForm(.create)
            }
        }
    }

    public func reloadSSHHosts() {
        sshHostEntries = sshConfigParser.parseDefaultConfig()
    }

    public func testSSHConnection(
        remote: RemoteConfig,
        secret: String? = nil,
        projectID: UUID? = nil
    ) async -> SSHConnectionTestResult {
        let result = await sshService.testConnection(
            remote: remote,
            secret: secret,
            projectID: projectID
        )
        await refreshLogs()
        return result
    }

    public func testSSHConnection(
        host: String,
        port: Int? = nil,
        remotePath: String?
    ) async -> SSHConnectionTestResult {
        let result = await sshService.testConnection(host: host, port: port, remotePath: remotePath)
        await refreshLogs()
        return result
    }

    @discardableResult
    public func fixPrivateKeyPermissions(atPath path: String) -> Bool {
        do {
            try SSHRuntimeManager.fixPrivateKeyPermissions(atPath: path)
            showToast("已将私钥权限修复为 0600")
            return true
        } catch {
            showToast("修改私钥权限失败：\(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Project CRUD

    public func saveProject(
        _ project: SyncProject,
        secretUpdate: ProjectSecretUpdate = .keepExisting,
        startImmediately: Bool = false
    ) {
        var updated = project
        updated.updatedAt = Date()

        let existingIndex = config.projects.firstIndex(where: { $0.id == updated.id })
        let previousProject = existingIndex.map { config.projects[$0] }
        let wasActive = runtimeState(for: updated.id).phase.isActive

        let secretKey = CredentialStore.secretKey(for: updated.id)
        if updated.remote.authMode == .sshConfig {
            credentialStore.deleteSecret(for: secretKey)
        } else {
            switch secretUpdate {
            case .set(let secret):
                if !secret.isEmpty {
                    do {
                        try credentialStore.saveSecret(secret, for: secretKey)
                    } catch {
                        showToast("保存凭据失败：\(error.localizedDescription)")
                        return
                    }
                } else if let prev = previousProject, prev.remote.authMode != updated.remote.authMode {
                    credentialStore.deleteSecret(for: secretKey)
                }
            case .clear:
                credentialStore.deleteSecret(for: secretKey)
            case .keepExisting:
                if let prev = previousProject, prev.remote.authMode != updated.remote.authMode {
                    credentialStore.deleteSecret(for: secretKey)
                }
            }
        }

        if let index = existingIndex {
            config.projects[index] = updated
        } else {
            config.projects.append(updated)
        }
        if !config.hasCompletedOnboarding {
            config.hasCompletedOnboarding = true
        }
        persistConfig()
        syncManagedSSHConfig(showErrorToast: true)
        activeFormDraft = nil
        route = .dashboard

        if startImmediately {
            if isMutagenInstalled {
                showToast("已保存「\(updated.name)」并开始同步")
                startProject(updated)
            } else {
                showToast("已保存「\(updated.name)」，但内置同步引擎不可用，请重新安装 MiniBeam")
            }
        } else if wasActive && isMutagenInstalled && previousProject?.syncSignature != updated.syncSignature {
            showToast("已保存「\(updated.name)」并更新同步配置")
            startProject(updated)
        } else {
            showToast("已保存「\(updated.name)」")
        }
    }

    public func deleteProject(id: UUID) {
        guard let index = config.projects.firstIndex(where: { $0.id == id }) else { return }
        let removed = config.projects.remove(at: index)
        if case .edit(id) = activeFormDraft?.mode {
            activeFormDraft = nil
        }

        credentialStore.deleteSecret(for: CredentialStore.secretKey(for: id))
        persistConfig()
        syncManagedSSHConfig(showErrorToast: false)
        route = .dashboard

        Task {
            await coordinator.stopProject(removed, terminate: true)
            await coordinator.removeState(for: id)
            await refreshLogs()
            await updatePollingSchedule()
        }
        showToast("已删除「\(removed.name)」")
    }

    public func updateGlobalSettings(_ settings: GlobalSettings) {
        var normalized = settings
        normalized.weChatCLIPath = GlobalSettings.normalizeWeChatCLIPath(settings.weChatCLIPath)
        let trimmedBaseDir = settings.defaultLocalBaseDir.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.defaultLocalBaseDir = trimmedBaseDir.isEmpty
            ? GlobalSettings.defaultLocalBaseDirectory
            : trimmedBaseDir
        config.globalSettings = normalized
        persistConfig()
        Task {
            await runDiagnostics()
        }
    }

    // MARK: - Sync Actions

    public func startProject(_ project: SyncProject) {
        if let diagnostics, !diagnostics.mutagenInstalled {
            showToast("内置同步引擎不可用，请重新安装 MiniBeam")
            return
        }
        let snapshotProjects = config.projects
        Task {
            await coordinator.startProject(project, allProjects: snapshotProjects)
            await coordinator.refreshStatuses(projects: config.projects)
            await refreshLogs()
            await updatePollingSchedule()
        }
    }

    public func stopProject(_ project: SyncProject, terminate: Bool = false) {
        Task {
            await coordinator.stopProject(project, terminate: terminate)
            await refreshLogs()
            await updatePollingSchedule()
        }
    }

    public func toggleProject(_ project: SyncProject) {
        let state = runtimeState(for: project.id)
        if state.phase.isActive {
            stopProject(project, terminate: false)
        } else {
            startProject(project)
        }
    }

    public func flushProject(_ project: SyncProject) {
        Task {
            await coordinator.flushProject(project)
            await coordinator.refreshStatuses(projects: config.projects)
            await refreshLogs()
            showToast("已触发立即同步「\(project.name)」")
        }
    }

    public func openInWeChat(_ project: SyncProject) {
        Task {
            await coordinator.openInWeChat(project)
            await refreshLogs()
        }
    }

    public func openLocalFolder(_ project: SyncProject) {
        let expanded = project.local.expandedPreviewPath
        if !FileManager.default.fileExists(atPath: expanded) {
            try? FileManager.default.createDirectory(atPath: expanded, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: expanded, isDirectory: true))
    }

    public func openLocalBaseDirectory() {
        let raw = config.globalSettings.defaultLocalBaseDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = raw.isEmpty ? GlobalSettings.defaultLocalBaseDirectory : raw
        let expanded = (effective as NSString).expandingTildeInPath
        if !FileManager.default.fileExists(atPath: expanded) {
            try? FileManager.default.createDirectory(atPath: expanded, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: expanded, isDirectory: true))
    }

    public func openWeChatDevToolsApp() {
        let resolvedPath = weChatService.resolvedAppBundlePath()
        let fallbackPath = "/Applications/wechatwebdevtools.app"
        let fm = FileManager.default
        if fm.fileExists(atPath: resolvedPath) {
            NSWorkspace.shared.open(URL(fileURLWithPath: resolvedPath))
        } else if resolvedPath != fallbackPath, fm.fileExists(atPath: fallbackPath) {
            NSWorkspace.shared.open(URL(fileURLWithPath: fallbackPath))
        } else {
            showToast("未找到微信开发者工具，请在设置中确认路径")
        }
    }

    public func openWeChatDownloadPage() {
        if let url = URL(string: "https://developers.weixin.qq.com/miniprogram/dev/devtools/download.html") {
            NSWorkspace.shared.open(url)
        }
    }

    public func openLogs() {
        Task { await refreshLogs() }
        route = .logs
    }

    public func copyLocalPath(for project: SyncProject) {
        copyToPasteboard(project.local.previewPath, feedback: "已复制本地目录路径")
    }

    public func copyToPasteboard(_ text: String, feedback: String = "已复制到剪贴板") {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        showToast(feedback)
    }

    public func refreshNow() {
        Task {
            await pollOnce()
            await refreshLogs()
        }
    }

    // MARK: - Logs

    public func refreshLogs() async {
        logs = await logBuffer.recentEntries(limit: 150).reversed()
    }

    public func clearLogs() {
        Task {
            await logBuffer.clear()
            await refreshLogs()
        }
    }

    // MARK: - Shutdown & Cleanup

    public func requestQuit() {
        onRequestQuit?()
    }

    public func performShutdown(terminateSessions: Bool) async {
        await pollingScheduler?.stop()
        if terminateSessions {
            await coordinator.terminateAllManagedSessions(projects: config.projects)
        } else {
            await coordinator.cleanupAuxProcessesOnly()
        }
    }

    // MARK: - Internal Helpers

    private func pollOnce() async {
        await coordinator.refreshStatuses(projects: config.projects)
    }

    private func applyRuntimeStates(_ updated: [UUID: ProjectRuntimeState]) {
        runtimeStates = updated
        Task {
            await updatePollingSchedule()
        }
    }

    private func updatePollingSchedule() async {
        let mode = PollingMode.resolve(
            popoverVisible: isPopoverVisible,
            states: Array(runtimeStates.values)
        )
        await pollingScheduler?.updateMode(mode)
    }

    private func persistConfig() {
        do {
            try configStore.save(config)
        } catch {
            showToast("保存配置失败：\(error.localizedDescription)")
        }
    }

    private func syncManagedSSHConfig(showErrorToast: Bool) {
        do {
            try sshRuntimeManager.syncConfig(projects: config.projects)
        } catch {
            let message = error.localizedDescription
            Task {
                await logBuffer.append(
                    level: .warning,
                    source: "SSH",
                    message: "更新托管 SSH 配置失败",
                    detail: message
                )
            }
            if showErrorToast {
                showToast("更新 SSH 配置失败：\(message)")
            }
        }
    }

    public func showToast(_ message: String) {
        toastMessage = message
        toastDismissTask?.cancel()
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }
}
