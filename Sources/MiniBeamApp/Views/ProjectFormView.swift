import AppKit
import MiniBeamCore
import SwiftUI

struct ProjectFormView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: AppStore
    let mode: ProjectFormMode

    @FocusState private var focusedField: FormField?
    @State private var isTestingSSH: Bool = false
    @State private var showPassword: Bool = false
    @State private var showPassphrase: Bool = false
    @State private var keyValidationRevision: Int = 0

    private enum FormField: Hashable {
        case remoteHost
        case remotePort
        case remoteUsername
        case identityFilePath
        case passphrase
        case password
        case remoteDistPath
        case name
        case localPreviewPath
        case ignoreRules
    }

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var isGuidedFirstProject: Bool {
        !isEditing && store.isFirstRunGuidedSetup
    }

    private var currentDraft: ProjectFormDraft? {
        guard let draft = store.activeFormDraft, draft.mode == mode else { return nil }
        return draft
    }

    private var parsedPortError: Bool {
        guard let draft = currentDraft else { return false }
        let trimmed = draft.remotePortText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return SSHInputParser.parsePort(trimmed) == nil
    }

    private var matchedSSHConfigEntry: SSHHostEntry? {
        guard let draft = currentDraft, draft.authMode == .sshConfig else { return nil }
        let host = draft.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return nil }
        return store.sshHostEntries.first(where: { $0.alias == host })
    }

    private var hasEffectiveUsername: Bool {
        guard let draft = currentDraft else { return false }
        let user = draft.remoteUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = draft.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
        return !user.isEmpty || host.contains("@")
    }

    private var canRunSSHTest: Bool {
        guard let draft = currentDraft, !parsedPortError, !isTestingSSH else { return false }
        let host = draft.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return false }

        switch draft.authMode {
        case .sshConfig:
            return true
        case .privateKey:
            return !draft.identityFilePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .password:
            return hasEffectiveUsername && (!draft.passwordInput.isEmpty || draft.hasExistingSavedSecret)
        }
    }

    private func duplicateLocalPorts(in draft: ProjectFormDraft) -> Set<Int> {
        var seen = Set<Int>()
        var duplicates = Set<Int>()
        for rule in draft.portForwards where rule.enabled {
            if let lp = rule.parsedLocalPort {
                if !seen.insert(lp).inserted {
                    duplicates.insert(lp)
                }
            }
        }
        return duplicates
    }

    private var arePortForwardsValid: Bool {
        guard let draft = currentDraft else { return false }
        if draft.portForwards.contains(where: { !$0.isValid }) {
            return false
        }
        if !duplicateLocalPorts(in: draft).isEmpty {
            return false
        }
        if !draft.framework.requiresFileSync {
            return draft.portForwards.contains(where: { $0.enabled && $0.isValid })
        }
        return true
    }

    private var isValid: Bool {
        guard let draft = currentDraft, !parsedPortError, arePortForwardsValid else { return false }
        let hasName = !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasHost = !draft.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasName && hasHost else { return false }

        if draft.framework.requiresFileSync {
            let pathsValid = !draft.remoteDistPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !draft.localPreviewPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard pathsValid else { return false }
        }

        switch draft.authMode {
        case .sshConfig:
            return true
        case .privateKey:
            return !draft.identityFilePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .password:
            return hasEffectiveUsername && (!draft.passwordInput.isEmpty || draft.hasExistingSavedSecret)
        }
    }

    private func privateKeyValidation(for draft: ProjectFormDraft) -> PrivateKeyValidationResult? {
        _ = keyValidationRevision
        guard draft.authMode == .privateKey else { return nil }
        let trimmed = draft.identityFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return SSHRuntimeManager.validatePrivateKey(atPath: trimmed)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isEditing {
                createModeHeader
                Divider()
            }

            if let draft = currentDraft {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if isGuidedFirstProject {
                            guidedWelcomeBanner
                        }

                        remoteSectionCard(draft)
                        localPreviewSectionCard(draft)
                        portForwardingSectionCard(draft)
                        if draft.framework.requiresFileSync {
                            advancedOptionsCard(draft)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Divider()
                bottomBar(draft)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            if store.activeFormDraft?.mode != mode {
                _ = store.ensureFormDraft(for: mode, forceReset: false)
            }
        }
        .onChange(of: mode) { _, newMode in
            if store.activeFormDraft?.mode != newMode {
                _ = store.ensureFormDraft(for: newMode, forceReset: false)
            }
        }
        .onChange(of: focusedField) { oldValue, newValue in
            if oldValue == .remoteHost && newValue != .remoteHost {
                applySmartHostParseIfNeeded(showFeedback: true)
            }
        }
    }

    // MARK: - Create Header & Guided Banner

    private var createModeHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(isGuidedFirstProject ? "欢迎使用 MiniBeam · 配置首个项目" : "新建同步项目")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("支持直接粘贴 SSH 连接命令自动解析，可随时切换去终端或编辑器复制目录路径")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(isGuidedFirstProject ? "稍后配置" : "取消") {
                store.cancelProjectForm()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(MiniBeamTheme.workspaceBar(for: colorScheme))
    }

    private var guidedWelcomeBanner: some View {
        HStack(alignment: .center, spacing: 12) {
            AppBrandIcon(size: 36)

            VStack(alignment: .leading, spacing: 3) {
                Text("将远程编译产物实时镜像到本机")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("配置完成后，远程服务器上的小程序产物变动将毫秒级单向同步到本地 ~/MiniBeam 目录，并自动拉起微信开发者工具预览。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: MiniBeamTheme.cardCornerRadius, style: .continuous)
                .fill(Color.accentColor.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.cardCornerRadius, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.2), lineWidth: 1)
                )
        )
    }

    // MARK: - Card 1: Remote Server & Dist Path

    private func remoteSectionCard(_ draft: ProjectFormDraft) -> some View {
        MiniBeamCard(padding: 15) {
            VStack(alignment: .leading, spacing: 13) {
                SectionTitleRow(
                    title: "远程服务器与产物目录",
                    icon: "server.rack",
                    trailing: "支持粘贴 user@host:port 自动解析"
                )

                if !store.sshHostEntries.isEmpty {
                    sshQuickPickBar(selectedHost: draft.remoteHost, selectedAuthMode: draft.authMode)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text("直接填写服务器地址和登录方式，无需预先配置 ~/.ssh/config")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                // Wide Desktop Row: Host + Port + Username side-by-side
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            fieldLabel("主机地址 / Host")
                            TextField("192.168.1.100 或 dev-server", text: remoteHostBinding)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                                .focused($focusedField, equals: .remoteHost)
                                .onSubmit {
                                    applySmartHostParseIfNeeded(showFeedback: true)
                                }
                                .help("支持直接粘贴 ssh -p 2222 root@192.168.1.100 或 root@192.168.1.100:2222 自动解析")
                        }
                        .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 4) {
                            fieldLabel("端口")
                            TextField(
                                matchedSSHConfigEntry?.port.map(String.init) ?? "22",
                                text: remotePortBinding
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 84)
                            .focused($focusedField, equals: .remotePort)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            fieldLabel("用户名")
                            TextField(
                                draft.authMode == .sshConfig ? "可选（免密留空）" : "如 root / ubuntu",
                                text: remoteUsernameBinding
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 155)
                            .focused($focusedField, equals: .remoteUsername)
                        }
                    }

                    if parsedPortError {
                        Text("端口号需为 1–65535 之间的整数")
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                    }
                }

                // Authentication Mode Picker & Mode-Specific Inputs
                authSection(draft)

                Divider()
                    .opacity(0.6)

                // Framework picker + Remote dist path
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        HStack(spacing: 5) {
                            fieldLabel("项目模式")
                            Circle()
                                .fill(frameworkAccentColor(draft.framework))
                                .frame(width: 6.5, height: 6.5)
                        }
                        .frame(width: 80, alignment: .leading)

                        Picker("", selection: frameworkBinding) {
                            ForEach(FrameworkType.allCases) { type in
                                Text(type.displayName).tag(type)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 450)

                        Spacer()
                    }

                    if draft.framework.requiresFileSync {
                        VStack(alignment: .leading, spacing: 4) {
                            fieldLabel("远程编译产物目录")
                            TextField(draft.framework.defaultRemoteDistHint, text: remoteDistPathBinding)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                                .focused($focusedField, equals: .remoteDistPath)
                            Text(remotePathHintText(for: draft.framework))
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: "point.3.connected.trianglepath.dotted")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.teal)
                            Text("仅端口隧道模式：不创建也不镜像本地文件夹，专用于将远程 Web / API / 数据库端口映射到本机 localhost:端口。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.teal.opacity(0.08))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(Color.teal.opacity(0.2), lineWidth: 1)
                                )
                        )
                    }
                }

                // One-click verification button
                HStack(spacing: 10) {
                    Button {
                        runSSHTest()
                    } label: {
                        HStack(spacing: 5) {
                            if isTestingSSH {
                                ProgressView()
                                    .controlSize(.mini)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "network")
                                    .font(.system(size: 11.5))
                            }
                            Text(draft.framework.requiresFileSync ? "测试 SSH 连接与产物目录" : "测试 SSH 服务器连接")
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(!canRunSSHTest)

                    Spacer()
                }

                if let result = draft.sshTestResult {
                    sshTestResultBadge(result, requiresFileSync: draft.framework.requiresFileSync)
                }
            }
        }
    }

    @ViewBuilder
    private func authSection(_ draft: ProjectFormDraft) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 12) {
                fieldLabel("认证方式")
                    .frame(width: 80, alignment: .leading)

                Picker("", selection: authModeBinding) {
                    ForEach(SSHAuthMode.allCases) { authMode in
                        Text(authMode.displayName).tag(authMode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 300)

                if draft.authMode == .sshConfig {
                    Text("使用 ~/.ssh/config 或默认密钥免密连接")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                Spacer()
            }

            switch draft.authMode {
            case .sshConfig:
                EmptyView()
            case .privateKey:
                privateKeyAuthFields(draft)
            case .password:
                passwordAuthFields(draft)
            }
        }
    }

    private func privateKeyAuthFields(_ draft: ProjectFormDraft) -> some View {
        let validation = privateKeyValidation(for: draft)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    fieldLabel("私钥文件路径")
                    HStack(spacing: 6) {
                        TextField("~/.ssh/id_ed25519 或 .pem 文件", text: identityFilePathBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .focused($focusedField, equals: .identityFilePath)

                        Button("选择…") {
                            Task { await choosePrivateKeyFile() }
                        }
                        .controlSize(.regular)
                    }
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        fieldLabel("私钥口令（无加密留空）")
                        Spacer()
                        if draft.hasExistingSavedSecret {
                            Button("清除") {
                                updateDraft { mutable in
                                    mutable.passphraseInput = ""
                                    mutable.hasExistingSavedSecret = false
                                    mutable.clearSavedSecretRequested = true
                                    mutable.sshTestResult = nil
                                }
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .help("清除已保存的私钥口令（保存后生效）")
                        }
                    }

                    HStack(spacing: 5) {
                        Group {
                            if showPassphrase {
                                TextField(
                                    draft.hasExistingSavedSecret ? "已保存口令，留空不变" : "无加密可留空",
                                    text: passphraseInputBinding
                                )
                            } else {
                                SecureField(
                                    draft.hasExistingSavedSecret ? "已保存口令，留空不变" : "无加密可留空",
                                    text: passphraseInputBinding
                                )
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .focused($focusedField, equals: .passphrase)

                        HoverIconButton(
                            systemName: showPassphrase ? "eye.slash" : "eye",
                            help: showPassphrase ? "隐藏口令" : "显示口令",
                            size: 11.5,
                            frameSize: 24
                        ) {
                            showPassphrase.toggle()
                        }
                    }
                }
                .frame(width: 220)
            }

            if let validation, !validation.isValid, let warning = validation.warningMessage {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)

                    Text(warning)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 4)

                    if case .permissionsTooOpen(let expandedPath, _) = validation {
                        Button("修复权限 (0600)") {
                            if store.fixPrivateKeyPermissions(atPath: expandedPath) {
                                keyValidationRevision += 1
                                updateDraft { $0.sshTestResult = nil }
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.orange.opacity(0.1))
                )
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                .fill(MiniBeamTheme.surfaceFill)
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                        .stroke(MiniBeamTheme.subtleBorder, lineWidth: 1)
                )
        )
    }

    private func passwordAuthFields(_ draft: ProjectFormDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("服务器登录密码")
                HStack(spacing: 6) {
                    Group {
                        if showPassword {
                            TextField(
                                draft.hasExistingSavedSecret ? "已保存密码，留空保持不变" : "输入服务器登录密码",
                                text: passwordInputBinding
                            )
                        } else {
                            SecureField(
                                draft.hasExistingSavedSecret ? "已保存密码，留空保持不变" : "输入服务器登录密码",
                                text: passwordInputBinding
                            )
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .frame(maxWidth: 340)
                    .focused($focusedField, equals: .password)

                    HoverIconButton(
                        systemName: showPassword ? "eye.slash" : "eye",
                        help: showPassword ? "隐藏密码" : "显示密码",
                        size: 11.5,
                        frameSize: 24
                    ) {
                        showPassword.toggle()
                    }

                    Spacer()
                }
            }

            HStack(alignment: .center, spacing: 5) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text("密码仅安全加密存储在本机受保护凭据保险箱中，不写入明文配置文件")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                .fill(MiniBeamTheme.surfaceFill)
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                        .stroke(MiniBeamTheme.subtleBorder, lineWidth: 1)
                )
        )
    }

    private func sshQuickPickBar(selectedHost: String, selectedAuthMode: SSHAuthMode) -> some View {
        let trimmedSelected = selectedHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let primaryEntries = Array(store.sshHostEntries.prefix(8))
        let overflowEntries = Array(store.sshHostEntries.dropFirst(8))

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "terminal")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text("从 ~/.ssh/config 快速填入")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(primaryEntries) { entry in
                        let isSelected = selectedAuthMode == .sshConfig && trimmedSelected == entry.alias
                        Button {
                            selectSSHHostEntry(entry)
                        } label: {
                            Text(entry.alias)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium, design: .monospaced))
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4.5)
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                .background(
                                    Capsule()
                                        .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.07))
                                )
                        }
                        .buttonStyle(.plain)
                        .help(entry.subtitle.map { "\(entry.alias) (\($0))" } ?? entry.alias)
                    }

                    if !overflowEntries.isEmpty {
                        Menu {
                            ForEach(overflowEntries) { entry in
                                Button {
                                    selectSSHHostEntry(entry)
                                } label: {
                                    if let sub = entry.subtitle {
                                        Text("\(entry.alias) (\(sub))")
                                    } else {
                                        Text(entry.alias)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text("更多 (\(overflowEntries.count))")
                                    .font(.system(size: 11, weight: .medium))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .semibold))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .foregroundStyle(.secondary)
                            .background(
                                Capsule()
                                    .fill(Color.primary.opacity(0.06))
                            )
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    @ViewBuilder
    private func sshTestResultBadge(_ result: SSHConnectionTestResult, requiresFileSync: Bool) -> some View {
        let status: (icon: String, color: Color, message: String, detail: String?) = {
            if result.reachable {
                if !requiresFileSync {
                    return (
                        "checkmark.circle.fill",
                        .green,
                        "SSH 连通正常（\(result.latencyMs)ms），可直接建立远程端口隧道",
                        nil
                    )
                }
                if result.remoteDirectoryExists == true {
                    if result.hasMiniProgramConfig == true {
                        return (
                            "checkmark.circle.fill",
                            .green,
                            "SSH 连通正常（\(result.latencyMs)ms），已识别到小程序产物目录",
                            nil
                        )
                    } else if result.hasMiniProgramConfig == false {
                        return (
                            "info.circle.fill",
                            .blue,
                            "SSH 连通正常（\(result.latencyMs)ms），目录已存在（暂未检测到 app.json / project.config.json，请确认产物路径）",
                            nil
                        )
                    } else {
                        return (
                            "checkmark.circle.fill",
                            .green,
                            "SSH 连通正常（\(result.latencyMs)ms），远程目录已存在",
                            nil
                        )
                    }
                } else if result.remoteDirectoryExists == false {
                    return (
                        "exclamationmark.triangle.fill",
                        .orange,
                        "SSH 连通正常（\(result.latencyMs)ms），远程目录尚未生成；仍可先保存，启动同步前请先在远程执行编译",
                        nil
                    )
                } else {
                    return (
                        "checkmark.circle.fill",
                        .green,
                        "SSH 连通正常（\(result.latencyMs)ms），填写远程目录后可继续验证产物路径",
                        nil
                    )
                }
            } else {
                return (
                    "xmark.circle.fill",
                    .red,
                    result.error?.errorDescription ?? "SSH 连接失败",
                    result.error?.recoverySuggestion
                )
            }
        }()

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: status.icon)
                    .font(.system(size: 12))
                    .foregroundStyle(status.color)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(status.message)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(status.color)
                        .fixedSize(horizontal: false, vertical: true)

                    if let detail = status.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if case .sshKeyPermissionsTooOpen(let keyPath) = result.error {
                HStack {
                    Spacer()
                    Button("一键修复权限 (chmod 600)") {
                        if store.fixPrivateKeyPermissions(atPath: keyPath) {
                            keyValidationRevision += 1
                            updateDraft { $0.sshTestResult = nil }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                .fill(status.color.opacity(0.09))
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                        .stroke(status.color.opacity(0.18), lineWidth: 1)
                )
        )
    }

    // MARK: - Card 2: Local Directory & Preview

    private func localPreviewSectionCard(_ draft: ProjectFormDraft) -> some View {
        MiniBeamCard(padding: 15) {
            if draft.framework.requiresFileSync {
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitleRow(title: "本地目录与微信预览联动", icon: "folder.fill")

                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            fieldLabel("项目名称")
                            TextField("填写远程目录后自动推断，或手动输入", text: nameBinding)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                                .focused($focusedField, equals: .name)
                        }
                        .frame(width: 210)

                        VStack(alignment: .leading, spacing: 4) {
                            fieldLabel("本地预览目录")
                            HStack(spacing: 6) {
                                TextField("~/MiniBeam/my-app", text: localPreviewPathBinding)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))
                                    .focused($focusedField, equals: .localPreviewPath)

                                Button("选择…") {
                                    Task { await chooseLocalDirectory() }
                                }
                                .controlSize(.regular)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }

                    Text("默认存放在个人可见目录 ~/MiniBeam 下，方便直接用 Finder 或微信开发者工具查看。")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)

                    Divider()
                        .opacity(0.6)

                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("首次同步就绪后自动拉起微信开发者工具")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.primary)
                            Text("当远程产物首次完整同步到本地目录后，自动调用微信 CLI 打开该项目")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 8)

                        Toggle("", isOn: autoOpenDevToolsBinding)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitleRow(
                        title: "隧道组名称",
                        icon: "tag.fill",
                        trailing: "用于在菜单栏与项目列表中标识该主机隧道"
                    )

                    TextField("如：后端联调 API / 远程 H5 预览", text: nameBinding)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .focused($focusedField, equals: .name)
                }
            }
        }
    }

    // MARK: - Card 2.5: Remote Port Forwarding (`localhost:<port>`)

    private func portForwardingSectionCard(_ draft: ProjectFormDraft) -> some View {
        let duplicates = duplicateLocalPorts(in: draft)
        let isPortOnly = !draft.framework.requiresFileSync

        return MiniBeamCard(padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isPortOnly ? Color.teal : .secondary)

                    Text("远程端口本地隧道（localhost 访问）")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    if !isPortOnly {
                        Text("可选")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                    }

                    Spacer()

                    Button {
                        addPortForwardRule()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                            Text("添加端口映射")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if draft.portForwards.isEmpty {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("将远程服务器上运行的 API、H5 开发服或数据库端口安全映射到本机 localhost:端口")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                Text("快捷添加常用端口：")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)

                                ForEach([3000, 5173, 8080, 10086], id: \.self) { presetPort in
                                    Button(":\(String(presetPort))") {
                                        addPresetPortRule(presetPort)
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.1), in: Capsule())
                                }
                            }
                        }

                        Spacer(minLength: 4)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                            .fill(MiniBeamTheme.surfaceFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                                    .strokeBorder(MiniBeamTheme.subtleBorder, lineWidth: 1)
                            )
                    )
                } else {
                    VStack(spacing: 8) {
                        ForEach(draft.portForwards) { ruleDraft in
                            let crossProjectConflict: String? = {
                                guard ruleDraft.enabled, let lp = ruleDraft.parsedLocalPort else { return nil }
                                return store.conflictingProjectName(
                                    forLocalPort: lp,
                                    excludingProjectID: draft.projectID
                                )
                            }()
                            let isDuplicateInDraft = ruleDraft.enabled
                                && ruleDraft.parsedLocalPort.map { duplicates.contains($0) } == true

                            PortForwardRuleEditorRow(
                                rule: ruleDraft,
                                lanIP: store.primaryLANIPv4,
                                isDuplicateInDraft: isDuplicateInDraft,
                                conflictingProjectName: crossProjectConflict,
                                onUpdateLabel: { newLabel in
                                    updatePortRule(id: ruleDraft.id) { $0.label = SSHInputParser.sanitizeSingleLineInput(newLabel) }
                                },
                                onUpdateRemotePort: { newRemote in
                                    handleRemotePortInput(ruleID: ruleDraft.id, rawInput: newRemote)
                                },
                                onUpdateLocalPort: { newLocal in
                                    handleLocalPortInput(ruleID: ruleDraft.id, rawInput: newLocal)
                                },
                                onUpdateRemoteHost: { newHost in
                                    updatePortRule(id: ruleDraft.id) {
                                        $0.remoteHost = SSHInputParser.sanitizeSingleLineInput(newHost)
                                    }
                                },
                                onToggleEnabled: { enabled in
                                    updatePortRule(id: ruleDraft.id) { $0.enabled = enabled }
                                },
                                onToggleLAN: { allowLAN in
                                    updatePortRule(id: ruleDraft.id) { $0.allowsLANAccess = allowLAN }
                                },
                                onToggleAutoOpenBrowser: { autoOpen in
                                    updatePortRule(id: ruleDraft.id) { $0.autoOpenInBrowser = autoOpen }
                                },
                                onToggleAdvanced: {
                                    updatePortRule(id: ruleDraft.id) { $0.isAdvancedExpanded.toggle() }
                                },
                                onDelete: {
                                    removePortRule(id: ruleDraft.id)
                                }
                            )
                        }
                    }

                    Text("提示：输入远程端口会自动同步填入相同本地端口；也支持直接在远程端口框粘贴 3000:8080 或 ssh -L 命令自动解析。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    // MARK: - Card 3: Advanced Options

    private func advancedOptionsCard(_ draft: ProjectFormDraft) -> some View {
        let ruleCount = draft.ignoreRulesText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .count

        return MiniBeamCard(padding: 15) {
            DisclosureGroup(isExpanded: isAdvancedExpandedBinding) {
                VStack(alignment: .leading, spacing: 11) {
                    Divider()
                        .opacity(0.6)
                        .padding(.top, 4)

                    HStack(spacing: 12) {
                        fieldLabel("同步模式")
                            .frame(width: 70, alignment: .leading)
                        Text("单向镜像（one-way-replica：远程 → 本地，绝不反向覆盖服务器源码或产物）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(MiniBeamTheme.surfaceFill)
                            )
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        fieldLabel("忽略规则（每行一条）")
                        TextEditor(text: ignoreRulesBinding)
                            .font(.system(size: 12, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .frame(height: 82)
                            .padding(5)
                            .focused($focusedField, equals: .ignoreRules)
                            .background(
                                RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                                    .fill(MiniBeamTheme.inputSurfaceFill(for: colorScheme))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                                            .stroke(MiniBeamTheme.subtleBorder, lineWidth: 1)
                                    )
                            )
                    }
                }
                .padding(.top, 4)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("高级同步选项")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("单向镜像 · \(ruleCount) 条忽略规则")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Sticky Bottom Action Bar

    private func bottomBar(_ draft: ProjectFormDraft) -> some View {
        let dirty = store.isFormDirty

        return HStack(spacing: 10) {
            if isEditing {
                HStack(spacing: 6) {
                    Circle()
                        .fill(dirty ? Color.orange : Color.green.opacity(0.75))
                        .frame(width: 6.5, height: 6.5)

                    Text(dirty ? "存在未保存的配置修改" : "配置已保存")
                        .font(.system(size: 11.5))
                        .foregroundStyle(dirty ? .primary : .secondary)
                }

                Spacer()

                if dirty {
                    Button("还原修改") {
                        store.discardFormChanges()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }

                Button("保存配置") {
                    save(startImmediately: false)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(!dirty || !isValid)
                .keyboardShortcut(focusedField == .ignoreRules ? nil : .defaultAction)
            } else {
                Button(isGuidedFirstProject ? "稍后配置" : "取消") {
                    store.cancelProjectForm()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("仅保存") {
                    save(startImmediately: false)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(!isValid)

                Button(draft.framework.requiresFileSync ? "保存并开始同步" : "保存并启动隧道") {
                    save(startImmediately: true)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(!isValid)
                .keyboardShortcut(focusedField == .ignoreRules ? nil : .defaultAction)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(MiniBeamTheme.workspaceBar(for: colorScheme))
    }

    // MARK: - Draft Bindings

    private func updateDraft(_ mutate: (inout ProjectFormDraft) -> Void) {
        guard var draft = store.activeFormDraft, draft.mode == mode else { return }
        mutate(&draft)
        store.activeFormDraft = draft
    }

    private var remoteHostBinding: Binding<String> {
        Binding(
            get: { currentDraft?.remoteHost ?? "" },
            set: { newValue in
                let oldValue = currentDraft?.remoteHost ?? ""
                let sanitized = SSHInputParser.sanitizeSingleLineInput(newValue)
                updateDraft { draft in
                    draft.remoteHost = sanitized
                    draft.sshTestResult = nil
                }
                if shouldAutoParseImmediately(oldValue: oldValue, newValue: sanitized) {
                    applySmartHostParseIfNeeded(showFeedback: true)
                }
            }
        )
    }

    private var remoteUsernameBinding: Binding<String> {
        Binding(
            get: { currentDraft?.remoteUsername ?? "" },
            set: { newValue in
                let sanitized = SSHInputParser.sanitizeSingleLineInput(newValue)
                updateDraft { draft in
                    draft.remoteUsername = sanitized
                    draft.sshTestResult = nil
                }
            }
        )
    }

    private var remotePortBinding: Binding<String> {
        Binding(
            get: { currentDraft?.remotePortText ?? "" },
            set: { newValue in
                let filtered = SSHInputParser.sanitizePortInput(newValue)
                updateDraft { draft in
                    draft.remotePortText = filtered
                    draft.sshTestResult = nil
                }
            }
        )
    }

    private var authModeBinding: Binding<SSHAuthMode> {
        Binding(
            get: { currentDraft?.authMode ?? .sshConfig },
            set: { newMode in
                updateDraft { draft in
                    draft.authMode = newMode
                    if newMode == draft.originalAuthMode && !draft.clearSavedSecretRequested {
                        draft.hasExistingSavedSecret = draft.originalHadSavedSecret
                    } else {
                        draft.hasExistingSavedSecret = false
                    }
                    draft.sshTestResult = nil
                }
            }
        )
    }

    private var identityFilePathBinding: Binding<String> {
        Binding(
            get: { currentDraft?.identityFilePath ?? "" },
            set: { newValue in
                let oldValue = currentDraft?.identityFilePath ?? ""
                let sanitized = SSHInputParser.sanitizePathInput(newValue, previousValue: oldValue)
                updateDraft { draft in
                    draft.identityFilePath = sanitized
                    draft.sshTestResult = nil
                }
            }
        )
    }

    private var passphraseInputBinding: Binding<String> {
        Binding(
            get: { currentDraft?.passphraseInput ?? "" },
            set: { newValue in
                let sanitized = SSHInputParser.sanitizeSecretInput(newValue)
                updateDraft { draft in
                    draft.passphraseInput = sanitized
                    if !sanitized.isEmpty {
                        draft.clearSavedSecretRequested = false
                    }
                    draft.sshTestResult = nil
                }
            }
        )
    }

    private var passwordInputBinding: Binding<String> {
        Binding(
            get: { currentDraft?.passwordInput ?? "" },
            set: { newValue in
                let sanitized = SSHInputParser.sanitizeSecretInput(newValue)
                updateDraft { draft in
                    draft.passwordInput = sanitized
                    draft.sshTestResult = nil
                }
            }
        )
    }

    private var frameworkBinding: Binding<FrameworkType> {
        Binding(
            get: { currentDraft?.framework ?? .taro },
            set: { newFramework in
                updateDraft { draft in
                    draft.framework = newFramework
                    if !isEditing && newFramework.requiresFileSync && !draft.ignoreRulesManuallyEdited {
                        draft.ignoreRulesText = newFramework.defaultIgnoreRules.joined(separator: "\n")
                    }
                    if newFramework == .portOnly {
                        if draft.portForwards.isEmpty {
                            draft.portForwards.append(PortForwardRuleDraft())
                        }
                        inferPortOnlyNameIfNeeded(&draft)
                    }
                }
            }
        )
    }

    private var remoteDistPathBinding: Binding<String> {
        Binding(
            get: { currentDraft?.remoteDistPath ?? "" },
            set: { newValue in
                let oldValue = currentDraft?.remoteDistPath ?? ""
                let sanitized = SSHInputParser.sanitizePathInput(newValue, previousValue: oldValue)
                updateDraft { draft in
                    draft.remoteDistPath = sanitized
                    draft.remoteDistPathManuallyEdited = !sanitized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    draft.sshTestResult = nil

                    if !isEditing && !draft.nameManuallyEdited {
                        if let inferred = SSHInputParser.inferProjectName(fromRemotePath: sanitized) {
                            draft.name = inferred
                            if !draft.localPathManuallyEdited {
                                draft.localPreviewPath = SyncProject.suggestedLocalPath(
                                    projectName: inferred,
                                    baseDir: store.config.globalSettings.defaultLocalBaseDir
                                )
                            }
                        }
                    }
                }
            }
        )
    }

    private var nameBinding: Binding<String> {
        Binding(
            get: { currentDraft?.name ?? "" },
            set: { newValue in
                let sanitized = SSHInputParser.sanitizeSingleLineInput(newValue)
                updateDraft { draft in
                    draft.name = sanitized
                    let trimmed = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
                    draft.nameManuallyEdited = !trimmed.isEmpty
                    if !isEditing && !draft.localPathManuallyEdited {
                        draft.localPreviewPath = SyncProject.suggestedLocalPath(
                            projectName: trimmed.isEmpty ? "my-app" : trimmed,
                            baseDir: store.config.globalSettings.defaultLocalBaseDir
                        )
                    }
                }
            }
        )
    }

    private var localPreviewPathBinding: Binding<String> {
        Binding(
            get: { currentDraft?.localPreviewPath ?? "" },
            set: { newValue in
                let oldValue = currentDraft?.localPreviewPath ?? ""
                let sanitized = SSHInputParser.sanitizePathInput(newValue, previousValue: oldValue)
                updateDraft { draft in
                    draft.localPreviewPath = sanitized
                    draft.localPathManuallyEdited = !sanitized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
            }
        )
    }

    private var ignoreRulesBinding: Binding<String> {
        Binding(
            get: { currentDraft?.ignoreRulesText ?? "" },
            set: { newValue in
                updateDraft { draft in
                    draft.ignoreRulesText = newValue
                    draft.ignoreRulesManuallyEdited = true
                }
            }
        )
    }

    private var autoOpenDevToolsBinding: Binding<Bool> {
        Binding(
            get: { currentDraft?.autoOpenDevTools ?? true },
            set: { newValue in
                updateDraft { draft in
                    draft.autoOpenDevTools = newValue
                }
            }
        )
    }

    private var isAdvancedExpandedBinding: Binding<Bool> {
        Binding(
            get: { currentDraft?.isAdvancedExpanded ?? false },
            set: { newValue in
                updateDraft { draft in
                    draft.isAdvancedExpanded = newValue
                }
            }
        )
    }

    // MARK: - Helpers & Actions

    private func fieldLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
    }

    private func remotePathHintText(for framework: FrameworkType) -> String {
        switch framework {
        case .taro:
            return "Taro 编译产物通常位于 <项目目录>/dist"
        case .uniapp:
            return "Uni-app 微信小程序产物通常位于 <项目目录>/dist/dev/mp-weixin"
        case .native:
            return "原生小程序填写包含 app.json / project.config.json 的根目录"
        case .custom:
            return "填写远程服务器上最终给微信开发者工具打开的编译产物目录"
        case .portOnly:
            return ""
        }
    }

    private func inferPortOnlyNameIfNeeded(_ draft: inout ProjectFormDraft) {
        guard !isEditing, !draft.nameManuallyEdited else { return }
        let hostRaw = draft.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hostRaw.isEmpty else { return }
        let bareHost = RemoteConfig(host: hostRaw, distPath: "").bareHostName
        guard !bareHost.isEmpty else { return }
        if let firstPort = draft.portForwards.first?.parsedLocalPort {
            draft.name = "\(bareHost):\(String(firstPort))"
        } else {
            draft.name = bareHost
        }
    }

    private func addPortForwardRule() {
        updateDraft { draft in
            draft.portForwards.append(PortForwardRuleDraft())
        }
    }

    private func addPresetPortRule(_ port: Int) {
        updateDraft { draft in
            if draft.portForwards.contains(where: { $0.parsedLocalPort == port }) {
                return
            }
            draft.portForwards.append(
                PortForwardRuleDraft(
                    remotePortText: String(port),
                    localPortText: String(port),
                    localPortManuallyEdited: false
                )
            )
            if draft.framework == .portOnly {
                inferPortOnlyNameIfNeeded(&draft)
            }
        }
    }

    private func removePortRule(id: UUID) {
        updateDraft { draft in
            draft.portForwards.removeAll { $0.id == id }
        }
    }

    private func updatePortRule(id: UUID, _ mutate: (inout PortForwardRuleDraft) -> Void) {
        updateDraft { draft in
            guard let index = draft.portForwards.firstIndex(where: { $0.id == id }) else { return }
            mutate(&draft.portForwards[index])
            if draft.framework == .portOnly {
                inferPortOnlyNameIfNeeded(&draft)
            }
        }
    }

    private func handleRemotePortInput(ruleID: UUID, rawInput: String) {
        let oldValue = currentDraft?.portForwards.first(where: { $0.id == ruleID })?.remotePortText ?? ""
        let isPasteLike = !SSHInputParser.isSingleCharacterEdit(from: oldValue, to: rawInput)
        if isPasteLike, (rawInput.contains(":") || rawInput.contains(" ") || rawInput.lowercased().contains("ssh")) {
            let specs = SSHInputParser.parsePortForwardSpecs(rawInput)
            if let first = specs.first {
                updateDraft { draft in
                    guard let index = draft.portForwards.firstIndex(where: { $0.id == ruleID }) else { return }
                    draft.portForwards[index].remotePortText = String(first.remotePort)
                    draft.portForwards[index].localPortText = String(first.localPort)
                    draft.portForwards[index].localPortManuallyEdited = (first.localPort != first.remotePort)
                    if let host = first.remoteHost {
                        draft.portForwards[index].remoteHost = host
                        draft.portForwards[index].isAdvancedExpanded = true
                    }
                    if let allowLAN = first.allowLAN {
                        draft.portForwards[index].allowsLANAccess = allowLAN
                        if allowLAN {
                            draft.portForwards[index].isAdvancedExpanded = true
                        }
                    }
                    for extra in specs.dropFirst() {
                        draft.portForwards.append(
                            PortForwardRuleDraft(
                                remoteHost: extra.remoteHost ?? "127.0.0.1",
                                remotePortText: String(extra.remotePort),
                                localPortText: String(extra.localPort),
                                localPortManuallyEdited: extra.localPort != extra.remotePort,
                                allowsLANAccess: extra.allowLAN ?? false,
                                isAdvancedExpanded: extra.remoteHost != nil || extra.allowLAN == true
                            )
                        )
                    }
                    if draft.framework == .portOnly {
                        inferPortOnlyNameIfNeeded(&draft)
                    }
                }
                store.showToast("已自动解析端口映射规则")
                return
            }
        }

        let sanitized = SSHInputParser.sanitizePortInput(rawInput)
        updatePortRule(id: ruleID) { rule in
            rule.remotePortText = sanitized
            if !rule.localPortManuallyEdited {
                rule.localPortText = sanitized
            }
        }
    }

    private func handleLocalPortInput(ruleID: UUID, rawInput: String) {
        let sanitized = SSHInputParser.sanitizePortInput(rawInput)
        updatePortRule(id: ruleID) { rule in
            rule.localPortText = sanitized
            rule.localPortManuallyEdited = !sanitized.isEmpty && (sanitized != rule.remotePortText)
        }
    }

    private func selectSSHHostEntry(_ entry: SSHHostEntry) {
        updateDraft { draft in
            draft.authMode = .sshConfig
            draft.remoteHost = entry.alias
            draft.remoteUsername = ""
            draft.remotePortText = ""
            draft.hasExistingSavedSecret = false
            draft.sshTestResult = nil
            if draft.framework == .portOnly {
                inferPortOnlyNameIfNeeded(&draft)
            }
        }
    }

    private func shouldAutoParseImmediately(oldValue: String, newValue: String) -> Bool {
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, oldValue != newValue else { return false }
        return !SSHInputParser.isSingleCharacterEdit(from: oldValue, to: newValue)
    }

    private func applySmartHostParseIfNeeded(showFeedback: Bool) {
        guard let draft = currentDraft else { return }
        let raw = draft.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        let parsed = SSHInputParser.parseConnectionInput(raw)
        let extractedForwards = SSHInputParser.parsePortForwardSpecs(raw)
        let hostChanged = !parsed.host.isEmpty && parsed.host != raw
        let usernameExtracted = parsed.username != nil
        let portExtracted = parsed.port != nil

        if !hostChanged && !usernameExtracted && !portExtracted && extractedForwards.isEmpty {
            updateDraft { mutable in
                if mutable.framework == .portOnly {
                    inferPortOnlyNameIfNeeded(&mutable)
                }
            }
            return
        }

        updateDraft { mutable in
            if !parsed.host.isEmpty {
                mutable.remoteHost = parsed.host
            }
            if let user = parsed.username {
                mutable.remoteUsername = user
            }
            if let port = parsed.port {
                mutable.remotePortText = String(port)
            }
            for spec in extractedForwards {
                if !mutable.portForwards.contains(where: { $0.parsedLocalPort == spec.localPort }) {
                    // Replace a single empty placeholder row if present
                    if let emptyIdx = mutable.portForwards.firstIndex(where: {
                        $0.remotePortText.isEmpty && $0.localPortText.isEmpty
                    }) {
                        mutable.portForwards[emptyIdx] = PortForwardRuleDraft(
                            remoteHost: spec.remoteHost ?? "127.0.0.1",
                            remotePortText: String(spec.remotePort),
                            localPortText: String(spec.localPort),
                            localPortManuallyEdited: spec.localPort != spec.remotePort,
                            allowsLANAccess: spec.allowLAN ?? false,
                            isAdvancedExpanded: spec.remoteHost != nil || spec.allowLAN == true
                        )
                    } else {
                        mutable.portForwards.append(
                            PortForwardRuleDraft(
                                remoteHost: spec.remoteHost ?? "127.0.0.1",
                                remotePortText: String(spec.remotePort),
                                localPortText: String(spec.localPort),
                                localPortManuallyEdited: spec.localPort != spec.remotePort,
                                allowsLANAccess: spec.allowLAN ?? false,
                                isAdvancedExpanded: spec.remoteHost != nil || spec.allowLAN == true
                            )
                        )
                    }
                }
            }
            if mutable.framework == .portOnly {
                inferPortOnlyNameIfNeeded(&mutable)
            }
            mutable.sshTestResult = nil
        }

        if showFeedback {
            var summary = parsed.host
            if let user = parsed.username {
                summary = "\(user)@\(summary)"
            }
            if let port = parsed.port {
                summary = "\(summary):\(String(port))"
            }
            store.showToast("已自动识别连接信息：\(summary)")
        }
    }

    private func buildRemoteConfig(from draft: ProjectFormDraft) -> RemoteConfig {
        let host = draft.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUsername = draft.remoteUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = trimmedUsername.isEmpty ? nil : trimmedUsername
        let port = SSHInputParser.parsePort(draft.remotePortText)
        let trimmedIdentity = draft.identityFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let identityPath = (draft.authMode == .privateKey && !trimmedIdentity.isEmpty) ? trimmedIdentity : nil
        let distPath = draft.framework.requiresFileSync
            ? draft.remoteDistPath.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""

        return RemoteConfig(
            host: host,
            username: username,
            port: port,
            authMode: draft.authMode,
            identityFilePath: identityPath,
            distPath: distPath
        )
    }

    private func runSSHTest() {
        applySmartHostParseIfNeeded(showFeedback: false)
        guard let draft = currentDraft else { return }

        let remote = buildRemoteConfig(from: draft)

        let transientSecret: String?
        let persistedProjectID: UUID?
        switch draft.authMode {
        case .sshConfig:
            transientSecret = nil
            persistedProjectID = nil
        case .privateKey:
            if !draft.passphraseInput.isEmpty {
                transientSecret = draft.passphraseInput
                persistedProjectID = nil
            } else if draft.hasExistingSavedSecret && !draft.clearSavedSecretRequested {
                transientSecret = nil
                persistedProjectID = draft.projectID
            } else {
                transientSecret = nil
                persistedProjectID = nil
            }
        case .password:
            if !draft.passwordInput.isEmpty {
                transientSecret = draft.passwordInput
                persistedProjectID = nil
            } else if draft.hasExistingSavedSecret {
                transientSecret = nil
                persistedProjectID = draft.projectID
            } else {
                transientSecret = nil
                persistedProjectID = nil
            }
        }

        isTestingSSH = true
        updateDraft { $0.sshTestResult = nil }

        Task {
            let result = await store.testSSHConnection(
                remote: remote,
                secret: transientSecret,
                projectID: persistedProjectID
            )
            isTestingSSH = false
            updateDraft { $0.sshTestResult = result }
        }
    }

    private func choosePrivateKeyFile() async {
        let currentKeyPath = currentDraft?.identityFilePath.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let chosenPath = await FilePanelHelper.pickPath(store: store) { panel in
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.showsHiddenFiles = true
            panel.prompt = "选择私钥"

            let fm = FileManager.default
            if !currentKeyPath.isEmpty {
                let expanded = (currentKeyPath as NSString).expandingTildeInPath
                let parentURL = URL(fileURLWithPath: expanded).deletingLastPathComponent()
                if fm.fileExists(atPath: parentURL.path) {
                    panel.directoryURL = parentURL
                }
            }
            if panel.directoryURL == nil {
                let sshDir = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                    .appendingPathComponent(".ssh", isDirectory: true)
                if fm.fileExists(atPath: sshDir.path) {
                    panel.directoryURL = sshDir
                } else {
                    panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                }
            }
        }

        if let chosenPath {
            let displayPath = FilePanelHelper.abbreviatingHomeDirectory(chosenPath)
            updateDraft { draft in
                draft.identityFilePath = displayPath
                draft.sshTestResult = nil
            }
            keyValidationRevision += 1
        }
    }

    private func chooseLocalDirectory() async {
        let currentPath = currentDraft?.localPreviewPath ?? ""
        let defaultBasePath = store.config.globalSettings.defaultLocalBaseDir
        let chosenPath = await FilePanelHelper.pickPath(store: store) { panel in
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = "选择目录"

            let fm = FileManager.default
            let expandedCurrent = (currentPath as NSString).expandingTildeInPath
            let expandedBase = (defaultBasePath as NSString).expandingTildeInPath
            if !expandedCurrent.isEmpty, fm.fileExists(atPath: expandedCurrent) {
                panel.directoryURL = URL(fileURLWithPath: expandedCurrent, isDirectory: true)
            } else if !expandedBase.isEmpty, fm.fileExists(atPath: expandedBase) {
                panel.directoryURL = URL(fileURLWithPath: expandedBase, isDirectory: true)
            } else {
                panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            }
        }

        if let chosenPath {
            let displayPath = FilePanelHelper.abbreviatingHomeDirectory(chosenPath)
            updateDraft { draft in
                draft.localPreviewPath = displayPath
                draft.localPathManuallyEdited = true
            }
        }
    }

    private func save(startImmediately: Bool) {
        applySmartHostParseIfNeeded(showFeedback: false)
        guard let draft = currentDraft, isValid else { return }

        let ignores = draft.ignoreRulesText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let remote = buildRemoteConfig(from: draft)

        let secretUpdate: ProjectSecretUpdate
        switch draft.authMode {
        case .sshConfig:
            secretUpdate = .clear
        case .privateKey:
            if !draft.passphraseInput.isEmpty {
                secretUpdate = .set(draft.passphraseInput)
            } else if draft.clearSavedSecretRequested {
                secretUpdate = .clear
            } else {
                secretUpdate = .keepExisting
            }
        case .password:
            if !draft.passwordInput.isEmpty {
                secretUpdate = .set(draft.passwordInput)
            } else {
                secretUpdate = .keepExisting
            }
        }

        let portForwards = draft.portForwards.compactMap { $0.toRule() }
        let localPreview = draft.framework.requiresFileSync
            ? draft.localPreviewPath.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""

        let project = SyncProject(
            id: draft.projectID,
            name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
            framework: draft.framework,
            remote: remote,
            local: LocalConfig(previewPath: localPreview),
            syncOptions: SyncOptions(
                mode: .oneWayReplica,
                ignore: ignores,
                autoOpenDevTools: draft.autoOpenDevTools
            ),
            portForwards: portForwards,
            createdAt: draft.createdAt,
            updatedAt: Date()
        )
        store.saveProject(project, secretUpdate: secretUpdate, startImmediately: startImmediately)
    }
}

private struct PortForwardRuleEditorRow: View {
    let rule: PortForwardRuleDraft
    let lanIP: String?
    let isDuplicateInDraft: Bool
    let conflictingProjectName: String?
    let onUpdateLabel: (String) -> Void
    let onUpdateRemotePort: (String) -> Void
    let onUpdateLocalPort: (String) -> Void
    let onUpdateRemoteHost: (String) -> Void
    let onToggleEnabled: (Bool) -> Void
    let onToggleLAN: (Bool) -> Void
    let onToggleAutoOpenBrowser: (Bool) -> Void
    let onToggleAdvanced: () -> Void
    let onDelete: () -> Void

    private var hasNonDefaultAdvanced: Bool {
        let trimmedHost = rule.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let customHost = !trimmedHost.isEmpty && trimmedHost != "127.0.0.1" && trimmedHost.lowercased() != "localhost"
        return customHost || rule.allowsLANAccess || rule.autoOpenInBrowser
    }

    private var validationWarning: String? {
        if rule.hasInvalidRemotePort || rule.hasInvalidLocalPort {
            return "端口号需为 1–65535 之间的整数"
        }
        if isDuplicateInDraft, let lp = rule.parsedLocalPort {
            return "当前项目中存在重复的本地端口 \(String(lp))，请修改其中一个本地端口"
        }
        if let conflictProject = conflictingProjectName, let lp = rule.parsedLocalPort {
            return "注意：项目「\(conflictProject)」也配置了本地端口 \(String(lp))，同时运行将产生冲突"
        }
        return nil
    }

    private var isBlockingError: Bool {
        rule.hasInvalidRemotePort || rule.hasInvalidLocalPort || isDuplicateInDraft
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Toggle("", isOn: Binding(
                    get: { rule.enabled },
                    set: { onToggleEnabled($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .fixedSize()
                .layoutPriority(2)
                .help(rule.enabled ? "已启用此端口映射" : "已停用此端口映射")

                TextField("备注（API）", text: Binding(
                    get: { rule.label },
                    set: { onUpdateLabel($0) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
                .frame(minWidth: 64, idealWidth: 82, maxWidth: 84)
                .layoutPriority(2)

                HStack(spacing: 4) {
                    Text("远程")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                    TextField("8080", text: Binding(
                        get: { rule.remotePortText },
                        set: { onUpdateRemotePort($0) }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 58)
                }
                .fixedSize()
                .layoutPriority(2)

                Image(systemName: "arrow.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                    .layoutPriority(2)

                HStack(spacing: 4) {
                    Text("localhost:")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                    TextField("8080", text: Binding(
                        get: { rule.localPortText },
                        set: { onUpdateLocalPort($0) }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 58)
                }
                .fixedSize()
                .layoutPriority(2)

                if let built = rule.toRule() {
                    ViewThatFits(in: .horizontal) {
                        Text(built.localAccessString)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(rule.enabled ? Color.accentColor : .secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2.5)
                            .background(
                                (rule.enabled ? Color.accentColor : Color.secondary).opacity(0.1),
                                in: Capsule()
                            )
                            .fixedSize(horizontal: true, vertical: false)

                        EmptyView()
                    }
                    .layoutPriority(1)
                }

                Spacer(minLength: 0)

                HoverIconButton(
                    systemName: "slider.horizontal.3",
                    help: "高级转发选项（局域网访问 / 远端目标 IP / 自动打开浏览器）",
                    tint: (rule.isAdvancedExpanded || hasNonDefaultAdvanced) ? .accentColor : .secondary,
                    size: 11,
                    frameSize: 24,
                    action: onToggleAdvanced
                )
                .fixedSize()
                .layoutPriority(2)

                HoverIconButton(
                    systemName: "trash",
                    help: "移除此端口规则",
                    tint: .red.opacity(0.8),
                    size: 11,
                    frameSize: 24,
                    action: onDelete
                )
                .fixedSize()
                .layoutPriority(2)
            }

            if rule.isAdvancedExpanded {
                Divider()
                    .opacity(0.55)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        Text("远端目标地址")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 82, alignment: .leading)

                        TextField("127.0.0.1（默认本机，也可填容器内网 IP）", text: Binding(
                            get: { rule.remoteHost },
                            set: { onUpdateRemoteHost($0) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .frame(maxWidth: 240)

                        Text("默认转发服务器自身的 127.0.0.1")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)

                        Spacer()
                    }

                    HStack(spacing: 18) {
                        Toggle(isOn: Binding(
                            get: { rule.allowsLANAccess },
                            set: { onToggleLAN($0) }
                        )) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("允许局域网访问（绑定 0.0.0.0，支持手机真机联调）")
                                    .font(.system(size: 11.5))
                                if rule.allowsLANAccess, let lanIP, let lp = rule.parsedLocalPort {
                                    Text("同一 Wi-Fi 下手机可访问：http://\(lanIP):\(String(lp))")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.teal)
                                }
                            }
                        }
                        .toggleStyle(.checkbox)

                        Spacer()

                        Toggle("启动打通后自动打开浏览器", isOn: Binding(
                            get: { rule.autoOpenInBrowser },
                            set: { onToggleAutoOpenBrowser($0) }
                        ))
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5))
                    }
                }
                .padding(.top, 2)
            }

            if let warning = validationWarning {
                HStack(spacing: 5) {
                    Image(systemName: isBlockingError ? "xmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(isBlockingError ? .red : .orange)
                    Text(warning)
                        .font(.system(size: 11))
                        .foregroundStyle(isBlockingError ? .red : .orange)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                .fill(MiniBeamTheme.surfaceFill)
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                        .strokeBorder(
                            isBlockingError ? Color.red.opacity(0.35) : MiniBeamTheme.subtleBorder,
                            lineWidth: 1
                        )
                )
        )
    }
}
