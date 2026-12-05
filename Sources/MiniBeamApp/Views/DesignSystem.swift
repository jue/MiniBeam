import AppKit
import MiniBeamCore
import SwiftUI

enum MiniBeamCardSurface {
    case workspace
    case popover
}

enum MiniBeamTheme {
    static let popoverWidth: CGFloat = 356
    static let cardCornerRadius: CGFloat = 11
    static let innerCornerRadius: CGFloat = 8
    static let surfaceFill = Color.primary.opacity(0.04)
    static let subtleBorder = Color.primary.opacity(0.075)

    /// Right-hand workspace canvas background (soft mist gray in light mode instead of stark #FFFFFF).
    static func workspaceCanvas(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.122, green: 0.126, blue: 0.141)
            : Color(red: 0.949, green: 0.956, blue: 0.969)
    }

    /// Middle master-list column background in WorkspaceProjectsView.
    static func workspaceListColumn(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.108, green: 0.112, blue: 0.125)
            : Color(red: 0.924, green: 0.933, blue: 0.949)
    }

    /// Sticky header / footer bar background in the workspace detail pane.
    static func workspaceBar(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.132, green: 0.137, blue: 0.153)
            : Color(red: 0.936, green: 0.944, blue: 0.959)
    }

    /// Card fill adapted for either Desktop Workspace or Vibrancy Popover.
    static func cardFill(for scheme: ColorScheme, surface: MiniBeamCardSurface = .workspace) -> Color {
        switch surface {
        case .workspace:
            return scheme == .dark
                ? Color(red: 0.156, green: 0.162, blue: 0.180)
                : Color(red: 0.978, green: 0.982, blue: 0.990)
        case .popover:
            return scheme == .dark
                ? Color.white.opacity(0.065)
                : Color.white.opacity(0.50)
        }
    }

    static func cardBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.065)
    }

    static func insetFill(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.black.opacity(0.22)
            : Color.black.opacity(0.036)
    }

    static func inputSurfaceFill(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.black.opacity(0.24)
            : Color.white.opacity(0.76)
    }
}

struct VisualEffectSurface: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    init(
        material: NSVisualEffectView.Material = .sidebar,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct MiniBeamCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    let padding: CGFloat
    let surface: MiniBeamCardSurface
    let customBorderColor: Color?
    let content: Content

    init(
        padding: CGFloat = 12,
        surface: MiniBeamCardSurface = .workspace,
        borderColor: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.surface = surface
        self.customBorderColor = borderColor
        self.content = content()
    }

    var body: some View {
        let resolvedBorder = customBorderColor ?? MiniBeamTheme.cardBorder(for: colorScheme)

        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: MiniBeamTheme.cardCornerRadius, style: .continuous)
                    .fill(MiniBeamTheme.cardFill(for: colorScheme, surface: surface))
                    .shadow(
                        color: Color.black.opacity(colorScheme == .dark ? 0.14 : 0.025),
                        radius: 2.5,
                        x: 0,
                        y: 1
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: MiniBeamTheme.cardCornerRadius, style: .continuous)
                    .strokeBorder(resolvedBorder, lineWidth: 1)
            )
    }
}

struct HoverIconButton: View {
    let systemName: String
    let help: String
    let tint: Color
    let size: CGFloat
    let frameSize: CGFloat
    let tooltipEdge: TooltipPreferredEdge
    let action: () -> Void

    @State private var isHovered = false

    init(
        systemName: String,
        help: String,
        tint: Color = .secondary,
        size: CGFloat = 12,
        frameSize: CGFloat = 26,
        tooltipEdge: TooltipPreferredEdge = .top,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.help = help
        self.tint = tint
        self.size = size
        self.frameSize = frameSize
        self.tooltipEdge = tooltipEdge
        self.action = action
    }

    var body: some View {
        Button {
            FloatingTooltipController.shared.hideImmediately()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(isHovered ? hoverForeground : tint)
                .frame(width: frameSize, height: frameSize)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? Color.primary.opacity(0.07) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .instantTooltip(help, preferredEdge: tooltipEdge)
    }

    private var hoverForeground: Color {
        tint == .secondary ? .primary : tint
    }
}

struct SectionTitleRow: View {
    let title: String
    let icon: String?
    let trailing: String?

    init(title: String, icon: String? = nil, trailing: String? = nil) {
        self.title = title
        self.icon = icon
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }

            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            Spacer(minLength: 4)

            if let trailing, !trailing.isEmpty {
                Text(trailing)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

struct SyncStatusBadge: View {
    let phase: SyncPhase
    var compact: Bool = false
    var isPortOnly: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            if phase.isSyncingLike {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.62)
                    .frame(width: 9, height: 9)
            } else {
                Circle()
                    .fill(badgeColor)
                    .frame(width: 5.5, height: 5.5)
            }
            Text(labelText)
                .font(.system(size: compact ? 10 : 10.5, weight: .medium))
                .foregroundStyle(badgeColor)
        }
        .padding(.horizontal, compact ? 6 : 7)
        .padding(.vertical, compact ? 2 : 2.5)
        .background(badgeColor.opacity(0.12), in: Capsule())
    }

    private var labelText: String {
        guard isPortOnly else { return phase.shortLabel }
        switch phase {
        case .watching:
            return "隧道已通"
        case .syncing:
            return "连接中"
        case .error:
            return "隧道异常"
        default:
            return phase.shortLabel
        }
    }

    private var badgeColor: Color {
        syncPhaseColor(phase)
    }
}

struct ToastPillView: View {
    let message: String

    private var isWarning: Bool {
        message.contains("失败")
            || message.contains("异常")
            || message.contains("不可用")
            || message.contains("未找到")
            || message.contains("未在")
            || message.contains("占用")
            || message.contains("冲突")
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isWarning ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isWarning ? Color.orange : Color.green)

            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(Color(nsColor: .black).opacity(0.84))
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.22), radius: 10, x: 0, y: 4)
        )
    }
}

