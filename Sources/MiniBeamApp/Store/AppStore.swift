import AppKit
import Foundation
import MiniBeamCore
import Observation

public enum ProjectFormMode: Hashable, Equatable, Sendable {
    case create
    case edit(UUID)
}

public enum WorkspaceSection: String, CaseIterable, Identifiable, Sendable {
    case projects
    case logs
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .projects: return "项目管理"
        case .logs: return "运行日志"
        case .settings: return "全局设置"
        }
    }

    public var icon: String {
        switch self {
        case .projects: return "square.stack.3d.up"
        case .logs: return "terminal"
        case .settings: return "gearshape"
        }
    }
}

public enum ProjectWorkspaceSelection: Hashable, Equatable, Sendable {
    case project(UUID)
    case createNew
}

public enum ProjectSecretUpdate: Equatable, Sendable {
    case keepExisting
    case set(String)
    case clear
}

public enum AppUpdateUIState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case available(AppReleaseInfo)
    case downloading(release: AppReleaseInfo, receivedBytes: Int64, expectedBytes: Int64?)
    case verifying(release: AppReleaseInfo)
    case extracting(release: AppReleaseInfo)
    case readyToInstall(PreparedAppUpdate)
    case installing(release: AppReleaseInfo)
    case failed(message: String, fallbackRelease: AppReleaseInfo?)

    public var activeRelease: AppReleaseInfo? {
        switch self {
        case .available(let release),
             .downloading(let release, _, _),
             .verifying(let release),
             .extracting(let release),
             .installing(let release):
            return release
        case .readyToInstall(let prepared):
            return prepared.release
        case .failed(_, let fallback):
            return fallback
        case .idle, .checking, .upToDate:
            return nil
        }
    }

    public var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying, .extracting, .installing:
            return true
        case .idle, .upToDate, .available, .readyToInstall, .failed:
            return false
        }
    }

    public var isTransferringOrPreparing: Bool {
        switch self {
        case .downloading, .verifying, .extracting, .installing:
            return true
        default:
            return false
        }
    }
}

public enum UpdateAlertKind: Equatable, Sendable {
    case updateAvailable(AppReleaseInfo)
    case upToDate(currentVersion: String)
    case checkFailed(message: String)
}

