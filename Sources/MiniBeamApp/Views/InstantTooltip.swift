import AppKit
import SwiftUI

enum TooltipPreferredEdge: Sendable {
    case top
    case bottom
}

@MainActor
final class FloatingTooltipController {
    static let shared = FloatingTooltipController()

    private var panel: NSPanel?
    private var hostingView: NSHostingView<TooltipBubbleView>?
    private weak var currentOwner: NSView?
    private var showTask: Task<Void, Never>?
    private var lastDismissedAt: Date = .distantPast
    private var observers: [NSObjectProtocol] = []

    private init() {
        let nc = NotificationCenter.default
        observers.append(
            nc.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.hideImmediately()
                }
            }
        )
        observers.append(
            nc.addObserver(
                forName: NSWindow.willCloseNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.hideImmediately()
                }
            }
        )
        observers.append(
            nc.addObserver(
                forName: NSScrollView.willStartLiveScrollNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.hideImmediately()
                }
            }
        )
        observers.append(
            nc.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.hideImmediately()
                }
            }
        )
    }

    func scheduleShow(
        text: String,
        preferredEdge: TooltipPreferredEdge,
        for owner: NSView
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hideImmediately()
            return
        }

        showTask?.cancel()
        currentOwner = owner

        // Fast scrub mode when moving between adjacent icon buttons
        let isWarm = (panel?.isVisible == true) || Date().timeIntervalSince(lastDismissedAt) < 0.35
        let delayNanoseconds: UInt64 = isWarm ? 70_000_000 : 240_000_000

        showTask = Task { @MainActor [weak self, weak owner] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard !Task.isCancelled,
                  let self,
                  let owner,
                  self.currentOwner === owner,
                  let ownerWindow = owner.window,
                  ownerWindow.isVisible else {
                return
            }

            // Confirm mouse is still inside owner's bounds
            let mouseInScreen = NSEvent.mouseLocation
            let rectInWindow = owner.convert(owner.bounds, to: nil)
            let anchorScreenRect = ownerWindow.convertToScreen(rectInWindow)
            guard anchorScreenRect.insetBy(dx: -2, dy: -2).contains(mouseInScreen) else {
                return
            }

            self.present(text: trimmed, anchorRect: anchorScreenRect, preferredEdge: preferredEdge)
        }
    }

    func updateTextIfActive(_ text: String, preferredEdge: TooltipPreferredEdge, for owner: NSView) {
        guard currentOwner === owner, panel?.isVisible == true, let ownerWindow = owner.window else {
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hideImmediately()
            return
        }
        let rectInWindow = owner.convert(owner.bounds, to: nil)
        let anchorScreenRect = ownerWindow.convertToScreen(rectInWindow)
        present(text: trimmed, anchorRect: anchorScreenRect, preferredEdge: preferredEdge)
    }

    func cancelIfOwner(_ owner: NSView) {
        guard currentOwner === owner else { return }
        hideImmediately()
    }

    func hideImmediately() {
        showTask?.cancel()
        showTask = nil
        currentOwner = nil

        if let panel, panel.isVisible {
            lastDismissedAt = Date()
            panel.orderOut(nil)
        }
    }

    private func present(
        text: String,
        anchorRect: NSRect,
        preferredEdge: TooltipPreferredEdge
    ) {
        let tooltipPanel = ensurePanel()
        let content = TooltipBubbleView(text: text)

        if let hostingView {
            hostingView.rootView = content
        } else {
            let created = NSHostingView(rootView: content)
            tooltipPanel.contentView = created
            self.hostingView = created
        }

        hostingView?.layoutSubtreeIfNeeded()
        let fitting = hostingView?.fittingSize ?? NSSize(width: 120, height: 36)
        let size = NSSize(
            width: min(ceil(fitting.width), 356),
            height: ceil(fitting.height)
        )

        let targetScreen = NSScreen.screens.first(where: {
            $0.frame.intersects(anchorRect)
        }) ?? NSScreen.main

        let visibleFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // TooltipBubbleView has an 8pt outer shadow margin, so -3pt leaves a crisp 5pt visual gap.
        let edgeOffset: CGFloat = -3

        var originX = round(anchorRect.midX - size.width / 2)
        originX = max(visibleFrame.minX + 4, min(originX, visibleFrame.maxX - size.width - 4))

        let topY = round(anchorRect.maxY + edgeOffset)
        let bottomY = round(anchorRect.minY - size.height - edgeOffset)

        let originY: CGFloat
        switch preferredEdge {
        case .top:
            if topY + size.height <= visibleFrame.maxY - 4 {
                originY = topY
            } else {
                originY = max(visibleFrame.minY + 4, bottomY)
            }
        case .bottom:
            if bottomY >= visibleFrame.minY + 4 {
                originY = bottomY
            } else {
                originY = min(visibleFrame.maxY - size.height - 4, topY)
            }
        }

        let wasVisible = tooltipPanel.isVisible
        tooltipPanel.setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: size), display: true)

        if !wasVisible {
            tooltipPanel.alphaValue = 0
            tooltipPanel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.10
                tooltipPanel.animator().alphaValue = 1
            }
        } else {
            tooltipPanel.alphaValue = 1
            tooltipPanel.orderFrontRegardless()
        }
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }

        let created = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 28),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = false
        created.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 2)
        created.ignoresMouseEvents = true
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        created.collectionBehavior = [.transient, .ignoresCycle]

        self.panel = created
        return created
    }
}

