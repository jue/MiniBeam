import AppKit
import MiniBeamCore
import SwiftUI

struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: AppStore

    @State private var weChatCLIPath: String = ""
    @State private var defaultLocalBaseDir: String = ""
    @State private var customMutagenPath: String = ""
    @State private var quitBehavior: QuitBehavior = .ask
    @State private var isAdvancedEngineExpanded: Bool = false
    @State private var isSaving: Bool = false

    private var isDirty: Bool {
        let saved = store.config.globalSettings
        let normalizedWeChat = GlobalSettings.normalizeWeChatCLIPath(weChatCLIPath)
        let trimmedBase = defaultLocalBaseDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBase = trimmedBase.isEmpty ? GlobalSettings.defaultLocalBaseDirectory : trimmedBase
        let trimmedMutagen = customMutagenPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedMutagen: String? = trimmedMutagen.isEmpty ? nil : trimmedMutagen

        return normalizedWeChat != saved.weChatCLIPath
            || resolvedBase != saved.defaultLocalBaseDir
            || resolvedMutagen != saved.mutagenBinaryPath
            || quitBehavior != saved.quitBehavior
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    softwareUpdateCard
                    environmentDiagnosticsCard
                    localAndWeChatConfigCard
                    appBehaviorCard
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 740, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            bottomBar
        }
        .onAppear(perform: loadSettings)
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("全局设置与环境诊断")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("检查同步引擎与微信开发者工具就绪状态，管理默认同步目录与应用退出行为")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                Task { await store.runDiagnostics() }
            } label: {
                HStack(spacing: 5) {
                    if store.isCheckingDiagnostics {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.75)
                            .frame(width: 11, height: 11)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                    }
                    Text("重新自检")
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(store.isCheckingDiagnostics)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(MiniBeamTheme.workspaceBar(for: colorScheme))
    }

    // MARK: - Card 0: Software Update

    private var softwareUpdateCard: some View {
        MiniBeamCard(
            padding: 15,
            borderColor: store.hasVisibleUpdateBadge ? Color.accentColor.opacity(0.32) : nil
        ) {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitleRow(
                    title: "版本与软件更新",
                    icon: "arrow.down.app.fill",
                    trailing: store.lastUpdateCheckAt.map { "最近检查：\($0.formatted(date: .omitted, time: .shortened))" }
                )

                // Current Version & Check Button Row
                HStack(alignment: .center, spacing: 11) {
                    AppBrandIcon(size: 34)

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 6) {
                            Text("MiniBeam v\(store.currentAppVersion)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.primary)

                            Text("Build \(store.currentBuildNumber)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.tertiary)

                            updateStatusPill
                        }

                        Text(updateSummarySubtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    Button {
                        store.checkForUpdates(userInitiated: true, presentAlertResult: false)
                    } label: {
                        HStack(spacing: 5) {
                            if store.updateState == .checking {
                                ProgressView()
                                    .controlSize(.mini)
                                    .scaleEffect(0.75)
                                    .frame(width: 11, height: 11)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 11))
                            }
                            Text(store.updateState == .checking ? "正在检查…" : "检查更新")
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(store.updateState.isBusy)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                        .fill(MiniBeamTheme.surfaceFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                                .strokeBorder(MiniBeamTheme.subtleBorder, lineWidth: 1)
                        )
                )

                // Dynamic Update Detail / Progress / Error Box
                updateDetailSection

                Divider()
                    .opacity(0.6)

                // Auto-check Toggle Row
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自动检查软件更新")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.primary)
                        Text("启动时及后台驻留期间定期静默检测 GitHub Releases 新版本，有更新时通过轻量徽章提醒")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 12)

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { store.config.globalSettings.autoCheckUpdates },
                            set: { store.setAutoCheckUpdates($0) }
                        )
                    )
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }
            }
        }
    }

    @ViewBuilder
    private var updateStatusPill: some View {
        switch store.updateState {
        case .idle:
            EmptyView()
        case .checking:
            statusCapsule(text: "检查中", color: .secondary)
        case .upToDate:
            statusCapsule(text: "已是最新", color: .green)
        case .available(let release):
            statusCapsule(text: "可升级 \(release.displayVersion)", color: .accentColor)
        case .downloading:
            statusCapsule(text: "下载中", color: .blue)
        case .verifying:
            statusCapsule(text: "校验中", color: .blue)
        case .extracting:
            statusCapsule(text: "解压中", color: .blue)
        case .readyToInstall(let prepared):
            statusCapsule(text: "\(prepared.release.displayVersion) 待重启", color: .green)
        case .installing:
            statusCapsule(text: "正在重启", color: .green)
        case .failed:
            statusCapsule(text: "检查或升级异常", color: .orange)
        }
    }

    private func statusCapsule(text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }

    private var updateSummarySubtitle: String {
        switch store.updateState {
        case .idle:
            return "通过 GitHub Releases 分发更新包，支持 SHA-256 校验与一键原地升级"
        case .checking:
            return "正在连接 GitHub Releases 获取最新版本信息…"
        case .upToDate:
            return "当前运行的已是最新发布版本"
        case .available(let release):
            return "发现新版本 \(release.displayVersion)，升级过程中后台同步会话将保持运行"
        case .downloading(let release, _, _):
            return "正在下载 \(release.displayVersion) 更新压缩包…"
        case .verifying(let release):
            return "正在校验 \(release.displayVersion) 的 SHA-256 签名摘要…"
        case .extracting(let release):
            return "正在解压并验证 \(release.displayVersion) 应用签名…"
        case .readyToInstall(let prepared):
            return "\(prepared.release.displayVersion) 已准备就绪，重启后立即切换至新版本"
        case .installing(let release):
            return "正在无缝替换并重启至 \(release.displayVersion)…"
        case .failed:
            return "未能完成在线更新操作，可重试或前往 GitHub 手动下载安装"
        }
    }

    @ViewBuilder
    private var updateDetailSection: some View {
        switch store.updateState {
        case .available(let release):
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)

                    Text(release.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)

                    if let published = release.publishedAt {
                        Text(published.formatted(date: .abbreviated, time: .omitted))
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }

                    if store.config.globalSettings.skippedUpdateVersion == release.versionString {
                        Text("已忽略横幅提醒")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }

                    Spacer()
                }

                if !release.notes.isEmpty {
                    ScrollView {
                        Text(release.notes)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 130)
                    .padding(9)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(MiniBeamTheme.insetFill(for: colorScheme))
                    )
                }

                HStack(spacing: 8) {
                    Button {
                        store.startInAppUpdate(for: release, autoInstallWhenReady: true)
                    } label: {
                        Label(
                            release.canInstallInApp ? "一键下载并升级" : "前往下载页面",
                            systemImage: release.canInstallInApp ? "arrow.down.circle.fill" : "safari"
                        )
                        .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)

                    Button("前往 GitHub Release") {
                        store.openReleasePage(release)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)

                    Spacer()

                    if store.config.globalSettings.skippedUpdateVersion != release.versionString {
                        Button("忽略此版本") {
                            store.skipUpdateVersion(release.versionString)
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                    .fill(Color.accentColor.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 1)
                    )
            )

        case .downloading(let release, let received, let expected):
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("正在下载 \(release.displayVersion)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)

                    Spacer()

                    Text(UpdateProgressFormatter.detailedProgressText(received: received, expected: expected))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                if let expected, expected > 0 {
                    ProgressView(value: min(Double(received), Double(expected)), total: Double(expected))
                        .progressViewStyle(.linear)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }

                HStack {
                    Text("下载完成后将自动校验 SHA-256 与代码签名并无缝重启")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button("取消下载") {
                        store.cancelUpdateDownload()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                    .fill(MiniBeamTheme.surfaceFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                            .strokeBorder(MiniBeamTheme.subtleBorder, lineWidth: 1)
                    )
            )

        case .verifying(let release):
            updateStepProgressRow(text: "正在验证 \(release.displayVersion) 安装包 SHA-256 校验值…")

        case .extracting(let release):
            updateStepProgressRow(text: "正在解压并验证 \(release.displayVersion) 应用签名完整性…")

        case .installing(let release):
            updateStepProgressRow(text: "正在退出当前实例并替换升级至 \(release.displayVersion)…")

        case .readyToInstall(let prepared):
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.green)

                VStack(alignment: .leading, spacing: 2) {
                    Text("MiniBeam \(prepared.release.displayVersion) 已就绪")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("点击右侧按钮立即替换并重启应用，正在运行的后台同步任务不会中断。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("立即重启并安装") {
                    store.installPreparedUpdateAndRelaunch()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                    .fill(Color.green.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                            .strokeBorder(Color.green.opacity(0.25), lineWidth: 1)
                    )
            )

        case .failed(let message, let fallbackRelease):
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.orange)

                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                if let release = fallbackRelease, release.canInstallInApp {
                    Button("重试") {
                        store.startInAppUpdate(for: release, autoInstallWhenReady: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button("前往 GitHub 下载") {
                    store.openReleasePage(fallbackRelease)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                    .fill(Color.orange.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.25), lineWidth: 1)
                    )
            )

        case .idle, .checking, .upToDate:
            EmptyView()
        }
    }

    private func updateStepProgressRow(text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                .fill(MiniBeamTheme.surfaceFill)
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                        .strokeBorder(MiniBeamTheme.subtleBorder, lineWidth: 1)
                )
        )
    }

    // MARK: - Card 1: Environment Diagnostics

    private var environmentDiagnosticsCard: some View {
        MiniBeamCard(padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitleRow(
                    title: "运行环境自检",
                    icon: "checkmark.shield.fill",
                    trailing: store.diagnostics.map { "最近检测：\($0.checkedAt.formatted(date: .omitted, time: .shortened))" }
                )

                // Row 1: Mutagen Engine
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: store.isMutagenInstalled ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(store.isMutagenInstalled ? Color.green : Color.red)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Mutagen 同步引擎")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.primary)

                            Text(store.mutagenStatusSummary)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(store.isMutagenInstalled ? Color.green : Color.red)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    (store.isMutagenInstalled ? Color.green : Color.red).opacity(0.12),
                                    in: Capsule()
                                )
                        }

                        if let path = store.diagnostics?.mutagenPath {
                            Text(path)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer()
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                        .fill(MiniBeamTheme.surfaceFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                                .strokeBorder(MiniBeamTheme.subtleBorder, lineWidth: 1)
                        )
                )

                // Row 2: WeChat DevTools CLI
                weChatStatusBanner
            }
        }
    }

    @ViewBuilder
    private var weChatStatusBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let diag = store.diagnostics {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: diag.weChatCLIInstalled ? "checkmark.circle.fill" : "info.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(diag.weChatCLIInstalled ? Color.green : Color.orange)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("微信开发者工具 CLI")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.primary)

                            Text(diag.weChatCLIInstalled ? "已就绪" : "未检测到（可选）")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(diag.weChatCLIInstalled ? Color.green : Color.orange)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    (diag.weChatCLIInstalled ? Color.green : Color.orange).opacity(0.12),
                                    in: Capsule()
                                )
                        }

                        Text(
                            diag.weChatCLIInstalled
                                ? "联动打开需在微信工具「设置 → 安全设置」中开启服务端口"
                                : "不影响文件同步；安装并选择路径后可支持一键拉起预览"
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    if diag.weChatCLIInstalled {
                        Button("启动工具") {
                            store.openWeChatDevToolsApp()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        Button("前往下载") {
                            store.openWeChatDownloadPage()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在检测运行环境…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                .fill(MiniBeamTheme.surfaceFill)
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                        .strokeBorder(MiniBeamTheme.subtleBorder, lineWidth: 1)
                )
        )
    }

    // MARK: - Card 2: Paths & Sync Defaults

    private var localAndWeChatConfigCard: some View {
        MiniBeamCard(padding: 15) {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitleRow(title: "路径与同步默认配置", icon: "folder.badge.gearshape")

                VStack(alignment: .leading, spacing: 5) {
                    Text("默认本地同步根目录")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        TextField("~/MiniBeam", text: defaultLocalBaseDirBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))

                        Button("选择…") {
                            Task { await pickDefaultLocalBaseDir() }
                        }
                        .controlSize(.regular)

                        Button("在 Finder 中打开") {
                            store.openLocalBaseDirectory()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }

                    Text("新建同步项目时默认存放在该可见文件夹下（如 ~/MiniBeam/my-app），方便在 Finder 与微信开发者工具中直接访问。")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }

                Divider()
                    .opacity(0.6)

                VStack(alignment: .leading, spacing: 5) {
                    Text("微信开发者工具应用或 CLI 路径")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        TextField(GlobalSettings.defaultWeChatCLIPath, text: weChatCLIPathBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))

                        Button("选择…") {
                            Task { await pickWeChatCLI() }
                        }
                        .controlSize(.regular)
                    }

                    Text("可直接选择 /Applications/wechatwebdevtools.app，保存时会自动识别包内 CLI 路径。")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }

                Divider()
                    .opacity(0.6)

                DisclosureGroup(isExpanded: $isAdvancedEngineExpanded) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            TextField("留空默认使用 MiniBeam 内置精简引擎", text: customMutagenPathBinding)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))

                            Button("选择…") {
                                Task { await pickCustomMutagenBinary() }
                            }
                            .controlSize(.regular)

                            if !customMutagenPath.isEmpty {
                                Button("恢复内置") {
                                    customMutagenPath = ""
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.regular)
                            }
                        }

                        Text("通常无需修改；仅当你需要强制使用本机通过 Homebrew 安装的特定版本 Mutagen 时指定。")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.top, 8)
                } label: {
                    Text("高级：自定义 Mutagen 可执行文件路径")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Card 3: App & Quit Behavior

    private var appBehaviorCard: some View {
        MiniBeamCard(padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitleRow(title: "窗口与退出策略", icon: "power")

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("退出 MiniBeam 时若仍有运行中的同步任务")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.primary)
                        Text("控制按 ⌘Q 或点击「退出 MiniBeam」时是否一并终止后台 Mutagen 同步会话")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 12)

                    Picker("", selection: $quitBehavior) {
                        ForEach(QuitBehavior.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }

                Divider()
                    .opacity(0.6)

                HStack(spacing: 8) {
                    Image(systemName: "menubar.rectangle")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("提示：关闭此桌面窗口（红叉或 ⌘W）只会收起控制台并隐藏 Dock 图标，MiniBeam 仍会在顶部菜单栏静默运行。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        HStack {
            Button("恢复默认设置") {
                weChatCLIPath = GlobalSettings.defaultWeChatCLIPath
                defaultLocalBaseDir = GlobalSettings.defaultLocalBaseDirectory
                customMutagenPath = ""
                quitBehavior = .ask
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)

            Spacer()

            if isDirty {
                Button("还原") {
                    loadSettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }

            Button("保存设置") {
                Task { await saveSettings() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(isSaving || !isDirty)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(MiniBeamTheme.workspaceBar(for: colorScheme))
    }

    // MARK: - Bindings

    private var weChatCLIPathBinding: Binding<String> {
        Binding(
            get: { weChatCLIPath },
            set: { weChatCLIPath = SSHInputParser.sanitizePathInput($0, previousValue: weChatCLIPath) }
        )
    }

    private var defaultLocalBaseDirBinding: Binding<String> {
        Binding(
            get: { defaultLocalBaseDir },
            set: { defaultLocalBaseDir = SSHInputParser.sanitizePathInput($0, previousValue: defaultLocalBaseDir) }
        )
    }

    private var customMutagenPathBinding: Binding<String> {
        Binding(
            get: { customMutagenPath },
            set: { customMutagenPath = SSHInputParser.sanitizePathInput($0, previousValue: customMutagenPath) }
        )
    }

    // MARK: - Actions

    private func loadSettings() {
        let s = store.config.globalSettings
        weChatCLIPath = s.weChatCLIPath
        defaultLocalBaseDir = s.defaultLocalBaseDir
        customMutagenPath = s.mutagenBinaryPath ?? ""
        quitBehavior = s.quitBehavior
        isAdvancedEngineExpanded = !(s.mutagenBinaryPath ?? "").isEmpty
    }

    private func saveSettings() async {
        isSaving = true
        defer { isSaving = false }

        let trimmedMutagen = customMutagenPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestedMutagen: String? = trimmedMutagen.isEmpty ? nil : trimmedMutagen
        if requestedMutagen != store.config.globalSettings.mutagenBinaryPath {
            let valid = await store.updateCustomMutagenPath(requestedMutagen)
            if !valid && requestedMutagen != nil {
                store.showToast("自定义 Mutagen 路径无效，已保持原设置")
                customMutagenPath = store.config.globalSettings.mutagenBinaryPath ?? ""
                return
            }
        }

        let normalizedWeChatPath = GlobalSettings.normalizeWeChatCLIPath(weChatCLIPath)
        let trimmedLocalDir = defaultLocalBaseDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLocalDir = trimmedLocalDir.isEmpty
            ? GlobalSettings.defaultLocalBaseDirectory
            : trimmedLocalDir

        var settings = store.config.globalSettings
        settings.weChatCLIPath = normalizedWeChatPath
        settings.defaultLocalBaseDir = resolvedLocalDir
        settings.quitBehavior = quitBehavior
        store.updateGlobalSettings(settings)
        weChatCLIPath = normalizedWeChatPath
        defaultLocalBaseDir = resolvedLocalDir
        store.showToast("全局设置已保存")
    }

    private func pickWeChatCLI() async {
        let chosen = await FilePanelHelper.pickPath(store: store) { panel in
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.treatsFilePackagesAsDirectories = false
            panel.prompt = "选择应用或 CLI"
            panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        }
        if let chosen {
            weChatCLIPath = GlobalSettings.normalizeWeChatCLIPath(chosen)
        }
    }

    private func pickDefaultLocalBaseDir() async {
        let currentDir = defaultLocalBaseDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosen = await FilePanelHelper.pickPath(store: store) { panel in
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = "选择目录"

            let expanded = (currentDir as NSString).expandingTildeInPath
            if !expanded.isEmpty, FileManager.default.fileExists(atPath: expanded) {
                panel.directoryURL = URL(fileURLWithPath: expanded, isDirectory: true)
            } else {
                panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            }
        }
        if let chosen {
            defaultLocalBaseDir = FilePanelHelper.abbreviatingHomeDirectory(chosen)
        }
    }

    private func pickCustomMutagenBinary() async {
        let chosen = await FilePanelHelper.pickPath(store: store) { panel in
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.prompt = "选择 mutagen 可执行文件"
            panel.directoryURL = URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true)
        }
        if let chosen {
            customMutagenPath = FilePanelHelper.abbreviatingHomeDirectory(chosen)
        }
    }
}
