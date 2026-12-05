import AppKit
import Foundation
import MiniBeamCore

@main
@MainActor
final class MiniBeamAppDelegate: NSObject, NSApplicationDelegate {
    private var store: AppStore!
    private var statusBarController: StatusBarController!
    private var mainWindowController: MainWindowController!
    private var isCompletingTermination = false
    private var isPresentingWeChatAlert = false
    private var isPresentingUpdateAlert = false

    static func main() {
        // Headless fast-path for OpenSSH SSH_ASKPASS invocation (no AppKit / no Dock icon).
        if let exitCode = SSHAskpassCLI.runIfRequested() {
            Foundation.exit(exitCode)
        }

        let app = NSApplication.shared
        let delegate = MiniBeamAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        store = AppStore()
        mainWindowController = MainWindowController(store: store)
        statusBarController = StatusBarController(store: store)

        store.onRequestQuit = {
            NSApp.terminate(nil)
        }
        store.onRequestOpenMainWindow = { [weak self] in
            self?.mainWindowController.showWindow()
        }
        store.onRequestClosePopover = { [weak self] in
            self?.statusBarController.closePopover()
        }
        store.onPresentWeChatPortGuide = { [weak self] in
            self?.presentWeChatPortGuideAlert()
        }
        store.onPresentUpdateAlert = { [weak self] kind in
            self?.presentUpdateAlert(kind)
        }

        NSApp.mainMenu = buildMainMenu()

        if store.shouldAutoOpenOnLaunch {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard let self else { return }
                self.store.openWorkspace(section: .projects)
            }
        }
    }

    /// Configures standard App, File/Window, and Edit menus on `NSApp.mainMenu`.
    private func buildMainMenu() -> NSMenu {
        let mainMenu = NSMenu(title: "MainMenu")

        // 1. Application menu (index 0 on macOS)
        let appMenuItem = NSMenuItem(title: "MiniBeam", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: "MiniBeam")

        let openWorkspaceItem = NSMenuItem(
            title: "打开控制台",
            action: #selector(handleMenuOpenWorkspace),
            keyEquivalent: "0"
        )
        openWorkspaceItem.target = self
        appMenu.addItem(openWorkspaceItem)

        let settingsItem = NSMenuItem(
            title: "设置…",
            action: #selector(handleMenuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        appMenu.addItem(settingsItem)

        let checkUpdatesItem = NSMenuItem(
            title: "检查更新…",
            action: #selector(handleMenuCheckForUpdates),
            keyEquivalent: ""
        )
        checkUpdatesItem.target = self
        appMenu.addItem(checkUpdatesItem)

        appMenu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出 MiniBeam",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = nil
        appMenu.addItem(quitItem)

        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. File / Workspace actions menu
        let fileMenuItem = NSMenuItem(title: "文件", action: nil, keyEquivalent: "")
        let fileMenu = NSMenu(title: "文件")

        let newProjectItem = NSMenuItem(
            title: "新建同步项目…",
            action: #selector(handleMenuNewProject),
            keyEquivalent: "n"
        )
        newProjectItem.target = self
        fileMenu.addItem(newProjectItem)

        let refreshItem = NSMenuItem(
            title: "刷新同步状态",
            action: #selector(handleMenuRefresh),
            keyEquivalent: "r"
        )
        refreshItem.target = self
        fileMenu.addItem(refreshItem)

        let logsItem = NSMenuItem(
            title: "查看运行日志",
            action: #selector(handleMenuOpenLogs),
            keyEquivalent: "l"
        )
        logsItem.target = self
        fileMenu.addItem(logsItem)

        fileMenu.addItem(.separator())

        let closeWindowItem = NSMenuItem(
            title: "关闭窗口",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        closeWindowItem.target = nil
        fileMenu.addItem(closeWindowItem)

        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // 3. Edit menu — enables Undo, Redo, Cut, Copy, Paste, Delete, Select All in all text inputs
        let editMenuItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "编辑")

        let undoItem = NSMenuItem(
            title: "撤销",
            action: Selector(("undo:")),
            keyEquivalent: "z"
        )
        undoItem.target = nil
        editMenu.addItem(undoItem)

        let redoItem = NSMenuItem(
            title: "重做",
            action: Selector(("redo:")),
            keyEquivalent: "Z"
        )
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        redoItem.target = nil
        editMenu.addItem(redoItem)

        editMenu.addItem(.separator())

        let cutItem = NSMenuItem(
            title: "剪切",
            action: #selector(NSText.cut(_:)),
            keyEquivalent: "x"
        )
        cutItem.target = nil
        editMenu.addItem(cutItem)

        let copyItem = NSMenuItem(
            title: "拷贝",
            action: #selector(NSText.copy(_:)),
            keyEquivalent: "c"
        )
        copyItem.target = nil
        editMenu.addItem(copyItem)

        let pasteItem = NSMenuItem(
            title: "粘贴",
            action: #selector(NSText.paste(_:)),
            keyEquivalent: "v"
        )
        pasteItem.target = nil
        editMenu.addItem(pasteItem)

        let pastePlainItem = NSMenuItem(
            title: "粘贴并匹配样式",
            action: #selector(NSTextView.pasteAsPlainText(_:)),
            keyEquivalent: "V"
        )
        pastePlainItem.keyEquivalentModifierMask = [.command, .option, .shift]
        pastePlainItem.target = nil
        editMenu.addItem(pastePlainItem)

        let deleteItem = NSMenuItem(
            title: "删除",
            action: #selector(NSText.delete(_:)),
            keyEquivalent: ""
        )
        deleteItem.target = nil
        editMenu.addItem(deleteItem)

        editMenu.addItem(.separator())

        let selectAllItem = NSMenuItem(
            title: "全选",
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )
        selectAllItem.target = nil
        editMenu.addItem(selectAllItem)

        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        return mainMenu
    }

    @objc private func handleMenuOpenWorkspace() {
        store.openWorkspace(section: store.workspaceSection)
    }

    @objc private func handleMenuOpenSettings() {
        store.openSettingsInWorkspace()
    }

    @objc private func handleMenuCheckForUpdates() {
        store.checkForUpdates(userInitiated: true, presentAlertResult: true)
    }

    @objc private func handleMenuNewProject() {
        store.openNewProjectInWorkspace()
    }

    @objc private func handleMenuOpenLogs() {
        store.openLogsInWorkspace()
    }

    @objc private func handleMenuRefresh() {
        store.refreshNow()
    }

    private func presentWeChatPortGuideAlert() {
        guard !isPresentingWeChatAlert else { return }
        isPresentingWeChatAlert = true

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "需要开启微信开发者工具服务端口"
        alert.informativeText = "微信开发者工具 CLI 返回服务端口未开启。\n\n请打开微信开发者工具，依次进入：\n「设置」→「安全设置」→ 开启「服务端口」，然后再试。"
        alert.addButton(withTitle: "打开微信开发者工具")
        alert.addButton(withTitle: "我知道了")

        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            self.isPresentingWeChatAlert = false
            self.store.showWeChatPortGuide = false
            if response == .alertFirstButtonReturn {
                self.store.openWeChatDevToolsApp()
            }
        }

        if let hostWindow = mainWindowController.window, hostWindow.isVisible {
            alert.beginSheetModal(for: hostWindow, completionHandler: handleResponse)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            let response = store.withModalPanel {
                alert.runModal()
            }
            handleResponse(response)
        }
    }

    private func presentUpdateAlert(_ kind: UpdateAlertKind) {
        guard !isPresentingUpdateAlert else { return }
        isPresentingUpdateAlert = true

        let alert = NSAlert()
        alert.alertStyle = .informational

        switch kind {
        case .upToDate(let currentVersion):
            alert.messageText = "当前已是最新版本"
            alert.informativeText = "你正在使用最新版本的 MiniBeam（v\(currentVersion)）。"
            alert.addButton(withTitle: "好")

        case .checkFailed(let message):
            alert.alertStyle = .warning
            alert.messageText = "检查更新失败"
            alert.informativeText = message
            alert.addButton(withTitle: "前往 GitHub 查看")
            alert.addButton(withTitle: "关闭")

        case .updateAvailable(let release):
            alert.messageText = "发现新版本 MiniBeam \(release.displayVersion)"
            let notesPreview = Self.formatNotesPreview(release.notes)
            if notesPreview.isEmpty {
                alert.informativeText = "当前版本：v\(store.currentAppVersion)  →  最新版本：\(release.displayVersion)\n\n升级过程中后台同步会话将保持运行，替换完成后自动重启。"
            } else {
                alert.informativeText = "当前版本：v\(store.currentAppVersion)  →  最新版本：\(release.displayVersion)\n\n\(notesPreview)"
            }

            if case .readyToInstall = store.updateState {
                alert.addButton(withTitle: "立即重启并安装")
            } else if release.canInstallInApp {
                alert.addButton(withTitle: "一键下载并升级")
            } else {
                alert.addButton(withTitle: "前往下载页面")
            }
            alert.addButton(withTitle: "前往 GitHub 查看")
            alert.addButton(withTitle: "稍后提醒")
        }

        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            self.isPresentingUpdateAlert = false

            switch kind {
            case .upToDate:
                break
            case .checkFailed:
                if response == .alertFirstButtonReturn {
                    self.store.openReleasePage()
                }
            case .updateAvailable(let release):
                if response == .alertFirstButtonReturn {
                    if case .readyToInstall = self.store.updateState {
                        self.store.installPreparedUpdateAndRelaunch()
                    } else if release.canInstallInApp {
                        self.store.openSettingsInWorkspace()
                        self.store.startInAppUpdate(for: release, autoInstallWhenReady: true)
                    } else {
                        self.store.openReleasePage(release)
                    }
                } else if response == .alertSecondButtonReturn {
                    self.store.openReleasePage(release)
                }
            }
        }

        if let hostWindow = mainWindowController.window, hostWindow.isVisible {
            alert.beginSheetModal(for: hostWindow, completionHandler: handleResponse)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            let response = store.withModalPanel {
                alert.runModal()
            }
            handleResponse(response)
        }
    }

    private static func formatNotesPreview(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lines = trimmed
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        let joined = lines.prefix(12).joined(separator: "\n")
        if joined.count > 420 {
            return String(joined.prefix(420)) + "…"
        }
        return joined
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        store.openWorkspace(section: store.workspaceSection)
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isCompletingTermination {
            return .terminateNow
        }

        // Seamless in-app upgrade: keep background Mutagen sessions alive across the quick relaunch
        if store.isTerminatingForUpdate {
            isCompletingTermination = true
            Task { @MainActor in
                await store.performShutdown(terminateSessions: false)
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }

        guard store.hasRunningSessions else {
            isCompletingTermination = true
            Task { @MainActor in
                await store.performShutdown(terminateSessions: false)
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }

        let behavior = store.config.globalSettings.quitBehavior
        switch behavior {
        case .keepRunning:
            isCompletingTermination = true
            Task { @MainActor in
                await store.performShutdown(terminateSessions: false)
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater

        case .terminateAll:
            isCompletingTermination = true
            Task { @MainActor in
                await store.performShutdown(terminateSessions: true)
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater

        case .ask:
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "仍有 \(store.activeProjectCount) 个后台同步或隧道任务正在运行"
            alert.informativeText = "退出 MiniBeam 时，是否同时停止所有后台同步与端口隧道会话？"
            alert.addButton(withTitle: "保留后台运行并退出")
            alert.addButton(withTitle: "停止所有任务并退出")
            alert.addButton(withTitle: "取消")
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "记住我的选择（可在设置中修改）"

            let response = alert.runModal()
            let remember = alert.suppressionButton?.state == .on

            switch response {
            case .alertFirstButtonReturn:
                if remember {
                    var settings = store.config.globalSettings
                    settings.quitBehavior = .keepRunning
                    store.updateGlobalSettings(settings)
                }
                isCompletingTermination = true
                Task { @MainActor in
                    await store.performShutdown(terminateSessions: false)
                    sender.reply(toApplicationShouldTerminate: true)
                }
                return .terminateLater

            case .alertSecondButtonReturn:
                if remember {
                    var settings = store.config.globalSettings
                    settings.quitBehavior = .terminateAll
                    store.updateGlobalSettings(settings)
                }
                isCompletingTermination = true
                Task { @MainActor in
                    await store.performShutdown(terminateSessions: true)
                    sender.reply(toApplicationShouldTerminate: true)
                }
                return .terminateLater

            default:
                return .terminateCancel
            }
        }
    }
}