public struct PortForwardRuleDraft: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var label: String
    public var remoteHost: String
    public var remotePortText: String
    public var localPortText: String
    public var localPortManuallyEdited: Bool
    public var allowsLANAccess: Bool
    public var autoOpenInBrowser: Bool
    public var enabled: Bool
    public var isAdvancedExpanded: Bool

    public init(
        id: UUID = UUID(),
        label: String = "",
        remoteHost: String = "127.0.0.1",
        remotePortText: String = "",
        localPortText: String = "",
        localPortManuallyEdited: Bool = false,
        allowsLANAccess: Bool = false,
        autoOpenInBrowser: Bool = false,
        enabled: Bool = true,
        isAdvancedExpanded: Bool = false
    ) {
        self.id = id
        self.label = label
        self.remoteHost = remoteHost
        self.remotePortText = remotePortText
        self.localPortText = localPortText
        self.localPortManuallyEdited = localPortManuallyEdited
        self.allowsLANAccess = allowsLANAccess
        self.autoOpenInBrowser = autoOpenInBrowser
        self.enabled = enabled
        self.isAdvancedExpanded = isAdvancedExpanded
    }

    public init(from rule: PortForwardRule) {
        let nonDefaultHost = rule.effectiveRemoteHost != "127.0.0.1"
            && rule.effectiveRemoteHost.lowercased() != "localhost"
        self.id = rule.id
        self.label = rule.label
        self.remoteHost = nonDefaultHost ? rule.effectiveRemoteHost : "127.0.0.1"
        self.remotePortText = String(rule.remotePort)
        self.localPortText = String(rule.localPort)
        self.localPortManuallyEdited = rule.localPort != rule.remotePort
        self.allowsLANAccess = rule.allowsLANAccess
        self.autoOpenInBrowser = rule.autoOpenInBrowser
        self.enabled = rule.enabled
        self.isAdvancedExpanded = nonDefaultHost || rule.allowsLANAccess || rule.autoOpenInBrowser
    }

    public var parsedRemotePort: Int? {
        SSHInputParser.parsePort(remotePortText)
    }

    public var parsedLocalPort: Int? {
        SSHInputParser.parsePort(localPortText)
    }

    public var hasInvalidRemotePort: Bool {
        !remotePortText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && parsedRemotePort == nil
    }

    public var hasInvalidLocalPort: Bool {
        !localPortText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && parsedLocalPort == nil
    }

    public var isValid: Bool {
        parsedRemotePort != nil && parsedLocalPort != nil
    }

    public func toRule() -> PortForwardRule? {
        guard let remotePort = parsedRemotePort, let localPort = parsedLocalPort else {
            return nil
        }
        let trimmedHost = remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
        return PortForwardRule(
            id: id,
            localPort: localPort,
            remotePort: remotePort,
            enabled: enabled,
            label: label.trimmingCharacters(in: .whitespacesAndNewlines),
            remoteHost: trimmedHost.isEmpty ? "127.0.0.1" : trimmedHost,
            localBindAddress: allowsLANAccess ? "0.0.0.0" : "127.0.0.1",
            autoOpenInBrowser: autoOpenInBrowser
        )
    }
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
    public var portForwards: [PortForwardRuleDraft]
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
        portForwards: [PortForwardRuleDraft] = [],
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
        self.portForwards = portForwards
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
    public private(set) var primaryLANIPv4: String? = nil

    // Desktop Workspace Navigation State
    public var workspaceSection: WorkspaceSection = .projects
    public var projectSelection: ProjectWorkspaceSelection? = nil
    public var activeFormDraft: ProjectFormDraft?
    public var logWarningsOnly: Bool = false
    public var logSourceFilter: String? = nil

    public var isCheckingDiagnostics: Bool = false
    public var isPresentingModalPanel: Bool = false
    public var showWeChatPortGuide: Bool = false
    public var toastMessage: String? = nil

    // Software Update State
    public private(set) var updateState: AppUpdateUIState = .idle
    public private(set) var lastUpdateCheckAt: Date? = nil
    public private(set) var isTerminatingForUpdate: Bool = false

    public private(set) var isPopoverVisible: Bool = false
    public private(set) var isMainWindowVisible: Bool = false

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
    private let updateService: AppUpdateService
    private let coordinator: SyncCoordinator
    private var pollingScheduler: PollingScheduler?
    private var toastDismissTask: Task<Void, Never>?
    private var updateDownloadTask: Task<Void, Never>?
    private var periodicUpdateCheckTask: Task<Void, Never>?
    private var preparedUpdate: PreparedAppUpdate?

    public var onRequestQuit: (() -> Void)?
    public var onRequestOpenMainWindow: (() -> Void)?
    public var onRequestClosePopover: (() -> Void)?
    public var onPresentWeChatPortGuide: (() -> Void)?
    public var onPresentUpdateAlert: ((UpdateAlertKind) -> Void)?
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

        self.updateService = AppUpdateService(
            processRunner: runner,
            logBuffer: logBuffer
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

        self.sshHostEntries = sshConfigParser.parseDefaultConfig()
        self.workspaceSection = .projects

        if loadedConfig.projects.isEmpty && !loadedConfig.hasCompletedOnboarding {
            self.projectSelection = .createNew
            self.ensureFormDraft(for: .create, forceReset: true)
        } else if let first = loadedConfig.projects.first {
            self.projectSelection = .project(first.id)
            self.ensureFormDraft(for: .edit(first.id), forceReset: true)
        } else {
            self.projectSelection = nil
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

    public var isAnySurfaceVisible: Bool {
        isPopoverVisible || isMainWindowVisible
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
        runtimeStates.values.filter { $0.hasAnyActiveSession }.count
    }

    public var activeSyncCount: Int {
        runtimeStates.values.filter { $0.phase.isActive }.count
    }

    public var activeTunnelCount: Int {
        runtimeStates.values.reduce(0) { $0 + $1.activeTunnelCount }
    }

    public var operationalStatusSummary: String {
        let status = globalStatus
        switch status {
        case .idle:
            return status.displayTitle
        case .error:
            return status.displayTitle
        case .syncing:
            if activeSyncCount == 0 && activeTunnelCount > 0 {
                return "正在连接隧道 · \(activeTunnelCount) 个端口"
            }
            return "\(status.displayTitle) · \(activeProjectCount) 个运行中"
        case .watching:
            if activeSyncCount == 0 && activeTunnelCount > 0 {
                return "隧道运行中 · \(activeTunnelCount) 个端口"
            }
            if activeTunnelCount > 0 {
                return "\(status.displayTitle) · \(activeProjectCount) 项 (\(activeTunnelCount) 端口)"
            }
            return "\(status.displayTitle) · \(activeProjectCount) 个运行中"
        }
    }

    public var errorProjectCount: Int {
        runtimeStates.values.filter { $0.hasAnyError }.count
    }

    public var hasRunningSessions: Bool {
        activeProjectCount > 0
    }

    public var warningOrErrorLogCount: Int {
        logs.filter { $0.level == .error || $0.level == .warning }.count
    }

    public var currentAppVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "1.2.0"
    }

    public var currentBuildNumber: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "3"
    }

    public var availableUpdateRelease: AppReleaseInfo? {
        updateState.activeRelease
    }

    public var shouldShowUpdateBanner: Bool {
        switch updateState {
        case .available(let release):
            return config.globalSettings.skippedUpdateVersion != release.versionString
        case .downloading, .verifying, .extracting, .readyToInstall, .installing:
            return true
        case .idle, .checking, .upToDate, .failed:
            return false
        }
    }

    public var hasVisibleUpdateBadge: Bool {
        shouldShowUpdateBanner
    }

    public func runtimeState(for projectID: UUID) -> ProjectRuntimeState {
        runtimeStates[projectID] ?? ProjectRuntimeState()
    }

    public func project(for id: UUID) -> SyncProject? {
        config.projects.first(where: { $0.id == id })
    }

    public var isFormDirty: Bool {
        guard let draft = activeFormDraft else { return false }
        switch draft.mode {
        case .create:
            return draft.framework != .taro
                || !draft.portForwards.isEmpty
                || !draft.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !draft.remoteDistPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !draft.remoteUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !draft.remotePortText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !draft.identityFilePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !draft.passwordInput.isEmpty
                || !draft.passphraseInput.isEmpty

        case .edit(let id):
            guard let saved = config.projects.first(where: { $0.id == id }) else {
                return false
            }
            let draftName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let draftHost = draft.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
            let draftUser = draft.remoteUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            let savedUser = saved.remote.trimmedUsername ?? ""
            let draftPort = draft.remotePortText.trimmingCharacters(in: .whitespacesAndNewlines)
            let savedPort = saved.remote.validPort.map(String.init) ?? ""
            let draftIdentity = draft.authMode == .privateKey
                ? draft.identityFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
            let savedIdentity = saved.remote.authMode == .privateKey
                ? (saved.remote.trimmedIdentityFilePath ?? "")
                : ""
            let draftDist = draft.remoteDistPath.trimmingCharacters(in: .whitespacesAndNewlines)
            let draftLocal = draft.localPreviewPath.trimmingCharacters(in: .whitespacesAndNewlines)
            let draftIgnores = draft.ignoreRulesText
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let savedPortDrafts = saved.portForwards.map(PortForwardRuleDraft.init(from:))
            let portsChanged: Bool = {
                guard draft.portForwards.count == savedPortDrafts.count else { return true }
                for (lhs, rhs) in zip(draft.portForwards, savedPortDrafts) {
                    if let lRule = lhs.toRule(), let rRule = rhs.toRule() {
                        if lRule != rRule { return true }
                    } else if lhs != rhs {
                        return true
                    }
                }
                return false
            }()

            return draftName != saved.name
                || draft.framework != saved.framework
                || draftHost != saved.remote.trimmedHost
                || draftUser != savedUser
                || draftPort != savedPort
                || draft.authMode != saved.remote.authMode
                || draftIdentity != savedIdentity
                || !draft.passwordInput.isEmpty
                || !draft.passphraseInput.isEmpty
                || draft.clearSavedSecretRequested
                || draftDist != saved.remote.trimmedDistPath
                || draftLocal != saved.local.previewPath.trimmingCharacters(in: .whitespacesAndNewlines)
                || draftIgnores != saved.syncOptions.normalizedIgnores
                || draft.autoOpenDevTools != saved.syncOptions.autoOpenDevTools
                || portsChanged
        }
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

    // MARK: - Workspace Navigation & Form Draft Management

    public func openWorkspace(section: WorkspaceSection = .projects) {
        workspaceSection = section
        if section == .projects {
            ensureValidProjectSelection()
        }
        onRequestClosePopover?()
        onRequestOpenMainWindow?()
    }

    public func openNewProjectInWorkspace() {
        reloadSSHHosts()
        projectSelection = .createNew
        ensureFormDraft(for: .create, forceReset: false)
        openWorkspace(section: .projects)
    }

    public func openProjectInWorkspace(_ id: UUID) {
        reloadSSHHosts()
        selectWorkspaceProject(id)
        openWorkspace(section: .projects)
    }

    public func openLogsInWorkspace(sourceFilter: String? = nil, warningsOnly: Bool = false) {
        logSourceFilter = sourceFilter
        logWarningsOnly = warningsOnly
        Task { await refreshLogs() }
        openWorkspace(section: .logs)
    }

    public func openSettingsInWorkspace() {
        Task { await runDiagnostics() }
        openWorkspace(section: .settings)
    }

    public func selectWorkspaceProject(_ id: UUID) {
        guard config.projects.contains(where: { $0.id == id }) else { return }
        projectSelection = .project(id)
        ensureFormDraft(for: .edit(id), forceReset: true)
    }

    public func beginCreateProjectInWorkspace() {
        reloadSSHHosts()
        projectSelection = .createNew
        ensureFormDraft(for: .create, forceReset: true)
    }

    public func discardFormChanges() {
        guard let draft = activeFormDraft else { return }
        ensureFormDraft(for: draft.mode, forceReset: true)
    }

    private func ensureValidProjectSelection() {
        switch projectSelection {
        case .createNew:
            ensureFormDraft(for: .create, forceReset: false)
        case .project(let id):
            if config.projects.contains(where: { $0.id == id }) {
                ensureFormDraft(for: .edit(id), forceReset: false)
            } else if let first = config.projects.first {
                projectSelection = .project(first.id)
                ensureFormDraft(for: .edit(first.id), forceReset: true)
            } else {
                projectSelection = isFirstRunGuidedSetup ? .createNew : nil
                if projectSelection == .createNew {
                    ensureFormDraft(for: .create, forceReset: false)
                } else {
                    activeFormDraft = nil
                }
            }
        case nil:
            if isFirstRunGuidedSetup {
                projectSelection = .createNew
                ensureFormDraft(for: .create, forceReset: false)
            } else if let first = config.projects.first {
                projectSelection = .project(first.id)
                ensureFormDraft(for: .edit(first.id), forceReset: true)
            }
        }
    }

    @discardableResult
    public func ensureFormDraft(for mode: ProjectFormMode, forceReset: Bool = false) -> ProjectFormDraft? {
        if !forceReset, let existing = activeFormDraft, existing.mode == mode {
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
                portForwards: project.portForwards.map(PortForwardRuleDraft.init(from:)),
                createdAt: project.createdAt,
                sshTestResult: nil,
                isAdvancedExpanded: false
            )
        }

        activeFormDraft = created
        return created
    }

    public func cancelProjectForm() {
        if isFirstRunGuidedSetup {
            completeOnboarding()
            return
        }
        activeFormDraft = nil
        if let first = config.projects.first {
            projectSelection = .project(first.id)
            ensureFormDraft(for: .edit(first.id), forceReset: true)
        } else {
            projectSelection = nil
        }
    }

    public func completeOnboarding() {
        if !config.hasCompletedOnboarding {
            config.hasCompletedOnboarding = true
            persistConfig()
        }
        activeFormDraft = nil
        if let first = config.projects.first {
            projectSelection = .project(first.id)
            ensureFormDraft(for: .edit(first.id), forceReset: true)
        } else {
            projectSelection = nil
        }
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
                            self.onPresentWeChatPortGuide?()
                        } else if let desc = error.errorDescription {
                            self.showToast(desc)
                        }
                    }
                },
                onOpenBrowserURL: { url in
                    Task { @MainActor in
                        NSWorkspace.shared.open(url)
                    }
                }
            )
        )

        primaryLANIPv4 = PortAvailabilityChecker.primaryLANIPv4Address()
        reloadSSHHosts()
        syncManagedSSHConfig(showErrorToast: false)
        await runDiagnostics(initialLaunch: true)
        await coordinator.reconcileOnLaunch(projects: config.projects)
        await refreshLogs()
        await updatePollingSchedule()

        if let updatedFrom = Self.extractUpdatedFromArgument() {
            showToast("已从 v\(updatedFrom) 成功升级至 v\(currentAppVersion)")
        }

        startPeriodicUpdateChecker()
    }

    private static func extractUpdatedFromArgument() -> String? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--updated-from"),
              idx + 1 < args.count else {
            return nil
        }
        let prev = args[idx + 1].trimmingCharacters(in: .whitespacesAndNewlines)
        return prev.isEmpty ? nil : prev
    }

    public func setPopoverVisible(_ visible: Bool) {
        isPopoverVisible = visible
        if visible {
            primaryLANIPv4 = PortAvailabilityChecker.primaryLANIPv4Address()
        }
        Task {
            if visible {
                await pollOnce()
            }
            await updatePollingSchedule()
        }
    }

    public func setMainWindowVisible(_ visible: Bool) {
        isMainWindowVisible = visible
        if visible {
            primaryLANIPv4 = PortAvailabilityChecker.primaryLANIPv4Address()
        }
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
            projectSelection = .createNew
            ensureFormDraft(for: .create, forceReset: false)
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
        let wasActive = runtimeState(for: updated.id).hasAnyActiveSession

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

        projectSelection = .project(updated.id)
        ensureFormDraft(for: .edit(updated.id), forceReset: true)

        if startImmediately {
            if isMutagenInstalled {
                showToast(
                    updated.requiresFileSync
                        ? "已保存「\(updated.name)」并开始同步"
                        : "已保存「\(updated.name)」并启动端口隧道"
                )
                startProject(updated)
            } else {
                showToast("已保存「\(updated.name)」，但内置同步引擎不可用，请重新安装 MiniBeam")
            }
        } else if wasActive && isMutagenInstalled && (
            previousProject?.syncSignature != updated.syncSignature
                || previousProject?.requiresFileSync != updated.requiresFileSync
                || previousProject?.portForwards != updated.portForwards
        ) {
            showToast("已保存「\(updated.name)」并更新运行配置")
            let snapshotProjects = config.projects
            Task {
                await coordinator.reconcileActiveProjectAfterSave(
                    updated,
                    previousProject: previousProject,
                    allProjects: snapshotProjects
                )
                await coordinator.refreshStatuses(projects: config.projects)
                await refreshLogs()
                await updatePollingSchedule()
            }
        } else {
            showToast("已保存「\(updated.name)」")
        }
    }

    public func deleteProject(id: UUID) {
        guard let index = config.projects.firstIndex(where: { $0.id == id }) else { return }
        let removed = config.projects.remove(at: index)

        credentialStore.deleteSecret(for: CredentialStore.secretKey(for: id))
        persistConfig()
        syncManagedSSHConfig(showErrorToast: false)

        if config.projects.isEmpty {
            activeFormDraft = nil
            projectSelection = nil
        } else {
            let nextIndex = min(index, config.projects.count - 1)
            let nextProject = config.projects[nextIndex]
            projectSelection = .project(nextProject.id)
            ensureFormDraft(for: .edit(nextProject.id), forceReset: true)
        }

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

    public func stopAllActiveProjects() {
        let active = config.projects.filter { runtimeState(for: $0.id).hasAnyActiveSession }
        guard !active.isEmpty else { return }
        Task {
            for project in active {
                await coordinator.stopProject(project, terminate: false)
            }
            await refreshLogs()
            await updatePollingSchedule()
            showToast("已暂停 \(active.count) 个运行中的项目")
        }
    }

    public func toggleProject(_ project: SyncProject) {
        let state = runtimeState(for: project.id)
        if state.hasAnyActiveSession {
            stopProject(project, terminate: false)
        } else {
            startProject(project)
        }
    }

    // MARK: - Port Tunnel Actions

    public func conflictingProjectName(forLocalPort port: Int, excludingProjectID: UUID) -> String? {
        for project in config.projects where project.id != excludingProjectID {
            if project.portForwards.contains(where: { $0.enabled && $0.localPort == port }) {
                return project.name
            }
        }
        return nil
    }

    public func toggleTunnelRule(projectID: UUID, ruleID: UUID) {
        guard let pIndex = config.projects.firstIndex(where: { $0.id == projectID }),
              let rIndex = config.projects[pIndex].portForwards.firstIndex(where: { $0.id == ruleID })
        else {
            return
        }

        let wasFormClean = !isFormDirty
        config.projects[pIndex].portForwards[rIndex].enabled.toggle()
        config.projects[pIndex].updatedAt = Date()
        let updatedProject = config.projects[pIndex]
        let updatedRule = updatedProject.portForwards[rIndex]
        persistConfig()

        if wasFormClean, activeFormDraft?.mode == .edit(projectID) {
            ensureFormDraft(for: .edit(projectID), forceReset: true)
        }

        let snapshotProjects = config.projects
        Task {
            if updatedRule.enabled {
                if isMutagenInstalled {
                    await coordinator.startTunnelRule(
                        project: updatedProject,
                        ruleID: ruleID,
                        allProjects: snapshotProjects
                    )
                    await coordinator.refreshStatuses(projects: config.projects)
                }
            } else {
                await coordinator.stopTunnelRule(
                    project: updatedProject,
                    ruleID: ruleID,
                    terminate: true
                )
            }
            await refreshLogs()
            await updatePollingSchedule()
        }
    }

    public func retryTunnelRule(project: SyncProject, ruleID: UUID) {
        guard isMutagenInstalled else {
            showToast("内置同步引擎不可用，请重新安装 MiniBeam")
            return
        }
        let snapshotProjects = config.projects
        Task {
            await coordinator.startTunnelRule(
                project: project,
                ruleID: ruleID,
                allProjects: snapshotProjects
            )
            await coordinator.refreshStatuses(projects: config.projects)
            await refreshLogs()
            await updatePollingSchedule()
        }
    }

    public func openTunnel(_ rule: PortForwardRule) {
        if rule.looksLikeHTTPPort, let url = rule.localHTTPURL {
            NSWorkspace.shared.open(url)
        } else {
            copyTunnelLocalAddress(rule, includeScheme: false)
        }
    }

    public func openTunnelInBrowser(_ rule: PortForwardRule) {
        if let url = rule.localHTTPURL {
            NSWorkspace.shared.open(url)
        }
    }

    public func copyTunnelLocalAddress(_ rule: PortForwardRule, includeScheme: Bool? = nil) {
        let useScheme = includeScheme ?? rule.looksLikeHTTPPort
        let text = useScheme ? "http://localhost:\(rule.localPort)" : "127.0.0.1:\(rule.localPort)"
        copyToPasteboard(text, feedback: "已复制 \(text)")
    }

    public func copyTunnelLANAddress(_ rule: PortForwardRule) {
        let resolvedIP = primaryLANIPv4 ?? PortAvailabilityChecker.primaryLANIPv4Address()
        if let ip = resolvedIP {
            primaryLANIPv4 = ip
            let text = rule.lanAccessString(lanIP: ip)
            copyToPasteboard(text, feedback: "已复制局域网地址 \(text)")
        } else {
            showToast("暂未检测到局域网 IPv4 地址，请检查 Wi-Fi 或网络连接")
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

    public func copyLocalPath(for project: SyncProject) {
        copyToPasteboard(project.local.previewPath, feedback: "已复制本地目录路径")
    }

    public func copyRemoteEndpoint(for project: SyncProject) {
        copyToPasteboard(project.remote.displayEndpoint, feedback: "已复制远程目录地址")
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
        logs = await logBuffer.recentEntries(limit: 200).reversed()
    }

    public func clearLogs() {
        Task {
            await logBuffer.clear()
            await refreshLogs()
        }
    }

    // MARK: - Software Updates

    private func startPeriodicUpdateChecker() {
        periodicUpdateCheckTask?.cancel()
        periodicUpdateCheckTask = Task { [weak self] in
            // Delay initial check slightly so launch diagnostics and Mutagen reconciliation settle first
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            if let self, self.config.globalSettings.autoCheckUpdates {
                await self.performUpdateCheck(userInitiated: false, presentAlertResult: false)
            }

            // Re-check every 12 hours while MiniBeam stays resident in the menu bar
            let twelveHoursNs: UInt64 = 12 * 3600 * 1_000_000_000
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: twelveHoursNs)
                guard !Task.isCancelled, let self else { return }
                if self.config.globalSettings.autoCheckUpdates {
                    await self.performUpdateCheck(userInitiated: false, presentAlertResult: false)
                }
            }
        }
    }

    public func checkForUpdates(userInitiated: Bool = true, presentAlertResult: Bool = false) {
        Task {
            await performUpdateCheck(userInitiated: userInitiated, presentAlertResult: presentAlertResult)
        }
    }

    public func performUpdateCheck(userInitiated: Bool, presentAlertResult: Bool) async {
        if updateState.isTransferringOrPreparing {
            if presentAlertResult {
                openSettingsInWorkspace()
            }
            return
        }

        if case .readyToInstall(let prepared) = updateState {
            if FileManager.default.fileExists(atPath: prepared.extractedAppBundleURL.path) {
                if presentAlertResult {
                    onPresentUpdateAlert?(.updateAvailable(prepared.release))
                }
                return
            } else {
                preparedUpdate = nil
            }
        }

        if updateState == .checking {
            return
        }

        let previousAvailable: AppReleaseInfo?
        if case .available(let existing) = updateState {
            previousAvailable = existing
        } else {
            previousAvailable = nil
        }

        if userInitiated || previousAvailable == nil {
            updateState = .checking
        }

        do {
            let result = try await updateService.checkForUpdates(ignoreCache: userInitiated)
            let now = Date()
            lastUpdateCheckAt = now
            await refreshLogs()

            switch result {
            case .upToDate:
                cleanupPreparedUpdate()
                updateState = .upToDate(checkedAt: now)
                if userInitiated {
                    if presentAlertResult {
                        onPresentUpdateAlert?(.upToDate(currentVersion: currentAppVersion))
                    } else {
                        showToast("当前已是最新版本 (v\(currentAppVersion))")
                    }
                }

            case .updateAvailable(let release):
                if userInitiated, config.globalSettings.skippedUpdateVersion == release.versionString {
                    var settings = config.globalSettings
                    settings.skippedUpdateVersion = nil
                    config.globalSettings = settings
                    persistConfig()
                }
                updateState = .available(release)
                if presentAlertResult {
                    onPresentUpdateAlert?(.updateAvailable(release))
                } else if userInitiated {
                    showToast("发现新版本 \(release.displayVersion)")
                }
            }
        } catch is CancellationError {
            if let previousAvailable {
                updateState = .available(previousAvailable)
            } else {
                updateState = .idle
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            await refreshLogs()
            if userInitiated {
                updateState = .failed(message: message, fallbackRelease: previousAvailable)
                if presentAlertResult {
                    onPresentUpdateAlert?(.checkFailed(message: message))
                } else {
                    showToast(message)
                }
            } else {
                // Silent background check: never surface transient network or rate-limit errors
                if let previousAvailable {
                    updateState = .available(previousAvailable)
                } else {
                    updateState = .idle
                }
            }
        }
    }

    public func startInAppUpdate(for release: AppReleaseInfo, autoInstallWhenReady: Bool = true) {
        guard !updateState.isTransferringOrPreparing else { return }

        guard release.canInstallInApp else {
            openReleasePage(release)
            return
        }

        // Validate target bundle writability up front before downloading the archive
        do {
            try AppUpdateService.validateInstallTarget(bundleURL: Bundle.main.bundleURL)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            updateState = .failed(message: message, fallbackRelease: release)
            showToast(message)
            return
        }

        updateDownloadTask?.cancel()
        cleanupPreparedUpdate()
        updateState = .downloading(release: release, receivedBytes: 0, expectedBytes: release.zipAsset?.size)

        let service = updateService
        updateDownloadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let prepared = try await service.prepareUpdate(for: release) { [weak self] step in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        switch step {
                        case .downloading(let received, let expected):
                            self.updateState = .downloading(
                                release: release,
                                receivedBytes: received,
                                expectedBytes: expected
                            )
                        case .verifying:
                            self.updateState = .verifying(release: release)
                        case .extracting:
                            self.updateState = .extracting(release: release)
                        }
                    }
                }

                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: prepared.stagingDirectory)
                    return
                }

                self.preparedUpdate = prepared
                self.updateState = .readyToInstall(prepared)
                await self.refreshLogs()

                if autoInstallWhenReady {
                    self.installPreparedUpdateAndRelaunch()
                } else {
                    self.showToast("\(release.displayVersion) 下载完成，点击即可重启升级")
                }
            } catch is CancellationError {
                self.updateState = .available(release)
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.updateState = .failed(message: message, fallbackRelease: release)
                await self.refreshLogs()
                self.showToast(message)
            }
        }
    }

    public func cancelUpdateDownload() {
        let release = updateState.activeRelease
        updateDownloadTask?.cancel()
        updateDownloadTask = nil
        cleanupPreparedUpdate()
        if let release {
            updateState = .available(release)
        } else {
            updateState = .idle
        }
    }

    public func installPreparedUpdateAndRelaunch() {
        let prepared: PreparedAppUpdate?
        if case .readyToInstall(let p) = updateState {
            prepared = p
        } else {
            prepared = preparedUpdate
        }

        guard let prepared else { return }

        updateState = .installing(release: prepared.release)
        do {
            try AppUpdateService.launchDetachedInstaller(
                prepared: prepared,
                targetBundleURL: Bundle.main.bundleURL,
                currentPID: ProcessInfo.processInfo.processIdentifier,
                previousVersion: currentAppVersion
            )
            isTerminatingForUpdate = true
            onRequestQuit?()
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            updateState = .failed(message: message, fallbackRelease: prepared.release)
            showToast(message)
        }
    }

    public func skipUpdateVersion(_ versionString: String) {
        var settings = config.globalSettings
        settings.skippedUpdateVersion = versionString
        config.globalSettings = settings
        persistConfig()
        showToast("已忽略 v\(versionString) 的更新提醒")
    }

    public func setAutoCheckUpdates(_ enabled: Bool) {
        guard config.globalSettings.autoCheckUpdates != enabled else { return }
        var settings = config.globalSettings
        settings.autoCheckUpdates = enabled
        config.globalSettings = settings
        persistConfig()
        if enabled {
            checkForUpdates(userInitiated: false, presentAlertResult: false)
        }
    }

    public func openReleasePage(_ release: AppReleaseInfo? = nil) {
        if let url = release?.htmlURL {
            NSWorkspace.shared.open(url)
            return
        }
        Task {
            let url = await updateService.releasesWebURL
            NSWorkspace.shared.open(url)
        }
    }

    private func cleanupPreparedUpdate() {
        if let preparedUpdate {
            try? FileManager.default.removeItem(at: preparedUpdate.stagingDirectory)
            self.preparedUpdate = nil
        }
    }

    // MARK: - Shutdown & Cleanup

    public func requestQuit() {
        onRequestQuit?()
    }

    public func performShutdown(terminateSessions: Bool) async {
        periodicUpdateCheckTask?.cancel()
        updateDownloadTask?.cancel()
        if !isTerminatingForUpdate {
            cleanupPreparedUpdate()
        }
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
            uiVisible: isAnySurfaceVisible,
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
