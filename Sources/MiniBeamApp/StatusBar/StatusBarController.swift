import AppKit
import MiniBeamCore
import Observation
import SwiftUI

@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let store: AppStore
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var animationTimer: Timer?
    private var animationFrame: Int = 0
    private var lastObservedStatus: GlobalMenuBarStatus?

    init(store: AppStore) {
        self.store = store
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.popover = NSPopover()

        super.init()

        configurePopover()
        configureStatusButton()
        store.onModalPanelPresentationChanged = { [weak self] active in
            guard let self else { return }
            self.popover.behavior = active ? .applicationDefined : .transient
            if !active, self.popover.isShown {
                self.activatePopoverWindow()
            }
        }
        observeStoreChanges()
    }

    var isPopoverShown: Bool {
        popover.isShown
    }

    private func configurePopover() {
        popover.contentSize = NSSize(width: MiniBeamTheme.popoverWidth, height: 480)
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let hostingController = NSHostingController(rootView: RootPopoverView(store: store))
        hostingController.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hostingController
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusIcon(status: store.globalStatus)
    }

    private func observeStoreChanges() {
        let status = withObservationTracking {
            let currentStatus = store.globalStatus
            let modalActive = store.isPresentingModalPanel
            popover.behavior = modalActive ? .applicationDefined : .transient
            return currentStatus
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeStoreChanges()
            }
        }

        if status != lastObservedStatus {
            lastObservedStatus = status
            updateStatusIcon(status: status)
        }
    }

    private func updateStatusIcon(status: GlobalMenuBarStatus) {
        animationTimer?.invalidate()
        animationTimer = nil

        statusItem.button?.toolTip = "MiniBeam · \(status.displayTitle)"

        if status == .syncing {
            animationFrame = 0
            statusItem.button?.image = StatusIconRenderer.image(for: .syncing, animationFrame: animationFrame)
            animationTimer = Timer.scheduledTimer(withTimeInterval: 0.16, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.animationFrame = (self.animationFrame + 1) % 8
                    self.statusItem.button?.image = StatusIconRenderer.image(
                        for: .syncing,
                        animationFrame: self.animationFrame
                    )
                }
            }
        } else {
            statusItem.button?.image = StatusIconRenderer.image(for: status)
        }
    }

    @objc private func handleStatusItemClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    func showPopover() {
        guard let button = statusItem.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        if !popover.isShown {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        activatePopoverWindow()
    }

    private func activatePopoverWindow() {
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
    }

    private func showContextMenu() {
        let menu = NSMenu()

        let statusTitle = NSMenuItem(
            title: "状态：\(store.globalStatus.displayTitle)",
            action: nil,
            keyEquivalent: ""
        )
        statusTitle.isEnabled = false
        menu.addItem(statusTitle)
        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "打开面板", action: #selector(menuOpenPopover), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let refreshItem = NSMenuItem(title: "立即刷新状态", action: #selector(menuRefresh), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let logsItem = NSMenuItem(title: "查看运行日志", action: #selector(menuOpenLogs), keyEquivalent: "l")
        logsItem.target = self
        menu.addItem(logsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 MiniBeam", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuOpenPopover() {
        if store.route == .settings || store.route == .logs {
            if store.isFirstRunGuidedSetup {
                store.openProjectForm(.create)
            } else {
                store.route = .dashboard
            }
        }
        showPopover()
    }

    @objc private func menuRefresh() {
        store.refreshNow()
    }

    @objc private func menuOpenSettings() {
        store.openSettings()
        showPopover()
    }

    @objc private func menuOpenLogs() {
        store.openLogs()
        showPopover()
    }

    @objc private func menuQuit() {
        store.requestQuit()
    }

    // MARK: - NSPopoverDelegate

    func popoverWillShow(_ notification: Notification) {
        store.setPopoverVisible(true)
    }

    func popoverDidShow(_ notification: Notification) {
        activatePopoverWindow()
    }

    func popoverDidClose(_ notification: Notification) {
        store.setPopoverVisible(false)
    }
}
