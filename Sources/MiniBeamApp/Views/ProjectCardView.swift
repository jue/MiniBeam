import MiniBeamCore
import SwiftUI

struct ProjectCardView: View {
    let project: SyncProject
    let runtime: ProjectRuntimeState
    var lanIP: String? = nil
    let onToggle: () -> Void
    let onOpenWeChat: () -> Void
    let onFlush: () -> Void
    let onOpenFolder: () -> Void
    let onConfigureInWorkspace: () -> Void
    let onRetry: () -> Void
    let onDiagnoseInWorkspace: () -> Void
    var onOpenTunnel: (PortForwardRule) -> Void = { _ in }
    var onOpenTunnelBrowser: (PortForwardRule) -> Void = { _ in }
    var onCopyTunnelLocal: (PortForwardRule, Bool?) -> Void = { _, _ in }
    var onCopyTunnelLAN: (PortForwardRule) -> Void = { _ in }
    var onToggleTunnel: (PortForwardRule) -> Void = { _ in }
    var onRetryTunnel: (PortForwardRule) -> Void = { _ in }

    @State private var isCardHovered = false
    @State private var isPrimaryActionHovered = false

    private var effectivePhase: SyncPhase {
        runtime.effectiveDisplayPhase(for: project.framework)
    }

    private var cardTooltip: String {
        if project.requiresFileSync {
            return "\(project.name) (\(project.framework.displayName))\n远程：\(project.remote.displayEndpoint)\n本地：\(project.local.previewPath)"
        }
        return "\(project.name) (\(project.framework.displayName))\n远程主机：\(project.remote.sshDisplayEndpoint)\n端口规则：\(project.portForwards.count) 条"
    }

    private var firstFailedRuleAndError: (PortForwardRule, MiniBeamError)? {
        for rule in project.portForwards {
            if case .error(let err) = runtime.tunnelState(for: rule.id).phase {
                return (rule, err)
            }
        }
        return nil
    }

    var body: some View {
        MiniBeamCard(padding: 10, surface: .popover, borderColor: effectiveBorderColor) {
            VStack(alignment: .leading, spacing: 7) {
                headerRow
                actionRow
                if !project.portForwards.isEmpty {
                    tunnelBadgesRow
                }
                if case .error(let err) = runtime.phase {
                    compactErrorRow(err, retryAction: onRetry)
                } else if let (failedRule, tunnelErr) = firstFailedRuleAndError {
                    compactErrorRow(tunnelErr) {
                        onRetryTunnel(failedRule)
                    }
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
        let isActive = runtime.hasAnyActiveSession

        return HStack(alignment: .center, spacing: 6) {
            Circle()
                .fill(accent)
                .frame(width: 6.5, height: 6.5)
                .instantTooltip("模式：\(project.framework.displayName)")

            Text(project.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
                .instantTooltip(cardTooltip)

            Spacer(minLength: 4)

            SyncStatusBadge(
                phase: effectivePhase,
                compact: true,
                isPortOnly: !project.requiresFileSync
            )
            .fixedSize()

            Toggle("", isOn: Binding(
                get: { isActive },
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
            .instantTooltip(toggleTooltip(isActive: isActive))
        }
    }

    private func toggleTooltip(isActive: Bool) -> String {
        if project.requiresFileSync {
            return isActive ? "暂停实时同步与端口隧道" : "启动实时同步与端口隧道"
        }
        return isActive ? "暂停所有端口隧道" : "启动端口隧道"
    }

    // MARK: - Row 2: Quick Actions & Sync Time

    private var actionRow: some View {
        HStack(spacing: 5) {
            if project.requiresFileSync {
                weChatPreviewButton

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
            } else if let primaryRule = project.enabledPortForwards.first ?? project.portForwards.first {
                portOnlyPrimaryButton(for: primaryRule)
            }

            HoverIconButton(
                systemName: "slider.horizontal.3",
                help: "编辑项目与端口隧道配置",
                size: 11,
                frameSize: 23,
                action: onConfigureInWorkspace
            )

            Spacer(minLength: 4)

            trailingMetaLabel
        }
    }

    private var weChatPreviewButton: some View {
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
                    .fill(Color.accentColor.opacity(isPrimaryActionHovered ? 0.18 : 0.11))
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
                isPrimaryActionHovered = hovering
            }
        }
        .instantTooltip("在微信开发者工具中打开 \(project.local.previewPath)")
    }

    private func portOnlyPrimaryButton(for rule: PortForwardRule) -> some View {
        let isHTTP = rule.looksLikeHTTPPort
        let title = isHTTP ? "打开 :\(String(rule.localPort))" : "复制 :\(String(rule.localPort))"
        let icon = isHTTP ? "safari.fill" : "doc.on.doc.fill"

        return Button {
            FloatingTooltipController.shared.hideImmediately()
            onOpenTunnel(rule)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(Color.teal)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.teal.opacity(isPrimaryActionHovered ? 0.18 : 0.11))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.teal.opacity(0.24), lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isPrimaryActionHovered = hovering
            }
        }
        .instantTooltip(
            isHTTP
                ? "在浏览器中打开 http://localhost:\(String(rule.localPort))"
                : "复制本地连接地址 127.0.0.1:\(String(rule.localPort))"
        )
    }

    @ViewBuilder
    private var trailingMetaLabel: some View {
        if let detail = effectivePhase.detailLabel, !detail.isEmpty {
            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(.blue)
                .lineLimit(1)
                .truncationMode(.tail)
        } else if project.requiresFileSync, let syncedAt = runtime.lastSyncedAt {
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

    // MARK: - Row 3: Compact Port Tunnel Pills

    private var tunnelBadgesRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(project.portForwards) { rule in
                    PopoverTunnelPill(
                        rule: rule,
                        tunnelState: runtime.tunnelState(for: rule.id),
                        lanIP: lanIP,
                        onPrimaryClick: {
                            let phase = runtime.tunnelState(for: rule.id).phase
                            if case .error = phase {
                                onRetryTunnel(rule)
                            } else if !rule.enabled {
                                onToggleTunnel(rule)
                            } else {
                                onOpenTunnel(rule)
                            }
                        },
                        onOpenBrowser: { onOpenTunnelBrowser(rule) },
                        onCopyURL: { onCopyTunnelLocal(rule, true) },
                        onCopyHostPort: { onCopyTunnelLocal(rule, false) },
                        onCopyLAN: { onCopyTunnelLAN(rule) },
                        onToggleEnabled: { onToggleTunnel(rule) },
                        onRetry: { onRetryTunnel(rule) }
                    )
                }
            }
            .padding(.vertical, 0.5)
        }
    }

    // MARK: - Compact Error Strip

    private func compactErrorRow(_ err: MiniBeamError, retryAction: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.red)

            Text(err.errorDescription ?? "运行异常")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.red)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(err.errorDescription ?? "运行异常")