private struct TooltipBubbleView: View {
    let text: String

    private var lines: [String] {
        text.components(separatedBy: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2.5) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                Text(line)
                    .font(.system(
                        size: index == 0 && lines.count > 1 ? 11.5 : 11,
                        weight: index == 0 && lines.count > 1 ? .semibold : .medium
                    ))
                    .foregroundStyle(
                        index == 0 ? Color.white.opacity(0.97) : Color.white.opacity(0.82)
                    )
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 9.5)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(Color(red: 0.13, green: 0.14, blue: 0.16).opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(0.22), radius: 5, x: 0, y: 2)
        )
        .padding(8)
    }
}

final class TooltipTrackingNSView: NSView {
    var tooltipText: String = ""
    var preferredEdge: TooltipPreferredEdge = .top
    private var trackingAreaRef: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        FloatingTooltipController.shared.scheduleShow(
            text: tooltipText,
            preferredEdge: preferredEdge,
            for: self
        )
    }

    override func mouseExited(with event: NSEvent) {
        FloatingTooltipController.shared.cancelIfOwner(self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            FloatingTooltipController.shared.cancelIfOwner(self)
        }
        super.viewWillMove(toWindow: newWindow)
    }
}

private struct TooltipAnchorRepresentable: NSViewRepresentable {
    let text: String
    let preferredEdge: TooltipPreferredEdge

    func makeNSView(context: Context) -> TooltipTrackingNSView {
        let view = TooltipTrackingNSView()
        view.tooltipText = text
        view.preferredEdge = preferredEdge
        return view
    }

    func updateNSView(_ nsView: TooltipTrackingNSView, context: Context) {
        let changed = nsView.tooltipText != text || nsView.preferredEdge != preferredEdge
        nsView.tooltipText = text
        nsView.preferredEdge = preferredEdge
        if changed {
            FloatingTooltipController.shared.updateTextIfActive(
                text,
                preferredEdge: preferredEdge,
                for: nsView
            )
        }
    }

    static func dismantleNSView(_ nsView: TooltipTrackingNSView, coordinator: ()) {
        FloatingTooltipController.shared.cancelIfOwner(nsView)
    }
}

extension View {
    func instantTooltip(
        _ text: String,
        preferredEdge: TooltipPreferredEdge = .top
    ) -> some View {
        background(
            TooltipAnchorRepresentable(text: text, preferredEdge: preferredEdge)
        )
    }
}
