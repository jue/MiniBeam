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
    private var lastObservedHasUpdate: Bool?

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
        popover.contentSize = NSSize(width: MiniBeamTheme.popoverWidth, height: 380)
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
        updateStatusIcon(status: store.globalStatus, hasUpdate: store.hasVisibleUpdateBadge)
    }

    private func observeStoreChanges() {
        let (status, hasUpdate) = withObservationTracking {
            let currentStatus = store.globalStatus
            let updateBadge = store.hasVisibleUpdateBadge
            let modalActive = store.isPresentingModalPanel
            popover.behavior = modalActive ? .applicationDefined : .transient
            return (currentStatus, updateBadge)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeStoreChanges()
            }
        }

        if status != lastObservedStatus || hasUpdate != lastObservedHasUpdate {
            lastObservedStatus = status
            lastObservedHasUpdate = hasUpdate
            updateStatusIcon(status: status, hasUpdate: hasUpdate)
        }
    }

    private func updateStatusIcon(status: GlobalMenuBarStatus, hasUpdate: Bool) {
        animationTimer?.invalidate()
        animationTimer = nil

        if hasUpdate, let release = store.availableUpdateRelease {
            statusItem.button?.toolTip = "MiniBeam · \(status.displayTitle)（可升级至 \(release.displayVersion)）"
        } else {
            statusItem.button?.toolTip = "MiniBeam · \(status.displayTitle)"
        }

        if status == .syncing {
            animationFrame = 0
            statusItem.button?.image = StatusIconRenderer.image(
                for: .syncing,
                animationFrame: animationFrame,
                hasUpdate: hasUpdate
            )
            animationTimer = Timer.scheduledTimer(withTimeInterval: 0.16, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.animationFrame = (self.animationFrame + 1) % 8
                    self.statusItem.button?.image = StatusIconRenderer.image(
                        for: .syncing,
                        animationFrame: self.animationFrame,
                        hasUpdate: self.store.hasVisibleUpdateBadge
                    )
                }
            }
        } else {
            statusItem.button?.image = StatusIconRenderer.image(for: status, hasUpdate: hasUpdate)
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

    func closePopover() {
        if popover.isShown {
            popover.performClose(nil)
        }
    }

    private func activatePopoverWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let popoverWindow = popover.contentViewController?.view.window {
            popoverWindow.makeKeyAndOrderFront(nil)
            popoverWindow.makeFirstResponder(nil)
        }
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

        let openWorkspaceItem = NSMenuItem(title: "打开控制台…", action: #selector(menuOpenWorkspace), keyEquivalent: "o")
        openWorkspaceItem.target = self
        menu.addItem(openWorkspaceItem)

        let createProjectItem = NSMenuItem(title: "新建同步项目…", action: #selector(menuCreateProject), keyEquivalent: "n")
        createProjectItem.target = self
        menu.addItem(createProjectItem)

        let openPopoverItem = NSMenuItem(title: "展开快捷菜单", action: #selector(menuOpenPopover), keyEquivalent: "")
        openPopoverItem.target = self
        menu.addItem(openPopoverItem)

        let refreshItem = NSMenuItem(title: "立即刷新状态", action: #selector(menuRefresh), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        menu.addItem(.separator())

        let logsItem = NSMenuItem(title: "查看运行日志…", action: #selector(menuOpenLogs), keyEquivalent: "l")
        logsItem.target = self
        menu.addItem(logsItem)

        let settingsItem = NSMenuItem(title: "全局设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updateTitle: String
        if store.hasVisibleUpdateBadge, let release = store.availableUpdateRelease {
            updateTitle = "发现新版本 \(release.displayVersion)…"
        } else {
            updateTitle = "检查更新…"
        }
        let checkUpdateItem = NSMenuItem(title: updateTitle, action: #selector(menuCheckForUpdates), keyEquivalent: "")
        checkUpdateItem.target = self
        menu.addItem(checkUpdateItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 MiniBeam", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuOpenWorkspace() {
        store.openWorkspace(section: .projects)
    }

    @objc private func menuCreateProject() {
        store.openNewProjectInWorkspace()
    }

    @objc private func menuOpenPopover() {
        showPopover()
    }

    @objc private func menuRefresh() {
        store.refreshNow()
    }

    @objc private func menuOpenSettings() {
        store.openSettingsInWorkspace()
    }

    @objc private func menuCheckForUpdates() {
        store.checkForUpdates(userInitiated: true, presentAlertResult: true)
    }

    @objc private func menuOpenLogs() {
        store.openLogsInWorkspace()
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
        FloatingTooltipController.shared.hideImmediately()
        store.setPopoverVisible(false)
    }
}
