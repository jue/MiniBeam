import AppKit
import MiniBeamCore

/// Renders crisp, macOS-native 18x18 menu bar status icons with status badges and lightweight syncing animation frames.
@MainActor
enum StatusIconRenderer {
    private static let iconSize = NSSize(width: 18, height: 18)

    static func image(
        for status: GlobalMenuBarStatus,
        animationFrame: Int = 0,
        hasUpdate: Bool = false
    ) -> NSImage {
        switch status {
        case .idle:
            if hasUpdate {
                return renderBadgedIcon(
                    baseSymbol: "bolt.horizontal.fill",
                    baseTint: nil,
                    badgeColor: NSColor.controlAccentColor,
                    badgeSymbol: "arrow.down"
                )
            }
            return renderBaseTemplateIcon()
        case .watching:
            return renderBadgedIcon(
                baseSymbol: "bolt.horizontal.fill",
                baseTint: nil,
                badgeColor: NSColor.systemGreen,
                badgeSymbol: nil
            )
        case .syncing:
            let symbols = [
                "arrow.triangle.2.circlepath",
                "arrow.triangle.2.circlepath",
            ]
            let symbol = symbols[animationFrame % symbols.count]
            let rotationDegrees = CGFloat((animationFrame % 8) * -45)
            return renderSyncingIcon(symbolName: symbol, rotationDegrees: rotationDegrees)
        case .error:
            return renderBadgedIcon(
                baseSymbol: "bolt.horizontal.fill",
                baseTint: nil,
                badgeColor: NSColor.systemRed,
                badgeSymbol: "exclamationmark"
            )
        }
    }

    private static func renderBaseTemplateIcon() -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        if let symbol = NSImage(systemSymbolName: "bolt.horizontal.fill", accessibilityDescription: "MiniBeam")?
            .withSymbolConfiguration(config)
        {
            symbol.isTemplate = true
            return symbol
        }
        let fallback = NSImage(size: iconSize)
        fallback.isTemplate = true
        return fallback
    }

    private static func renderSyncingIcon(symbolName: String, rotationDegrees: CGFloat) -> NSImage {
        let image = NSImage(size: iconSize, flipped: false) { rect in
            let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .bold)
                .applying(.init(paletteColors: [NSColor.systemBlue]))
            guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: "MiniBeam 同步中")?
                .withSymbolConfiguration(config)
            else {
                return false
            }

            let center = NSPoint(x: rect.midX, y: rect.midY)
            let transform = NSAffineTransform()
            transform.translateX(by: center.x, yBy: center.y)
            transform.rotate(byDegrees: rotationDegrees)
            transform.translateX(by: -center.x, yBy: -center.y)

            NSGraphicsContext.saveGraphicsState()
            transform.concat()
            let drawRect = NSRect(
                x: (rect.width - symbol.size.width) / 2,
                y: (rect.height - symbol.size.height) / 2,
                width: symbol.size.width,
                height: symbol.size.height
            )
            symbol.draw(in: drawRect)
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func renderBadgedIcon(
        baseSymbol: String,
        baseTint: NSColor?,
        badgeColor: NSColor,
        badgeSymbol: String?
    ) -> NSImage {
        let image = NSImage(size: iconSize, flipped: false) { rect in
            // Use labelColor so the base icon automatically matches light/dark menu bar appearance
            let foreground = baseTint ?? NSColor.labelColor
            let baseConfig = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
                .applying(.init(paletteColors: [foreground]))

            if let symbol = NSImage(systemSymbolName: baseSymbol, accessibilityDescription: "MiniBeam")?
                .withSymbolConfiguration(baseConfig)
            {
                let drawRect = NSRect(
                    x: (rect.width - symbol.size.width) / 2 - 1,
                    y: (rect.height - symbol.size.height) / 2,
                    width: symbol.size.width,
                    height: symbol.size.height
                )
                symbol.draw(in: drawRect)
            }

            let badgeDiameter: CGFloat = badgeSymbol == nil ? 6.5 : 8.5
            let badgeRect = NSRect(
                x: rect.maxX - badgeDiameter - 0.5,
                y: 1.0,
                width: badgeDiameter,
                height: badgeDiameter
            )

            badgeColor.setFill()
            NSBezierPath(ovalIn: badgeRect).fill()

            if let badgeSymbol {
                let markConfig = NSImage.SymbolConfiguration(pointSize: 6, weight: .black)
                    .applying(.init(paletteColors: [NSColor.white]))
                if let mark = NSImage(systemSymbolName: badgeSymbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(markConfig)
                {
                    let markRect = NSRect(
                        x: badgeRect.midX - mark.size.width / 2,
                        y: badgeRect.midY - mark.size.height / 2,
                        width: mark.size.width,
                        height: mark.size.height
                    )
                    mark.draw(in: markRect)
                }
            }

            return true
        }
        image.isTemplate = false
        return image
    }
}
