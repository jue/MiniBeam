import AppKit
import MiniBeamCore
import SwiftUI

enum MiniBeamTheme {
    static let popoverWidth: CGFloat = 410
    static let cardCornerRadius: CGFloat = 11
    static let innerCornerRadius: CGFloat = 8
    static let cardFill = Color(nsColor: .controlBackgroundColor)
    static let surfaceFill = Color.primary.opacity(0.035)
    static let subtleBorder = Color.primary.opacity(0.08)
}

struct MiniBeamCard<Content: View>: View {
    let padding: CGFloat
    let borderColor: Color
    let content: Content

    init(
        padding: CGFloat = 12,
        borderColor: Color = MiniBeamTheme.subtleBorder,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.borderColor = borderColor
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: MiniBeamTheme.cardCornerRadius, style: .continuous)
                    .fill(MiniBeamTheme.cardFill)
                    .shadow(color: Color.black.opacity(0.04), radius: 3, x: 0, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MiniBeamTheme.cardCornerRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
    }
}

struct HoverIconButton: View {
    let systemName: String
    let help: String
    let tint: Color
    let size: CGFloat
    let frameSize: CGFloat
    let action: () -> Void

    @State private var isHovered = false

    init(
        systemName: String,
        help: String,
        tint: Color = .secondary,
        size: CGFloat = 12,
        frameSize: CGFloat = 26,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.help = help
        self.tint = tint
        self.size = size
        self.frameSize = frameSize
        self.action = action
    }

    var body: some View {
        Button(action: action) {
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
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .help(help)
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

struct AppBrandIcon: View {
    let size: CGFloat

    init(size: CGFloat) {
        self.size = size
    }

    var body: some View {
        Group {
            if let iconImage = Self.cachedBundleIcon {
                Image(nsImage: iconImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
                    .shadow(color: Color.black.opacity(0.14), radius: max(1.5, size * 0.08), x: 0, y: 1)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.18, green: 0.56, blue: 0.99),
                                    Color(red: 0.24, green: 0.36, blue: 0.92),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: Color.blue.opacity(0.24), radius: max(1.5, size * 0.09), x: 0, y: 1)

                    Image(systemName: "bolt.horizontal.fill")
                        .font(.system(size: size * 0.46, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }

    @MainActor
    private static let cachedBundleIcon: NSImage? = {
        guard let iconPath = Bundle.main.path(forResource: "AppIcon", ofType: "icns") else {
            return nil
        }
        return NSImage(contentsOfFile: iconPath)
    }()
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
    }
}
