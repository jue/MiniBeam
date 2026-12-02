import AppKit
import MiniBeamCore
import SwiftUI

struct SettingsView: View {
    @Bindable var store: AppStore

    @State private var weChatCLIPath: String = ""
    @State private var defaultLocalBaseDir: String = ""
    @State private var quitBehavior: QuitBehavior = .ask
    @State private var resetMutagenPathOnSave: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    weChatDevToolsCard
                    localSyncDirectoryCard
                    quitBehaviorCard
                }
                .padding(14)
            }
            .frame(maxHeight: 460)

            Divider()
            bottomBar
        }
        .onAppear(perform: loadSettings)
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack {
            Button {
                store.closeSettings()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("返回")
                        .font(.system(size: 12.5))
                }
            }
            .buttonStyle(.borderless)
            .frame(width: 56, alignment: .leading)

            Spacer()

            Text("设置")
                .font(.system(size: 13.5, weight: .semibold))

            Spacer()

            HStack {
                Spacer()
                if store.isCheckingDiagnostics {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                        .frame(width: 26, height: 26)
                } else {
                    HoverIconButton(
                        systemName: "arrow.clockwise",
                        help: "重新检测微信开发者工具"
                    ) {
                        Task { await store.runDiagnostics() }
                    }
                }
            }
            .frame(width: 56, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Card 1: WeChat DevTools

    private var weChatDevToolsCard: some View {
        MiniBeamCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitleRow(title: "微信开发者工具", icon: "hammer.fill")

                weChatStatusBanner

                VStack(alignment: .leading, spacing: 5) {
                    Text("应用或 CLI 路径")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        TextField(GlobalSettings.defaultWeChatCLIPath, text: weChatCLIPathBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))

                        Button("选择…") {
                            pickWeChatCLI()
                        }
                        .controlSize(.small)
                    }

                    Text("可直接选择 wechatwebdevtools.app，保存时会自动识别内置 CLI 路径。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private var weChatStatusBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let diag = store.diagnostics {
                if diag.weChatCLIInstalled {
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.green)
                            Text("已就绪")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.green)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.12), in: Capsule())

                        Spacer(minLength: 4)

                        Button("打开工具") {
                            store.openWeChatDevToolsApp()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Text("联动预览需在工具「设置 → 安全设置」中开启服务端口")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "info.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.orange)
                            Text("未检测到（可选）")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.12), in: Capsule())

                        Spacer(minLength: 4)

                        Button("前往下载") {
                            store.openWeChatDownloadPage()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Text("不影响文件同步；如需一键打开预览，请选择应用或前往安装")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在检测微信开发者工具…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                .fill(MiniBeamTheme.surfaceFill)
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                        .stroke(MiniBeamTheme.subtleBorder, lineWidth: 1)
                )
        )
    }

    // MARK: - Card 2: Local Sync Directory

    private var localSyncDirectoryCard: some View {
        MiniBeamCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitleRow(title: "本地同步目录", icon: "folder.fill")

                VStack(alignment: .leading, spacing: 5) {
                    Text("默认同步根目录")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        TextField("~/MiniBeam", text: defaultLocalBaseDirBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))

                        Button("选择…") {
                            pickDefaultLocalBaseDir()
                        }
                        .controlSize(.small)

                        HoverIconButton(
                            systemName: "folder",
                            help: "在 Finder 中打开"
                        ) {
                            store.openLocalBaseDirectory()
                        }
                    }

                    Text("同步的小程序产物将保存在个人目录下的可见文件夹中，方便在 Finder 和微信开发者工具中直接查看。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
        }
    }

    // MARK: - Card 3: Quit Behavior

    private var quitBehaviorCard: some View {
        MiniBeamCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitleRow(title: "退出行为", icon: "power")

                HStack(spacing: 8) {
                    Text("存在运行中的同步任务时")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 8)

                    Picker("", selection: $quitBehavior) {
                        ForEach(QuitBehavior.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        HStack {
            Button("恢复默认") {
                weChatCLIPath = GlobalSettings.defaultWeChatCLIPath
                defaultLocalBaseDir = GlobalSettings.defaultLocalBaseDirectory
                quitBehavior = .ask
                resetMutagenPathOnSave = true
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)

            Spacer()

            Button("保存设置") {
                saveSettings()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Bindings

    private var weChatCLIPathBinding: Binding<String> {
        Binding(
            get: { weChatCLIPath },
            set: { weChatCLIPath = SSHInputParser.sanitizePathInput($0, previousValue: weChatCLIPath) }
        )
    }

    private var defaultLocalBaseDirBinding: Binding<String> {
        Binding(
            get: { defaultLocalBaseDir },
            set: { defaultLocalBaseDir = SSHInputParser.sanitizePathInput($0, previousValue: defaultLocalBaseDir) }
        )
    }

    // MARK: - Actions

    private func loadSettings() {
        let s = store.config.globalSettings
        weChatCLIPath = s.weChatCLIPath
        defaultLocalBaseDir = s.defaultLocalBaseDir
        quitBehavior = s.quitBehavior
        resetMutagenPathOnSave = false
    }

    private func saveSettings() {
        let normalizedWeChatPath = GlobalSettings.normalizeWeChatCLIPath(weChatCLIPath)
        let trimmedLocalDir = defaultLocalBaseDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLocalDir = trimmedLocalDir.isEmpty
            ? GlobalSettings.defaultLocalBaseDirectory
            : trimmedLocalDir
        let preservedMutagenPath = resetMutagenPathOnSave
            ? nil
            : store.config.globalSettings.mutagenBinaryPath

        let settings = GlobalSettings(
            weChatCLIPath: normalizedWeChatPath,
            defaultLocalBaseDir: resolvedLocalDir,
            mutagenBinaryPath: preservedMutagenPath,
            quitBehavior: quitBehavior,
            launchAtLogin: store.config.globalSettings.launchAtLogin
        )
        store.updateGlobalSettings(settings)
        store.showToast("设置已保存")
        store.closeSettings()
    }

    private func pickWeChatCLI() {
        let chosen: String? = store.withModalPanel {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.treatsFilePackagesAsDirectories = false
            panel.prompt = "选择应用或 CLI"
            panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

            if panel.runModal() == .OK {
                return panel.url?.path
            }
            return nil
        }

        if let chosen {
            weChatCLIPath = GlobalSettings.normalizeWeChatCLIPath(chosen)
        }
    }

    private func pickDefaultLocalBaseDir() {
        let currentDir = defaultLocalBaseDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosen: String? = store.withModalPanel {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = "选择目录"

            let expanded = (currentDir as NSString).expandingTildeInPath
            if !expanded.isEmpty, FileManager.default.fileExists(atPath: expanded) {
                panel.directoryURL = URL(fileURLWithPath: expanded, isDirectory: true)
            } else {
                panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            }

            if panel.runModal() == .OK {
                return panel.url?.path
            }
            return nil
        }

        if let chosen {
            defaultLocalBaseDir = abbreviatingHomeDirectory(chosen)
        }
    }

    private func abbreviatingHomeDirectory(_ path: String) -> String {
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
