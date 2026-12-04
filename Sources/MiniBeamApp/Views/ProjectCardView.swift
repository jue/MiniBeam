import MiniBeamCore
import SwiftUI

struct ProjectCardView: View {
    let project: SyncProject
    let runtime: ProjectRuntimeState
    let onToggle: () -> Void
    let onOpenWeChat: () -> Void
    let onFlush: () -> Void
    let onOpenFolder: () -> Void
    let onConfigureInWorkspace: () -> Void
    let onRetry: () -> Void
    let onDiagnoseInWorkspace: () -> Void

    @State private var isCardHovered = false
    @State private var isWeChatHovered = false

    private var cardTooltip: String {
        "\(project.name) (\(project.framework.displayName))\n远程：\(project.remote.displayEndpoint)\n本地：\(project.local.previewPath)"
    }

    var body: some View {
        MiniBeamCard(padding: 10, surface: .popover, borderColor: effectiveBorderColor) {
            VStack(alignment: .leading, spacing: 7) {
                headerRow
                actionRow
                if case .error(let err) = runtime.phase {
                    compactErrorRow(err)
                }
            }
        }
        .shadow(
            color: Color.black.opacity(isCardHovered ? 0.05 : 0),
            radius: isCardHovered ? 4 : 0,
            x: 0,
            y: isCardHovered ? 1.5 : 0
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isCardHovered = hovering
            }
        }
    }

    // MARK: - Row 1: Framework Dot + Project Name + Status Badge + Switch

    private var headerRow: some View {
        let accent = frameworkAccentColor(project.framework)

        return HStack(alignment: .center, spacing: 6) {
            Circle()
                .fill(accent)
                .frame(width: 6.5, height: 6.5)
                .instantTooltip("框架：\(project.framework.displayName)")

            Text(project.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
                .instantTooltip(cardTooltip)

            Spacer(minLength: 4)

            SyncStatusBadge(phase: runtime.phase, compact: true)
                .fixedSize()

            Toggle("", isOn: Binding(
                get: { runtime.phase.isActive },
                set: { _ in
                    FloatingTooltipController.shared.hideImmediately()
                    onToggle()
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .focusEffectDisabled()
            .disabled(isTransitioning)
            .instantTooltip(runtime.phase.isActive ? "暂停实时同步" : "启动实时同步")
        }
    }

    // MARK: - Row 2: Quick Actions & Sync Time

    private var actionRow: some View {
        HStack(spacing: 5) {
            Button {
                FloatingTooltipController.shared.hideImmediately()
                onOpenWeChat()
            } label: {
                HStack(spacing: 4) {
                    if runtime.isOpeningDevTools {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.68)
                            .frame(width: 10, height: 10)
                    } else {
                        Image(systemName: "play.rectangle.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    Text("微信预览")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor.opacity(isWeChatHovered ? 0.18 : 0.11))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 1)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .disabled(runtime.isOpeningDevTools)
            .opacity(runtime.isOpeningDevTools ? 0.65 : 1)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isWeChatHovered = hovering
                }
            }
            .instantTooltip("在微信开发者工具中打开 \(project.local.previewPath)")

            HoverIconButton(
                systemName: runtime.isFlushing ? "hourglass" : "arrow.triangle.2.circlepath",
                help: runtime.phase.isActive ? "立即强制同步一次" : "启动同步后可强制刷新",
                tint: runtime.phase.isActive ? .secondary : .secondary.opacity(0.4),
                size: 11,
                frameSize: 23
            ) {
                if runtime.phase.isActive && !runtime.isFlushing {
                    onFlush()
                }
            }

            HoverIconButton(
                systemName: "folder",
                help: "在 Finder 中打开本地目录",
                size: 11,
                frameSize: 23,
                action: onOpenFolder
            )

            HoverIconButton(
                systemName: "slider.horizontal.3",
                help: "编辑项目配置",
                size: 11,
                frameSize: 23,
                action: onConfigureInWorkspace
            )

            Spacer(minLength: 4)

            if let detail = runtime.phase.detailLabel, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.blue)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else if let syncedAt = runtime.lastSyncedAt {
                Text(relativeSyncTimeText(from: syncedAt))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                    .instantTooltip("远程：\(project.remote.displayEndpoint)")
            } else {
                Text(project.remote.bareHostName)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .instantTooltip("远程：\(project.remote.displayEndpoint)")
            }
        }
    }

    // MARK: - Compact Error Strip

    private func compactErrorRow(_ err: MiniBeamError) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.red)

            Text(err.errorDescription ?? "同步异常")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.red)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(err.errorDescription ?? "同步异常")

            Spacer(minLength: 4)

            Button("详情", action: onDiagnoseInWorkspace)
                .font(.system(size: 10.5))
                .buttonStyle(.bordered)
                .controlSize(.mini)

            Button("重试", action: onRetry)
                .font(.system(size: 10.5, weight: .medium))
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.mini)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.red.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.red.opacity(0.2), lineWidth: 1)
                )
        )
    }

    // MARK: - Helpers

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
            return Color.red.opacity(isCardHovered ? 0.45 : 0.32)
        case .watching:
            return Color.green.opacity(isCardHovered ? 0.36 : 0.24)
        case .syncing, .starting, .prechecking:
            return Color.blue.opacity(isCardHovered ? 0.40 : 0.28)
        default:
            return isCardHovered ? Color.primary.opacity(0.14) : MiniBeamTheme.subtleBorder
        }
    }
}
