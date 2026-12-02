import MiniBeamCore
import SwiftUI

struct ProjectCardView: View {
    let project: SyncProject
    let runtime: ProjectRuntimeState
    let onToggle: () -> Void
    let onOpenWeChat: () -> Void
    let onFlush: () -> Void
    let onOpenFolder: () -> Void
    let onCopyLocalPath: () -> Void
    let onEdit: () -> Void
    let onRetry: () -> Void
    let onOpenLogs: () -> Void

    @State private var isCardHovered = false
    @State private var isLocalPathHovered = false
    @State private var isCopyHovered = false
    @State private var isWeChatHovered = false

    var body: some View {
        MiniBeamCard(padding: 12, borderColor: effectiveBorderColor) {
            VStack(alignment: .leading, spacing: 9) {
                headerRow
                endpointsBox
                if case .error(let err) = runtime.phase {
                    errorBanner(err)
                }
                actionBar
            }
        }
        .shadow(
            color: Color.black.opacity(isCardHovered ? 0.06 : 0),
            radius: isCardHovered ? 6 : 0,
            x: 0,
            y: isCardHovered ? 2 : 0
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isCardHovered = hovering
            }
        }
    }

    // MARK: - Row 1: Title, framework badge, status pill, switch

    private var headerRow: some View {
        let accent = frameworkAccentColor(project.framework)

        return HStack(alignment: .center, spacing: 6) {
            Text(project.name)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
                .help(project.name)

            Text(project.framework.displayName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(accent)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(accent.opacity(0.12), in: Capsule())
                .fixedSize()

            Spacer(minLength: 4)

            statusBadge
                .fixedSize()

            Toggle("", isOn: Binding(
                get: { runtime.phase.isActive },
                set: { _ in onToggle() }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .disabled(isTransitioning)
            .help(runtime.phase.isActive ? "暂停同步" : "启动实时同步")
        }
    }

    // MARK: - Row 2: Endpoints (Remote + Local Path)

    private var endpointsBox: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Remote endpoint
            HStack(spacing: 6) {
                Image(systemName: "server.rack")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 13, alignment: .center)

                Text(project.remote.displayEndpoint)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(project.remote.displayEndpoint)

                if let authIcon = authModeIcon {
                    Image(systemName: authIcon.symbol)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .help(authIcon.tooltip)
                }

                Spacer(minLength: 0)
            }

            // Local path + copy + right-aligned stage detail or relative sync time
            HStack(spacing: 5) {
                Button(action: onOpenFolder) {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(isLocalPathHovered ? Color.accentColor : .secondary)
                            .frame(width: 13, alignment: .center)

                        Text(project.local.previewPath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(isLocalPathHovered ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.12)) {
                        isLocalPathHovered = hovering
                    }
                }
                .help("在 Finder 中打开 \(project.local.previewPath)")

                Button(action: onCopyLocalPath) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(isCopyHovered ? .primary : .tertiary)
                        .frame(width: 18, height: 18)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(isCopyHovered ? Color.primary.opacity(0.08) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(isCardHovered || isCopyHovered ? 1 : 0.45)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.12)) {
                        isCopyHovered = hovering
                    }
                }
                .help("复制本地目录路径")

                Spacer(minLength: 4)

                if let detail = runtime.phase.detailLabel, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.blue)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else if let syncedAt = runtime.lastSyncedAt {
                    Text(relativeTimeString(from: syncedAt))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                .fill(MiniBeamTheme.surfaceFill)
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                        .strokeBorder(MiniBeamTheme.subtleBorder.opacity(0.8), lineWidth: 1)
                )
        )
    }

    // MARK: - Error Banner

    private func errorBanner(_ err: MiniBeamError) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(err.errorDescription ?? "同步异常")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)

                    if let suggestion = err.recoverySuggestion, !suggestion.isEmpty {
                        Text(suggestion)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            HStack(spacing: 6) {
                Spacer()

                Button("查看日志", action: onOpenLogs)
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                Button("重试同步", action: onRetry)
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.mini)
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                .fill(Color.red.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                        .strokeBorder(Color.red.opacity(0.22), lineWidth: 1)
                )
        )
    }

    // MARK: - Row 3: Action Bar

    private var actionBar: some View {
        HStack(spacing: 6) {
            Button(action: onOpenWeChat) {
                HStack(spacing: 5) {
                    if runtime.isOpeningDevTools {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.72)
                            .frame(width: 11, height: 11)
                    } else {
                        Image(systemName: "play.rectangle.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    Text("打开微信工具")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor.opacity(isWeChatHovered ? 0.18 : 0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 1)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(runtime.isOpeningDevTools)
            .opacity(runtime.isOpeningDevTools ? 0.65 : 1)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isWeChatHovered = hovering
                }
            }
            .help("在微信开发者工具中打开本地同步目录")

            Button(action: onFlush) {
                HStack(spacing: 4) {
                    if runtime.isFlushing {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.72)
                            .frame(width: 11, height: 11)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10.5))
                    }
                    Text("立即同步")
                        .font(.system(size: 11.5))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!runtime.phase.isActive || runtime.isFlushing)
            .help("立即强制刷新同步一次")

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                HoverIconButton(
                    systemName: "folder",
                    help: "在 Finder 中打开本地目录",
                    size: 11.5,
                    frameSize: 25,
                    action: onOpenFolder
                )

                HoverIconButton(
                    systemName: "slider.horizontal.3",
                    help: "编辑项目配置",
                    size: 11.5,
                    frameSize: 25,
                    action: onEdit
                )
            }
        }
    }

    // MARK: - Helpers

    private var authModeIcon: (symbol: String, tooltip: String)? {
        switch project.remote.authMode {
        case .sshConfig:
            return nil
        case .privateKey:
            if let keyPath = project.remote.trimmedIdentityFilePath {
                return ("key.fill", "认证方式：密钥文件 (\(keyPath))")
            }
            return ("key.fill", "认证方式：密钥文件")
        case .password:
            return ("lock.fill", "认证方式：密码登录")
        }
    }

    private var isTransitioning: Bool {
        switch runtime.phase {
        case .prechecking, .starting, .stopping:
            return true
        default:
            return false
        }
    }

    private var effectiveBorderColor: Color {
        switch runtime.phase {
        case .error:
            return Color.red.opacity(isCardHovered ? 0.45 : 0.34)
        case .watching:
            return Color.green.opacity(isCardHovered ? 0.38 : 0.26)
        case .syncing, .starting, .prechecking:
            return Color.blue.opacity(isCardHovered ? 0.42 : 0.30)
        default:
            return isCardHovered ? Color.primary.opacity(0.14) : MiniBeamTheme.subtleBorder
        }
    }

    private var statusBadge: some View {
        HStack(spacing: 4) {
            if runtime.phase.isSyncingLike {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.62)
                    .frame(width: 9, height: 9)
            } else {
                Circle()
                    .fill(badgeColor)
                    .frame(width: 5.5, height: 5.5)
            }
            Text(runtime.phase.shortLabel)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(badgeColor)
        }
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2.5)
        .background(badgeColor.opacity(0.12), in: Capsule())
    }

    private var badgeColor: Color {
        switch runtime.phase {
        case .idle: return .secondary
        case .watching: return .green
        case .prechecking, .starting, .syncing, .stopping: return .blue
        case .error: return .red
        }
    }

    private func relativeTimeString(from date: Date) -> String {
        let delta = Int(Date().timeIntervalSince(date))
        if delta < 5 { return "刚刚同步" }
        if delta < 60 { return "\(delta)秒前" }
        if delta < 3600 { return "\(delta / 60)分钟前" }
        if delta < 86400 { return "\(delta / 3600)小时前" }
        return "\(delta / 86400)天前"
    }
}