            Spacer(minLength: 4)

            Button("详情", action: onDiagnoseInWorkspace)
                .font(.system(size: 10.5))
                .buttonStyle(.bordered)
                .controlSize(.mini)

            Button("重试", action: retryAction)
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
        if runtime.hasAnyError {
            return Color.red.opacity(isCardHovered ? 0.45 : 0.32)
        }
        switch effectivePhase {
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

private struct PopoverTunnelPill: View {
    let rule: PortForwardRule
    let tunnelState: TunnelRuntimeState
    let lanIP: String?
    let onPrimaryClick: () -> Void
    let onOpenBrowser: () -> Void
    let onCopyURL: () -> Void
    let onCopyHostPort: () -> Void
    let onCopyLAN: () -> Void
    let onToggleEnabled: () -> Void
    let onRetry: () -> Void

    @State private var isHovered = false

    private var dotColor: Color {
        if !rule.enabled {
            return .secondary.opacity(0.45)
        }
        return tunnelPhaseColor(tunnelState.phase)
    }

    private var tooltipText: String {
        var lines: [String] = [
            "\(rule.mappingSummary)（\(rule.enabled ? tunnelState.phase.shortLabel : "已停用")）"
        ]
        if rule.allowsLANAccess {
            if let lanIP {
                lines.append("局域网真机：\(rule.lanAccessString(lanIP: lanIP))")
            } else {
                lines.append("局域网监听：0.0.0.0:\(String(rule.localPort))")
            }
        }
        if case .error(let err) = tunnelState.phase, let desc = err.errorDescription {
            lines.append("原因：\(desc)（点击重试）")
        } else if !rule.enabled {
            lines.append("点击启用此端口隧道，右键查看更多操作")
        } else if rule.looksLikeHTTPPort {
            lines.append("点击打开 http://localhost:\(String(rule.localPort))，右键复制或启停")
        } else {
            lines.append("点击复制 127.0.0.1:\(String(rule.localPort))，右键查看更多操作")
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        Button {
            FloatingTooltipController.shared.hideImmediately()
            onPrimaryClick()
        } label: {
            HStack(spacing: 4.5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5, height: 5)

                Text(rule.compactBadgeTitle)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(rule.enabled ? Color.primary.opacity(0.88) : Color.secondary)
                    .lineLimit(1)

                if rule.allowsLANAccess {
                    Text("LAN")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.teal)
                }
            }
            .padding(.horizontal, 6.5)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.08) : Color.primary.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .strokeBorder(borderColor, lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .instantTooltip(tooltipText)
        .contextMenu {
            Button("在浏览器中打开 http://localhost:\(String(rule.localPort))") {
                onOpenBrowser()
            }
            Button("复制 http://localhost:\(String(rule.localPort))") {
                onCopyURL()
            }
            Button("复制 127.0.0.1:\(String(rule.localPort))") {
                onCopyHostPort()
            }
            if rule.allowsLANAccess {
                Button(
                    lanIP.map { "复制局域网地址 \(rule.lanAccessString(lanIP: $0))" }
                        ?? "复制局域网访问地址"
                ) {
                    onCopyLAN()
                }
            }
            Divider()
            if case .error = tunnelState.phase {
                Button("重试端口隧道") {
                    onRetry()
                }
            }
            Button(rule.enabled ? "停用此端口规则" : "启用此端口规则") {
                onToggleEnabled()
            }
        }
    }

    private var borderColor: Color {
        if case .error = tunnelState.phase {
            return Color.red.opacity(0.32)
        }
        if tunnelState.phase == .forwarding {
            return Color.green.opacity(0.24)
        }
        return MiniBeamTheme.subtleBorder
    }
}
