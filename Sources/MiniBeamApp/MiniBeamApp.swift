import AppKit
import Foundation
import MiniBeamCore

@main
@MainActor
final class MiniBeamAppDelegate: NSObject, NSApplicationDelegate {
    private var store: AppStore!
    private var statusBarController: StatusBarController!
    private var isCompletingTermination = false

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
        NSApp.mainMenu = Self.buildMainMenu()

        store = AppStore()
        store.onRequestQuit = {
            NSApp.terminate(nil)
        }
        statusBarController = StatusBarController(store: store)

        if store.shouldAutoOpenOnLaunch {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self else { return }
                if !self.statusBarController.isPopoverShown {
                    self.statusBarController.showPopover()
                }
            }
        }
    }

    /// Configures standard App + Edit menus on `NSApp.mainMenu`.
    /// Even for `.accessory` (LSUIElement) menu-bar apps, AppKit dispatches `Cmd+V/C/X/A/Z/Shift+Z`
    /// through `mainMenu.performKeyEquivalent(with:)` down the First Responder chain (`target = nil`).
    static func buildMainMenu() -> NSMenu {
        let mainMenu = NSMenu(title: "MainMenu")

        // Application menu (index 0 on macOS)
        let appMenuItem = NSMenuItem(title: "MiniBeam", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: "MiniBeam")
        let quitItem = NSMenuItem(
            title: "退出 MiniBeam",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = nil
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu — enables Undo, Redo, Cut, Copy, Paste, Delete, Select All in all text inputs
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

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusBarController?.showPopover()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isCompletingTermination {
            return .terminateNow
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
            alert.messageText = "仍有 \(store.activeProjectCount) 个同步任务正在运行"
            alert.informativeText = "退出 MiniBeam 时，是否同时停止所有后台同步任务？"
            alert.addButton(withTitle: "保留后台同步并退出")
            alert.addButton(withTitle: "停止所有同步并退出")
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
