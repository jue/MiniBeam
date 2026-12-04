import MiniBeamCore
import SwiftUI

struct WorkspaceProjectsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: AppStore
    @State private var searchText: String = ""
    @State private var pendingSelectionAfterDiscard: ProjectWorkspaceSelection? = nil
    @State private var showDiscardAlert: Bool = false
    @State private var projectPendingDelete: SyncProject? = nil

    private var filteredProjects: [SyncProject] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.projects }
        return store.projects.filter { project in
            project.name.localizedCaseInsensitiveContains(query)
                || project.remote.host.localizedCaseInsensitiveContains(query)
                || project.remote.distPath.localizedCaseInsensitiveContains(query)
                || project.local.previewPath.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            projectListColumn
            Divider()
            detailPane
        }
        .confirmationDialog(
            "放弃当前未保存的配置更改？",
            isPresented: $showDiscardAlert,
            titleVisibility: .visible
        ) {
            Button("放弃修改并切换", role: .destructive) {
                if let target = pendingSelectionAfterDiscard {
                    applySelectionImmediately(target)
                }
                pendingSelectionAfterDiscard = nil
            }
            Button("继续编辑", role: .cancel) {
                pendingSelectionAfterDiscard = nil
            }
        } message: {
            Text("当前项目的表单中存在尚未保存的修改，切换后这些未保存内容将丢失。")
        }
        .confirmationDialog(
            "确认删除「\(projectPendingDelete?.name ?? "")」？",
            isPresented: Binding(
                get: { projectPendingDelete != nil },
                set: { if !$0 { projectPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除并清理同步任务", role: .destructive) {
                if let target = projectPendingDelete {
                    store.deleteProject(id: target.id)
                }
                projectPendingDelete = nil
            }
            Button("取消", role: .cancel) {
                projectPendingDelete = nil
            }
        } message: {
            Text("这将停止该项目的同步任务并清除已保存的登录凭据，但不会删除你本地目录中已同步的文件。")
        }
    }

    // MARK: - Left Column: Project Master List

    private var projectListColumn: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Text("同步项目")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)

                Spacer()

                Button {
                    requestSelection(.createNew)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text("新建")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("新建同步项目 (⌘N)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if store.projects.count >= 2 || !searchText.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    TextField("筛选项目或主机…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))

                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(MiniBeamTheme.surfaceFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(MiniBeamTheme.subtleBorder, lineWidth: 1)
                        )
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }

            Divider()

            ScrollView {
                LazyVStack(spacing: 5) {
                    if store.projectSelection == .createNew {
                        draftCreatingRow
                    }

                    if store.projects.isEmpty {
                        if store.projectSelection != .createNew {
                            VStack(spacing: 8) {
                                Image(systemName: "tray")
                                    .font(.system(size: 22))
                                    .foregroundStyle(.tertiary)
                                Text("暂无同步项目")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 42)
                        }
                    } else if filteredProjects.isEmpty {
                        VStack(spacing: 6) {
                            Text("未找到匹配项目")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                    } else {
                        ForEach(filteredProjects) { project in
                            WorkspaceProjectListRow(
                                project: project,
                                runtime: store.runtimeState(for: project.id),
                                isSelected: store.projectSelection == .project(project.id),
                                onSelect: {
                                    requestSelection(.project(project.id))
                                },
                                onToggle: {
                                    store.toggleProject(project)
                                }
                            )
                        }
                    }
                }
                .padding(10)
            }

            Divider()

            // List Footer
            HStack(spacing: 6) {
                Text(listFooterSummary)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if store.activeProjectCount > 0 {
                    Button("全部暂停") {
                        store.stopAllActiveProjects()
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .help("暂停所有正在运行的同步会话")
                }

                HoverIconButton(
                    systemName: "arrow.clockwise",
                    help: "立即刷新同步状态 (⌘R)",
                    size: 11,
                    frameSize: 24
                ) {
                    store.refreshNow()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 242)
        .background(MiniBeamTheme.workspaceListColumn(for: colorScheme))
    }

    private var draftCreatingRow: some View {
        let draftTitle = store.activeFormDraft?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let displayTitle = draftTitle.isEmpty ? "新建同步项目" : draftTitle

        return HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 2) {
                Text(displayTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text("正在配置新项目…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.accentColor)
            }

            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.accentColor.opacity(0.13))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)
                )
        )
    }

    private var listFooterSummary: String {
        let total = store.projects.count
        let active = store.activeProjectCount
        if total == 0 { return "暂无项目" }
        if active > 0 { return "\(total) 个项目 · \(active) 运行中" }
        return "共 \(total) 个项目"
    }

    // MARK: - Right Column: Detail & Form Canvas

    @ViewBuilder
    private var detailPane: some View {
        switch store.projectSelection {
        case .createNew:
            ProjectFormView(store: store, mode: .create)

        case .project(let id):
            if let project = store.project(for: id) {
                existingProjectDetail(project)
            } else {
                emptyWorkspacePlaceholder
            }

        case nil:
            emptyWorkspacePlaceholder
        }
    }

    private func existingProjectDetail(_ project: SyncProject) -> some View {
        let runtime = store.runtimeState(for: project.id)
        let accent = frameworkAccentColor(project.framework)

        return VStack(spacing: 0) {
            // Sticky Project Operational Header
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    Text(project.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(project.framework.displayName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(accent.opacity(0.12), in: Capsule())

                    SyncStatusBadge(phase: runtime.phase)

                    if let detail = runtime.phase.detailLabel, !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.blue)
                            .lineLimit(1)
                    } else if let syncedAt = runtime.lastSyncedAt {
                        Text(relativeSyncTimeText(from: syncedAt))
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 8) {
                        Button {
                            store.openInWeChat(project)
                        } label: {
                            HStack(spacing: 5) {
                                if runtime.isOpeningDevTools {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .scaleEffect(0.75)
                                        .frame(width: 11, height: 11)
                                } else {
                                    Image(systemName: "play.rectangle.fill")
                                        .font(.system(size: 11))
                                }
                                Text("打开微信工具")
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .disabled(runtime.isOpeningDevTools)

                        Button {
                            store.flushProject(project)
                        } label: {
                            HStack(spacing: 4) {
                                if runtime.isFlushing {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .scaleEffect(0.75)
                                        .frame(width: 11, height: 11)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.system(size: 11))
                                }
                                Text("立即同步")
                                    .font(.system(size: 12))
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .disabled(!runtime.phase.isActive || runtime.isFlushing)

                        Button {
                            store.toggleProject(project)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: runtime.phase.isActive ? "pause.fill" : "play.fill")
                                    .font(.system(size: 10.5))
                                Text(runtime.phase.isActive ? "暂停同步" : "启动同步")
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(runtime.phase.isActive ? .secondary : .accentColor)
                        .controlSize(.regular)
                        .disabled(isTransitioning(runtime.phase))

                        HoverIconButton(
                            systemName: "trash",
                            help: "删除此项目",
                            tint: .red.opacity(0.85),
                            size: 12.5,
                            frameSize: 28
                        ) {
                            projectPendingDelete = project
                        }
                    }
                }

                // Endpoint Mapping Strip
                endpointMappingStrip(project)

                if case .error(let err) = runtime.phase {
                    errorDetailBanner(err, project: project)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(MiniBeamTheme.workspaceBar(for: colorScheme))

            Divider()

            // Editable Configuration Canvas
            ProjectFormView(store: store, mode: .edit(project.id))
        }
    }

    private func endpointMappingStrip(_ project: SyncProject) -> some View {
        HStack(spacing: 10) {
            // Remote endpoint pill
            HStack(spacing: 6) {
                Image(systemName: "server.rack")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)

                Text(project.remote.displayEndpoint)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(project.remote.displayEndpoint)

                HoverIconButton(
                    systemName: "doc.on.doc",
                    help: "复制远程地址",
                    size: 10,
                    frameSize: 20
                ) {
                    store.copyRemoteEndpoint(for: project)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(MiniBeamTheme.surfaceFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(MiniBeamTheme.subtleBorder, lineWidth: 1)
                    )
            )

            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)

            // Local preview directory pill
            HStack(spacing: 6) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.accentColor.opacity(0.85))

                Button {
                    store.openLocalFolder(project)
                } label: {
                    Text(project.local.previewPath)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.85))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .help("点击在 Finder 中打开 \(project.local.previewPath)")

                Spacer(minLength: 2)

                HoverIconButton(
                    systemName: "arrow.up.forward.app",
                    help: "在 Finder 中打开本地目录",
                    size: 10,
                    frameSize: 20
                ) {
                    store.openLocalFolder(project)
                }

                HoverIconButton(
                    systemName: "doc.on.doc",
                    help: "复制本地目录路径",
                    size: 10,
                    frameSize: 20
                ) {
                    store.copyLocalPath(for: project)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(MiniBeamTheme.surfaceFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(MiniBeamTheme.subtleBorder, lineWidth: 1)
                    )
            )
        }
    }

    private func errorDetailBanner(_ err: MiniBeamError, project: SyncProject) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.red)

            VStack(alignment: .leading, spacing: 2) {
                Text(err.errorDescription ?? "同步异常")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.red)

                if let suggestion = err.recoverySuggestion, !suggestion.isEmpty {
                    Text(suggestion)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            Button("查看日志") {
                store.openLogsInWorkspace(warningsOnly: false)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("重试同步") {
                store.startProject(project)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.small)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.red.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.red.opacity(0.24), lineWidth: 1)
                )
        )
    }

    private var emptyWorkspacePlaceholder: some View {
        VStack(spacing: 18) {
            AppBrandIcon(size: 56)

            VStack(spacing: 6) {
                Text("开始同步你的远程小程序")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("将远程 Linux 开发机上的编译产物实时单向镜像到本地 ~/MiniBeam，\n一键在微信开发者工具中预览，切出窗口复制配置也不会中断。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }

            HStack(spacing: 8) {
                stepBadge(icon: "server.rack", title: "连接远程目录")
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                stepBadge(icon: "arrow.triangle.2.circlepath", title: "镜像 ~/MiniBeam")
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                stepBadge(icon: "play.rectangle.fill", title: "微信工具预览")
            }

            Button {
                store.beginCreateProjectInWorkspace()
            } label: {
                Label("新建同步项目", systemImage: "plus")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private func stepBadge(icon: String, title: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(
            Capsule()
                .fill(MiniBeamTheme.surfaceFill)
                .overlay(
                    Capsule()
                        .strokeBorder(MiniBeamTheme.subtleBorder, lineWidth: 1)
                )
        )
    }

    // MARK: - Selection & Dirty Guard

    private func requestSelection(_ target: ProjectWorkspaceSelection) {
        guard target != store.projectSelection else { return }
        if store.isFormDirty {
            pendingSelectionAfterDiscard = target
            showDiscardAlert = true
        } else {
            applySelectionImmediately(target)
        }
    }

    private func applySelectionImmediately(_ target: ProjectWorkspaceSelection) {
        switch target {
        case .createNew:
            store.beginCreateProjectInWorkspace()
        case .project(let id):
            store.selectWorkspaceProject(id)
        }
    }

    private func isTransitioning(_ phase: SyncPhase) -> Bool {
        switch phase {
        case .prechecking, .starting, .stopping:
            return true
        default:
            return false
        }
    }
}

private struct WorkspaceProjectListRow: View {
    let project: SyncProject
    let runtime: ProjectRuntimeState
    let isSelected: Bool
    let onSelect: () -> Void
    let onToggle: () -> Void

    @State private var isHovered = false

    private var isTransitioning: Bool {
        switch runtime.phase {
        case .prechecking, .starting, .stopping:
            return true
        default:
            return false
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            Button(action: onSelect) {
                HStack(spacing: 9) {
                    statusDot

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 5) {
                            Text(project.name)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Text(project.framework.displayName)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(frameworkAccentColor(project.framework))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    frameworkAccentColor(project.framework).opacity(0.12),
                                    in: Capsule()
                                )
                        }

                        Text(project.remote.effectiveUserHost)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()

            Toggle("", isOn: Binding(
                get: { runtime.phase.isActive },
                set: { _ in onToggle() }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .focusEffectDisabled()
            .disabled(isTransitioning)
            .help(runtime.phase.isActive ? "暂停同步" : "启动同步")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(rowBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor.opacity(0.28) : Color.clear,
                            lineWidth: 1
                        )
                )
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }

    @ViewBuilder
    private var statusDot: some View {
        if runtime.phase.isSyncingLike {
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.62)
                .frame(width: 10, height: 10)
        } else {
            Circle()
                .fill(syncPhaseColor(runtime.phase))
                .frame(width: 7, height: 7)
                .frame(width: 10, height: 10)
        }
    }

    private var rowBackground: Color {
        if isSelected {
            return Color.accentColor.opacity(0.13)
        }
        if isHovered {
            return Color.primary.opacity(0.05)
        }
        return .clear
    }
}
