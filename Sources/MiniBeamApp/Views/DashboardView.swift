import MiniBeamCore
import SwiftUI

struct DashboardView: View {
    @Bindable var store: AppStore
    @State private var isRefreshHovered = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if store.projects.isEmpty {
                emptyStateView
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.projects) { project in
                            ProjectCardView(
                                project: project,
                                runtime: store.runtimeState(for: project.id),
                                onToggle: { store.toggleProject(project) },
                                onOpenWeChat: { store.openInWeChat(project) },
                                onFlush: { store.flushProject(project) },
                                onOpenFolder: { store.openLocalFolder(project) },
                                onCopyLocalPath: { store.copyLocalPath(for: project) },
                                onEdit: { store.openProjectForm(.edit(project.id)) },
                                onRetry: { store.startProject(project) },
                                onOpenLogs: { store.openLogs() }
                            )
                        }
                    }
                    .padding(12)
                }
                .frame(maxHeight: 470)
            }

            Divider()
            footerBar
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            AppBrandIcon(size: 26)

            VStack(alignment: .leading, spacing: 1.5) {
                Text("MiniBeam")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)

                HStack(spacing: 5) {
                    ZStack {
                        if store.globalStatus == .watching || store.globalStatus == .syncing {
                            Circle()
                                .fill(statusColor(store.globalStatus).opacity(0.24))
                                .frame(width: 10, height: 10)
                        }
                        Circle()
                            .fill(statusColor(store.globalStatus))
                            .frame(width: 6, height: 6)
                    }
                    .frame(width: 10, height: 10)

                    Text(headerSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 2) {
                HoverIconButton(
                    systemName: "plus",
                    help: "新建同步项目",
                    tint: .accentColor,
                    size: 13
                ) {
                    store.openProjectForm(.create)
                }

                HoverIconButton(
                    systemName: "terminal",
                    help: "查看运行日志",
                    size: 12
                ) {
                    store.openLogs()
                }

                HoverIconButton(
                    systemName: "gearshape",
                    help: "设置",
                    size: 12.5
                ) {
                    store.openSettings(returnTo: .dashboard)
                }

                HoverIconButton(
                    systemName: "power",
                    help: "退出 MiniBeam",
                    size: 12
                ) {
                    store.requestQuit()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var headerSubtitle: String {
        if store.activeProjectCount > 0 {
            return "\(store.globalStatus.displayTitle) · \(store.activeProjectCount) 个运行中"
        }
        return store.globalStatus.displayTitle
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            AppBrandIcon(size: 46)

            VStack(spacing: 5) {
                Text("开始同步你的远程小程序")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("将远程开发机上的编译产物实时镜像到本地可见目录 ~/MiniBeam，一键在微信开发者工具中预览。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.horizontal, 18)
            }

            HStack(spacing: 6) {
                stepChip(icon: "server.rack", title: "连接远程目录")
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.quaternary)
                stepChip(icon: "arrow.triangle.2.circlepath", title: "镜像 ~/MiniBeam")
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.quaternary)
                stepChip(icon: "play.rectangle.fill", title: "微信预览")
            }
            .padding(.top, 2)

            Button {
                store.openProjectForm(.create)
            } label: {
                Label("新建同步项目", systemImage: "plus")
                    .font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 34)
    }

    private func stepChip(icon: String, title: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(
            Capsule()
                .fill(MiniBeamTheme.surfaceFill)
                .overlay(
                    Capsule()
                        .strokeBorder(MiniBeamTheme.subtleBorder, lineWidth: 1)
                )
        )
    }

    private var footerBar: some View {
        HStack {
            Text(footerSummary)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                store.refreshNow()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .medium))
                    Text("刷新")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(isRefreshHovered ? .primary : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isRefreshHovered ? Color.primary.opacity(0.07) : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isRefreshHovered = hovering
                }
            }
            .help("立即刷新同步状态")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var footerSummary: String {
        let total = store.projects.count
        let active = store.activeProjectCount
        if total == 0 {
            return "暂无项目"
        }
        if active > 0 {
            return "共 \(total) 个项目 · \(active) 个运行中"
        }
        return "共 \(total) 个项目"
    }

    private func statusColor(_ status: GlobalMenuBarStatus) -> Color {
        switch status {
        case .idle: return .secondary.opacity(0.55)
        case .watching: return .green
        case .syncing: return .blue
        case .error: return .red
        }
    }
}