struct AppBrandIcon: View {
    let size: CGFloat

    init(size: CGFloat) {
        self.size = size
    }

    var body: some View {
        let squircle = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)

        ZStack {
            squircle
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color(red: 14.0 / 255.0, green: 165.0 / 255.0, blue: 233.0 / 255.0), location: 0.0),
                            .init(color: Color(red: 6.0 / 255.0, green: 182.0 / 255.0, blue: 212.0 / 255.0), location: 0.5),
                            .init(color: Color(red: 16.0 / 255.0, green: 185.0 / 255.0, blue: 129.0 / 255.0), location: 1.0),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            MiniBeamBrandBoltShape()
                .fill(Color.white)
        }
        .frame(width: size, height: size)
        .clipShape(squircle)
        .compositingGroup()
        .shadow(
            color: Color(red: 0.02, green: 0.45, blue: 0.55).opacity(0.18),
            radius: max(1.5, size * 0.08),
            x: 0,
            y: 1
        )
        .accessibilityHidden(true)
    }
}

private struct MiniBeamBrandBoltShape: Shape {
    private static let offsetVertices160: [CGPoint] = [
        CGPoint(x: 12.530, y: 88.730),
        CGPoint(x: 104.329, y: 26.200),
        CGPoint(x: 88.400, y: 67.862),
        CGPoint(x: 147.470, y: 71.270),
        CGPoint(x: 55.671, y: 133.800),
        CGPoint(x: 71.600, y: 92.138),
    ]

    private static let filletRadii160: [CGFloat] = [4.5, 4.5, 2.0, 4.5, 4.5, 2.0]

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let scale = min(w, h) / 160.0

        let pts = Self.offsetVertices160.map { pt in
            CGPoint(x: rect.minX + (pt.x / 160.0) * w, y: rect.minY + (pt.y / 160.0) * h)
        }
        let radii = Self.filletRadii160.map { $0 * scale }

        let n = pts.count
        let cgPath = CGMutablePath()
        cgPath.move(
            to: CGPoint(
                x: (pts[n - 1].x + pts[0].x) * 0.5,
                y: (pts[n - 1].y + pts[0].y) * 0.5
            )
        )

        for i in 0..<n {
            cgPath.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % n], radius: radii[i])
        }
        cgPath.closeSubpath()
        return Path(cgPath)
    }
}

@MainActor
enum FilePanelHelper {
    static func pickPath(
        store: AppStore,
        configure: (NSOpenPanel) -> Void
    ) async -> String? {
        let panel = NSOpenPanel()
        configure(panel)

        if let hostWindow = NSApp.keyWindow ?? NSApp.mainWindow,
           hostWindow.isVisible,
           !(hostWindow is NSPanel) {
            let response = await panel.beginSheetModal(for: hostWindow)
            return response == .OK ? panel.url?.path : nil
        }

        return store.withModalPanel {
            panel.runModal() == .OK ? panel.url?.path : nil
        }
    }

    static func abbreviatingHomeDirectory(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home {
            return "~"
        }
        let homePrefix = home + "/"
        if path.hasPrefix(homePrefix) {
            return "~/" + path.dropFirst(homePrefix.count)
        }
        return path
    }
}

func frameworkAccentColor(_ framework: FrameworkType) -> Color {
    switch framework {
    case .taro:
        return .blue
    case .uniapp:
        return .green
    case .native:
        return .orange
    case .custom:
        return .purple
    case .portOnly:
        return .teal
    }
}

func tunnelPhaseColor(_ phase: TunnelPhase) -> Color {
    switch phase {
    case .idle: return .secondary
    case .forwarding: return .green
    case .starting, .connecting, .stopping: return .blue
    case .error: return .red
    }
}

func globalStatusColor(_ status: GlobalMenuBarStatus) -> Color {
    switch status {
    case .idle: return .secondary.opacity(0.55)
    case .watching: return .green
    case .syncing: return .blue
    case .error: return .red
    }
}

func syncPhaseColor(_ phase: SyncPhase) -> Color {
    switch phase {
    case .idle: return .secondary
    case .watching: return .green
    case .prechecking, .starting, .syncing, .stopping: return .blue
    case .error: return .red
    }
}

func relativeSyncTimeText(from date: Date) -> String {
    let delta = Int(Date().timeIntervalSince(date))
    if delta < 5 { return "刚刚同步" }
    if delta < 60 { return "\(delta)秒前" }
    if delta < 3600 { return "\(delta / 60)分钟前" }
    if delta < 86400 { return "\(delta / 3600)小时前" }
    return "\(delta / 86400)天前"
}

enum UpdateProgressFormatter {
    static func shortProgressText(received: Int64, expected: Int64?) -> String {
        if let expected, expected > 0 {
            let pct = min(100, Int((Double(received) / Double(expected)) * 100.0))
            return "\(pct)%"
        }
        return formatMegabytes(received)
    }

    static func detailedProgressText(received: Int64, expected: Int64?) -> String {
        if let expected, expected > 0 {
            let pct = min(100, Int((Double(received) / Double(expected)) * 100.0))
            return "\(formatMegabytes(received)) / \(formatMegabytes(expected)) (\(pct)%)"
        }
        return "已下载 \(formatMegabytes(received))"
    }

    static func formatMegabytes(_ bytes: Int64) -> String {
        let mb = Double(max(0, bytes)) / (1024.0 * 1024.0)
        if mb < 0.1 && bytes > 0 {
            let kb = Double(bytes) / 1024.0
            return String(format: "%.0f KB", kb)
        }
        return String(format: "%.1f MB", mb)
    }
}
