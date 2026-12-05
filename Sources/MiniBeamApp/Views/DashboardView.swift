import MiniBeamCore
import SwiftUI

struct DashboardView: View {
    @Bindable var store: AppStore
    @State private var isRefreshHovered = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if store.shouldShowUpdateBanner {
                PopoverUpdateBannerView(store: store)
                Divider()
            }

            if store.projects.isEmpty {
                emptyStateView
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(store.projects) { project in
                            ProjectCardView(
                                project: project,
                                runtime: store.runtimeState(for: project.id),
                                lanIP: store.primaryLANIPv4,
                                onToggle: { store.toggleProject(project) },
                                onOpenWeChat: { store.openInWeChat(project) },
                                onFlush: { store.flushProject(project) },
                                onOpenFolder: { store.openLocalFolder(project) },
                                onConfigureInWorkspace: { store.openProjectInWorkspace(project.id) },
                                onRetry: { store.startProject(project) },
                                onDiagnoseInWorkspace: { store.openProjectInWorkspace(project.id) },
                                onOpenTunnel: { rule in store.openTunnel(rule) },
                                onOpenTunnelBrowser: { rule in store.openTunnelInBrowser(rule) },
                                onCopyTunnelLocal: { rule, includeScheme in
                                    store.copyTunnelLocalAddress(rule, includeScheme: includeScheme)
                                },
                                onCopyTunnelLAN: { rule in store.copyTunnelLANAddress(rule) },
                                onToggleTunnel: { rule in
                                    store.toggleTunnelRule(projectID: project.id, ruleID: rule.id)
                                },
                                onRetryTunnel: { rule in
                                    store.retryTunnelRule(project: project, ruleID: rule.id)
                                }
                            )
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: 410)
            }

            Divider()
            footerBar
        }
    }

    // MARK: - Top Header

    private var headerBar: some View {
        HStack(spacing: 9) {
            AppBrandIcon(size: 24)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text("MiniBeam")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)

                    Text("v\(store.currentAppVersion)")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.tertiary)
                }

                HStack(spacing: 5) {
                    ZStack {
                        if store.globalStatus == .watching || store.globalStatus == .syncing {
                            Circle()
                                .fill(globalStatusColor(store.globalStatus).opacity(0.24))
                                .frame(width: 9, height: 9)
                        }
                        Circle()
                            .fill(globalStatusColor(store.globalStatus))
                            .frame(width: 5.5, height: 5.5)
                    }
                    .frame(width: 9, height: 9)

                    Text(headerSubtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                Button {
                    FloatingTooltipController.shared.hideImmediately()
                    store.openWorkspace(section: .projects)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("控制台")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .focusEffectDisabled()
                .instantTooltip("打开桌面控制台窗口", preferredEdge: .bottom)

                HoverIconButton(
                    systemName: "plus",
                    help: "新建同步项目",
                    tint: .accentColor,
                    size: 12.5,
                    frameSize: 25,
                    tooltipEdge: .bottom
                ) {
                    store.openNewProjectInWorkspace()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var headerSubtitle: String {
        store.operationalStatusSummary
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            AppBrandIcon(size: 40)

            VStack(spacing: 4) {
                Text("暂无同步项目")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("打开桌面控制台配置远程服务器与小程序编译产物目录")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }

            Button {
                store.openNewProjectInWorkspace()
            } label: {
                Label("打开控制台新建项目", systemImage: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 28)
    }

    // MARK: - Bottom Bar

    private var footerBar: some View {
        HStack(spacing: 6) {
            Button {
                FloatingTooltipController.shared.hideImmediately()
                store.refreshNow()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .medium))
                    Text("刷新")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(isRefreshHovered ? .primary : .secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isRefreshHovered ? Color.primary.opacity(0.07) : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isRefreshHovered = hovering
                }
            }
            .instantTooltip("立即刷新同步状态")

            if store.activeProjectCount > 0 {
                Button("全部暂停") {
                    FloatingTooltipController.shared.hideImmediately()
                    store.stopAllActiveProjects()
                }
                .buttonStyle(.borderless)
                .focusEffectDisabled()
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .instantTooltip("暂停所有运行中的同步项目")
            }

            Spacer()

            HStack(spacing: 2) {
                HoverIconButton(
                    systemName: "terminal",
                    help: "查看运行日志",
                    tint: store.warningOrErrorLogCount > 0 ? .orange : .secondary,
                    size: 11.5,
                    frameSize: 24
                ) {
                    store.openLogsInWorkspace()
                }

                HoverIconButton(
                    systemName: "gearshape",
                    help: store.hasVisibleUpdateBadge ? "全局设置（有可用更新）" : "全局设置与环境自检",
                    tint: store.hasVisibleUpdateBadge ? .accentColor : .secondary,
                    size: 12,
                    frameSize: 24
                ) {
                    store.openSettingsInWorkspace()
                }

                HoverIconButton(
                    systemName: "power",
                    help: "退出 MiniBeam",
                    size: 11.5,
                    frameSize: 24
                ) {
                    store.requestQuit()
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }
}

private struct PopoverUpdateBannerView: View {
    @Bindable var store: AppStore

    var body: some View {
        Group {
            switch store.updateState {
            case .available(let release):
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 13.5))
                        .foregroundStyle(Color.accentColor)

                    Button {
                        FloatingTooltipController.shared.hideImmediately()
                        store.openSettingsInWorkspace()
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text("新版本 \(release.displayVersion)")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.primary)

                                Text("Update")
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                            }
                            Text("点击查看更新说明或一键替换升级")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()

                    Spacer(minLength: 4)

                    Button(release.canInstallInApp ? "升级" : "下载") {
                        FloatingTooltipController.shared.hideImmediately()
                        store.startInAppUpdate(for: release, autoInstallWhenReady: true)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        FloatingTooltipController.shared.hideImmediately()
                        store.skipUpdateVersion(release.versionString)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .instantTooltip("忽略此版本提醒", preferredEdge: .bottom)
                }

            case .downloading(let release, let received, let expected):
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.75)
                            .frame(width: 12, height: 12)

                        Text("正在下载 \(release.displayVersion)…")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary)

                        Spacer()

                        Text(UpdateProgressFormatter.shortProgressText(received: received, expected: expected))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)

                        Button("取消") {
                            store.cancelUpdateDownload()
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    }

                    if let expected, expected > 0 {
                        ProgressView(value: min(Double(received), Double(expected)), total: Double(expected))
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                    }
                }

            case .verifying(let release):
                busyStatusRow(title: "正在校验 \(release.displayVersion) 完整性…")

            case .extracting(let release):
                busyStatusRow(title: "正在解压并验证 \(release.displayVersion)…")

            case .installing(let release):
                busyStatusRow(title: "正在重启以完成 \(release.displayVersion) 升级…")

            case .readyToInstall(let prepared):
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.green)

                    Text("\(prepared.release.displayVersion) 已就绪，重启即可生效")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer()

                    Button("立即重启") {
                        store.installPreparedUpdateAndRelaunch()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

            case .idle, .checking, .upToDate, .failed:
                EmptyView()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8.5)
        .background(Color.accentColor.opacity(0.07))
    }

    private func busyStatusRow(title: String) -> some View {
        HStack(spacing: 7) {
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.75)
                .frame(width: 12, height: 12)

            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer()
        }
    }
}
