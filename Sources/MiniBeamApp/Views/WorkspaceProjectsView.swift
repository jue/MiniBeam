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
                || project.portForwards.contains { rule in
                    String(rule.localPort).contains(query)
                        || String(rule.remotePort).contains(query)
                        || rule.label.localizedCaseInsensitiveContains(query)
                }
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
            Button("删除并清理后台会话", role: .destructive) {
                if let target = projectPendingDelete {
                    store.deleteProject(id: target.id)
                }
                projectPendingDelete = nil
            }
            Button("取消", role: .cancel) {
                projectPendingDelete = nil
            }
        } message: {
            Text("这将停止该项目的同步任务与端口隧道并清除已保存的登录凭据，但不会删除你本地目录中已同步的文件。")
        }
    }

    // MARK: - Left Column: Project Master List

    private var projectListColumn: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Text("同步与隧道")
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
                .help("新建同步或端口隧道项目 (⌘N)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if store.projects.count >= 2 || !searchText.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    TextField("筛选项目、主机或端口…", text: $searchText)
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
                                Text("暂无项目")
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
                    .help("暂停所有正在运行的同步与端口隧道")
                }

                HoverIconButton(
                    systemName: "arrow.clockwise",
                    help: "立即刷新状态 (⌘R)",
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
        let displayTitle = draftTitle.isEmpty ? "新建项目" : draftTitle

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
        let effectivePhase = runtime.effectiveDisplayPhase(for: project.framework)
        let isActive = runtime.hasAnyActiveSession
        let accent = frameworkAccentColor(project.framework)

        return VStack(spacing: 0) {
            // Sticky Project Operational Header
            VStack(alignment: .leading, spacing: 10) {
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

                    SyncStatusBadge(
                        phase: effectivePhase,
                        isPortOnly: !project.requiresFileSync
                    )

                    if let detail = effectivePhase.detailLabel, !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.blue)
                            .lineLimit(1)
                    } else if project.requiresFileSync, let syncedAt = runtime.lastSyncedAt {
                        Text(relativeSyncTimeText(from: syncedAt))
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 8) {
                        if project.requiresFileSync {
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
                        } else if let primaryRule = project.enabledPortForwards.first, primaryRule.looksLikeHTTPPort {
                            Button {
                                store.openTunnelInBrowser(primaryRule)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "safari")
                                        .font(.system(size: 11))
                                    Text("打开 localhost:\(String(primaryRule.localPort))")
                                        .font(.system(size: 12, weight: .medium))
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                        }

                        Button {
                            store.toggleProject(project)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: isActive ? "pause.fill" : "play.fill")
                                    .font(.system(size: 10.5))
                                Text(primaryToggleTitle(project: project, isActive: isActive))
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(isActive ? .secondary : .accentColor)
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
                endpointMappingStrip(project, runtime: runtime)

                // Port Forwarding Quick Bar
                if !project.portForwards.isEmpty {
                    portTunnelsStrip(project, runtime: runtime)
                }

                if case .error(let err) = runtime.phase {
                    errorDetailBanner(err, retryTitle: project.requiresFileSync ? "重试同步" : "重试启动") {
                        store.startProject(project)
                    }
                }

                ForEach(project.portForwards) { rule in
                    if case .error(let tunnelErr) = runtime.tunnelState(for: rule.id).phase {
                        errorDetailBanner(tunnelErr, retryTitle: "重试端口 :\(String(rule.localPort))") {
                            store.retryTunnelRule(project: project, ruleID: rule.id)
                        }
                    }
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

    private func primaryToggleTitle(project: SyncProject, isActive: Bool) -> String {
        if project.requiresFileSync {
            return isActive ? "暂停同步" : "启动同步"
        }
        return isActive ? "停止隧道" : "启动隧道"
    }

    private func endpointMappingStrip(_ project: SyncProject, runtime: ProjectRuntimeState) -> some View {
        HStack(spacing: 10) {
            // Remote endpoint pill
            HStack(spacing: 6) {
                Image(systemName: "server.rack")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)

                Text(project.requiresFileSync ? project.remote.displayEndpoint : project.remote.sshDisplayEndpoint)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(project.remote.displayEndpoint)

                Spacer(minLength: 2)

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

            if project.requiresFileSync {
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
            } else {
                // Pure port tunnel summary pill
                HStack(spacing: 6) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.teal)

                    Text("本机 localhost 端口映射（已启用 \(project.enabledPortForwards.count)/\(project.portForwards.count) 条 · 已连通 \(runtime.forwardingTunnelCount) 条）")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.primary.opacity(0.85))
                        .lineLimit(1)

                    Spacer(minLength: 2)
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
    }

    private func portTunnelsStrip(_ project: SyncProject, runtime: ProjectRuntimeState) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(project.portForwards) { rule in
                    WorkspaceTunnelChip(
                        rule: rule,
                        tunnelState: runtime.tunnelState(for: rule.id),
                        lanIP: store.primaryLANIPv4,
                        onOpen: { store.openTunnel(rule) },
                        onOpenBrowser: { store.openTunnelInBrowser(rule) },
                        onCopyLocal: { store.copyTunnelLocalAddress(rule) },
                        onCopyLAN: { store.copyTunnelLANAddress(rule) },
                        onToggleEnabled: {
                            store.toggleTunnelRule(projectID: project.id, ruleID: rule.id)
                        }
                    )
                }
            }
            .padding(.vertical, 1)
        }
    }

    private func errorDetailBanner(
        _ err: MiniBeamError,
        retryTitle: String,
        retryAction: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.red)

            VStack(alignment: .leading, spacing: 2) {
                Text(err.errorDescription ?? "运行异常")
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

            Button(retryTitle, action: retryAction)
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
                Text("开始同步远程小程序或打通本地端口隧道")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("支持将远程 Linux 开发机上的编译产物单向镜像到本地 ~/MiniBeam，\n同时将远端 API / H5 端口映射到本机 localhost:端口 直连访问。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }

            HStack(spacing: 8) {
                stepBadge(icon: "server.rack", title: "连接远程主机")
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                stepBadge(icon: "arrow.triangle.2.circlepath", title: "镜像产物 / 映射端口")
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                stepBadge(icon: "play.rectangle.fill", title: "微信与浏览器预览")
            }

            Button {
                store.beginCreateProjectInWorkspace()
            } label: {
                Label("新建项目", systemImage: "plus")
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

private struct WorkspaceTunnelChip: View {
    let rule: PortForwardRule
    let tunnelState: TunnelRuntimeState
    let lanIP: String?
    let onOpen: () -> Void
    let onOpenBrowser: () -> Void
    let onCopyLocal: () -> Void
    let onCopyLAN: () -> Void
    let onToggleEnabled: () -> Void

    private var statusColor: Color {
        guard rule.enabled else { return .secondary.opacity(0.45) }
        return tunnelPhaseColor(tunnelState.phase)
    }

    var body: some View {
        HStack(spacing: 7) {
            if rule.enabled && tunnelState.phase.isTransitioning {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.6)
                    .frame(width: 9, height: 9)
            } else {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
            }

            if !rule.trimmedLabel.isEmpty {
                Text(rule.trimmedLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(rule.enabled ? .primary : .secondary)
            }

            Button(action: onOpen) {
                Text(rule.mappingSummary)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(rule.enabled ? Color.primary.opacity(0.88) : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(
                rule.looksLikeHTTPPort
                    ? "点击在浏览器打开 http://localhost:\(String(rule.localPort))"
                    : "点击复制 127.0.0.1:\(String(rule.localPort))"
            )

            if rule.allowsLANAccess {
                Text("LAN")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.teal)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1)
                    .background(Color.teal.opacity(0.13), in: Capsule())
            }

            if tunnelState.openConnections > 0 {
                Text("\(tunnelState.openConnections) 连接")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.green)
            }

            HStack(spacing: 2) {
                if rule.looksLikeHTTPPort {
                    HoverIconButton(
                        systemName: "safari",
                        help: "在浏览器打开 http://localhost:\(String(rule.localPort))",
                        size: 10.5,
                        frameSize: 20,
                        action: onOpenBrowser
                    )
                }

                HoverIconButton(
                    systemName: "doc.on.doc",
                    help: "复制 \(rule.localAccessString)",
                    size: 10,
                    frameSize: 20,
                    action: onCopyLocal
                )

                if rule.allowsLANAccess {
                    HoverIconButton(
                        systemName: "wifi",
                        help: lanIP.map { "复制局域网真机访问地址 \(rule.lanAccessString(lanIP: $0))" }
                            ?? "复制局域网访问地址",
                        tint: .teal,
                        size: 10,
                        frameSize: 20,
                        action: onCopyLAN
                    )
                }
            }

            Toggle("", isOn: Binding(
                get: { rule.enabled },
                set: { _ in onToggleEnabled() }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .focusEffectDisabled()
            .help(rule.enabled ? "停用此端口隧道" : "启用此端口隧道")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(MiniBeamTheme.surfaceFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(chipBorderColor, lineWidth: 1)
                )
        )
    }

    private var chipBorderColor: Color {
        if case .error = tunnelState.phase {
            return Color.red.opacity(0.3)
        }
        if tunnelState.phase == .forwarding {
            return Color.green.opacity(0.24)
        }
        return MiniBeamTheme.subtleBorder
    }
}

private struct WorkspaceProjectListRow: View {
    let project: SyncProject
    let runtime: ProjectRuntimeState
    let isSelected: Bool
    let onSelect: () -> Void
    let onToggle: () -> Void

    @State private var isHovered = false

    private var effectivePhase: SyncPhase {
        runtime.effectiveDisplayPhase(for: project.framework)
    }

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

                        HStack(spacing: 4) {
                            Text(project.remote.effectiveUserHost)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            if !project.portForwards.isEmpty {
                                Text("· \(project.enabledPortForwards.count)端口")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                                    .fixedSize()
                            }
                        }
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()

            Toggle("", isOn: Binding(
                get: { runtime.hasAnyActiveSession },
                set: { _ in onToggle() }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .focusEffectDisabled()
            .disabled(isTransitioning)
            .help(runtime.hasAnyActiveSession ? "暂停运行" : "启动运行")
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
        if runtime.hasAnyTransitioningOrSyncing {
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.62)
                .frame(width: 10, height: 10)
        } else {
            Circle()
                .fill(runtime.hasAnyError ? .red : syncPhaseColor(effectivePhase))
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
