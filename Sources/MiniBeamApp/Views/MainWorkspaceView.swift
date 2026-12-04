import MiniBeamCore
import SwiftUI

struct MainWorkspaceView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: AppStore

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
                sidebar
                Divider()
                detailContent
            }
            .ignoresSafeArea(.container, edges: .top)
            .frame(minWidth: 800, minHeight: 540)

            if let toast = store.toastMessage {
                ToastPillView(message: toast)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 18)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: store.toastMessage)
    }

    // MARK: - Left Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Sits directly beneath the 28pt macOS traffic light buttons
            brandHeader
                .padding(.horizontal, 14)
                .padding(.top, 36)
                .padding(.bottom, 14)

            VStack(spacing: 4) {
                ForEach(WorkspaceSection.allCases) { section in
                    SidebarNavRow(
                        section: section,
                        isSelected: store.workspaceSection == section,
                        badgeText: badgeText(for: section),
                        badgeTint: badgeTint(for: section)
                    ) {
                        selectSection(section)
                    }
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 16)

            if store.shouldShowUpdateBanner, let release = store.availableUpdateRelease {
                sidebarUpdateBanner(release: release)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 2)
            }

            environmentSummaryFooter
                .padding(10)
        }
        .frame(width: 192)
        .frame(maxHeight: .infinity)
        .background(
            VisualEffectSurface(material: .sidebar, blendingMode: .behindWindow)
        )
    }

    private var brandHeader: some View {
        HStack(spacing: 10) {
            AppBrandIcon(size: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text("MiniBeam")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)

                    Text("v\(store.currentAppVersion)")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.tertiary)
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(globalStatusColor(store.globalStatus))
                        .frame(width: 6, height: 6)

                    Text(statusSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var statusSubtitle: String {
        if store.activeProjectCount > 0 {
            return "\(store.globalStatus.displayTitle) · \(store.activeProjectCount)"
        }
        return store.globalStatus.displayTitle
    }

    private func sidebarUpdateBanner(release: AppReleaseInfo) -> some View {
        Button {
            selectSection(.settings)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.accentColor)

                    Text("新版本 \(release.displayVersion)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }

                Text(sidebarUpdateSubtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.accentColor.opacity(0.09))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help("查看更新日志并一键升级 MiniBeam")
    }

    private var sidebarUpdateSubtitle: String {
        switch store.updateState {
        case .downloading(_, let received, let expected):
            return "正在下载 \(UpdateProgressFormatter.shortProgressText(received: received, expected: expected))…"
        case .verifying:
            return "正在校验更新包完整性…"
        case .extracting:
            return "正在准备替换安装…"
        case .readyToInstall:
            return "下载完成，点击立即重启生效"
        case .installing:
            return "正在重启完成升级…"
        default:
            return "点击查看说明并一键升级"
        }
    }

    private var environmentSummaryFooter: some View {
        Button {
            selectSection(.settings)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: store.isMutagenInstalled ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(store.isMutagenInstalled ? Color.green : Color.orange)

                    Text("运行环境")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(store.isMutagenInstalled ? Color.green : Color.red)
                            .frame(width: 5, height: 5)
                        Text(store.isMutagenInstalled ? "同步引擎已就绪" : "同步引擎不可用")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 5) {
                        let weChatReady = store.diagnostics?.weChatCLIInstalled == true
                        Circle()
                            .fill(weChatReady ? Color.green : Color.orange.opacity(0.8))
                            .frame(width: 5, height: 5)
                        Text(weChatReady ? "微信开发者工具已就绪" : "微信 CLI 未配置（可选）")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(MiniBeamTheme.subtleBorder, lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help("查看环境诊断与全局设置")
    }

    // MARK: - Right Content

    private var detailContent: some View {
        Group {
            switch store.workspaceSection {
            case .projects:
                WorkspaceProjectsView(store: store)
            case .logs:
                LogDrawerView(store: store)
            case .settings:
                SettingsView(store: store)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MiniBeamTheme.workspaceCanvas(for: colorScheme))
    }

    // MARK: - Helpers

    private func selectSection(_ section: WorkspaceSection) {
        if section == .logs {
            Task { await store.refreshLogs() }
        } else if section == .settings {
            Task { await store.runDiagnostics() }
        }
        store.workspaceSection = section
    }

    private func badgeText(for section: WorkspaceSection) -> String? {
        switch section {
        case .projects:
            let total = store.projects.count
            return total > 0 ? "\(total)" : nil
        case .logs:
            let errCount = store.warningOrErrorLogCount
            return errCount > 0 ? "\(errCount)" : nil
        case .settings:
            return store.hasVisibleUpdateBadge ? "Update" : nil
        }
    }

    private func badgeTint(for section: WorkspaceSection) -> Color {
        switch section {
        case .projects:
            if store.errorProjectCount > 0 { return .red }
            if store.activeProjectCount > 0 { return .green }
            return .secondary
        case .logs:
            return .orange
        case .settings:
            return store.hasVisibleUpdateBadge ? .accentColor : .secondary
        }
    }
}

private struct SidebarNavRow: View {
    let section: WorkspaceSection
    let isSelected: Bool
    let badgeText: String?
    let badgeTint: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: section.icon)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .frame(width: 18, alignment: .center)

                Text(section.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)

                Spacer(minLength: 4)

                if let badgeText {
                    Text(badgeText)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(badgeTint == .secondary ? .secondary : badgeTint)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(
                                    badgeTint == .secondary
                                        ? Color.primary.opacity(0.08)
                                        : badgeTint.opacity(0.14)
                                )
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(backgroundColor)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }

    private var backgroundColor: Color {
        if isSelected {
            return Color.accentColor.opacity(0.14)
        }
        if isHovered {
            return Color.primary.opacity(0.05)
        }
        return .clear
    }
}
