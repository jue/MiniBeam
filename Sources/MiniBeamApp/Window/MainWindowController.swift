import AppKit
import MiniBeamCore
import SwiftUI

@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let store: AppStore
    private(set) var window: NSWindow?

    init(store: AppStore) {
        self.store = store
        super.init()
    }

    var isWindowVisible: Bool {
        window?.isVisible == true
    }

    func showWindow() {
        let targetWindow = ensureWindow()

        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }

        if targetWindow.isMiniaturized {
            targetWindow.deminiaturize(nil)
        }

        targetWindow.makeKeyAndOrderFront(nil)
        targetWindow.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)

        store.setMainWindowVisible(true)
    }

    func closeWindow() {
        window?.performClose(nil)
    }

    private func ensureWindow() -> NSWindow {
        if let existing = window {
            return existing
        }

        let hostingController = NSHostingController(rootView: MainWorkspaceView(store: store))

        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 630),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "MiniBeam"
        newWindow.titleVisibility = .hidden
        newWindow.titlebarAppearsTransparent = true
        newWindow.isMovableByWindowBackground = true

        newWindow.minSize = NSSize(width: 800, height: 540)
        newWindow.isReleasedWhenClosed = false
        newWindow.collectionBehavior = [.managed, .fullScreenPrimary]
        newWindow.contentViewController = hostingController
        newWindow.delegate = self

        let autosaveRestored = newWindow.setFrameAutosaveName("MiniBeamWorkspaceWindow")
        if !autosaveRestored {
            newWindow.center()
        }

        self.window = newWindow
        return newWindow
    }

    // MARK: - NSWindowDelegate

    func windowDidBecomeKey(_ notification: Notification) {
        store.setMainWindowVisible(true)
    }

    func windowWillClose(_ notification: Notification) {
        store.setMainWindowVisible(false)

        Task { @MainActor [weak self] in
            // Allow window close transition to finish before hiding the Dock icon.
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard let self else { return }
            if self.window?.isVisible != true {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}
