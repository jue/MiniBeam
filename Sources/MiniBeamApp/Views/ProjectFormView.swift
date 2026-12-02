import AppKit
import MiniBeamCore
import SwiftUI

struct ProjectFormView: View {
    @Bindable var store: AppStore
    let mode: ProjectFormMode

    @FocusState private var focusedField: FormField?
    @State private var isTestingSSH: Bool = false
    @State private var showDeleteConfirm: Bool = false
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

    private var isValid: Bool {
        guard let draft = currentDraft, !parsedPortError else { return false }
        let baseValid = !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.remoteDistPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.localPreviewPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard baseValid else { return false }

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
            topBar
            Divider()

            if let draft = currentDraft {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if isGuidedFirstProject {
                            guidedWelcomeHeader
                        }

                        remoteSectionCard(draft)
                        localPreviewSectionCard(draft)
                        advancedOptionsCard(draft)

                        if isEditing {
                            HStack {
                                Button(role: .destructive) {
                                    showDeleteConfirm = true
                                } label: {
                                    Label("删除此项目", systemImage: "trash")
                                        .font(.system(size: 12, weight: .medium))
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.red)
                                Spacer()
                            }
                            .padding(.top, 2)
                            .padding(.horizontal, 4)
                        }
                    }
                    .padding(14)
                }
                .frame(maxHeight: 500)

                Divider()
                bottomBar(draft)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 260)
            }
        }
        .onAppear {
            if store.activeFormDraft?.mode != mode {
                if store.ensureFormDraft(for: mode) == nil {
                    store.route = .dashboard
                }
            }
        }
        .onChange(of: focusedField) { oldValue, newValue in
            if oldValue == .remoteHost && newValue != .remoteHost {
                applySmartHostParseIfNeeded(showFeedback: true)
            }
        }
        .confirmationDialog(
            "确认删除「\(currentDraft?.name ?? "")」？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("删除并清理同步任务", role: .destructive) {
                if let id = currentDraft?.projectID {
                    store.deleteProject(id: id)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("这将停止该项目的同步任务并清除已保存的登录凭据，但不会删除你本地目录中已同步的文件。")
        }
    }

    // MARK: - Top Bar & Guided Header

    private var topBar: some View {
        HStack {
            if isGuidedFirstProject {
                Color.clear
                    .frame(width: 48, height: 1)

                Spacer()

                Text("配置首个项目")
                    .font(.system(size: 13.5, weight: .semibold))

                Spacer()

                Button("跳过") {
                    store.completeOnboarding(goToDashboard: true)
                }
                .buttonStyle(.borderless)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
            } else {
                Button {
                    store.cancelProjectForm()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("返回")
                            .font(.system(size: 12.5))
                    }
                }
                .buttonStyle(.borderless)
                .frame(width: 52, alignment: .leading)

                Spacer()

                Text(isEditing ? "编辑项目" : "新建同步项目")
                    .font(.system(size: 13.5, weight: .semibold))

                Spacer()

                Color.clear
                    .frame(width: 52, height: 1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var guidedWelcomeHeader: some View {
        HStack(alignment: .center, spacing: 11) {
            AppBrandIcon(size: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text("开始同步你的远程小程序")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("填写远程服务器与产物目录，一键镜像到本地 ~/MiniBeam 目录预览")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
    }

    // MARK: - Card 1: Remote Server & Dist Path

    private func remoteSectionCard(_ draft: ProjectFormDraft) -> some View {
        MiniBeamCard {
            VStack(alignment: .leading, spacing: 11) {
                SectionTitleRow(title: "远程服务器与产物目录", icon: "server.rack")

                // Quick-select chips from ~/.ssh/config, or clean hint when none exist
                if !store.sshHostEntries.isEmpty {
                    sshQuickPickBar(selectedHost: draft.remoteHost, selectedAuthMode: draft.authMode)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Text("直接填写服务器地址和登录方式，无需预先配置 ~/.ssh/config")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // Row 1: Host + compact Port side-by-side
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 8) {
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

                        VStack(alignment: .leading, spacing: 4) {
                            fieldLabel("端口")
                            TextField(
                                matchedSSHConfigEntry?.port.map(String.init) ?? "22",
                                text: remotePortBinding
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 72)
                            .focused($focusedField, equals: .remotePort)
                        }
                    }

                    if parsedPortError {
                        Text("端口号需为 1–65535 之间的整数")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.red)
                    }
                }

                // Row 2: Username
                VStack(alignment: .leading, spacing: 4) {
                    fieldLabel("用户名")
                    TextField(
                        draft.authMode == .sshConfig ? "可选（SSH Config 已配时留空）" : "例如：root 或 ubuntu",
                        text: remoteUsernameBinding
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .focused($focusedField, equals: .remoteUsername)
                }

                // Authentication Mode Picker & Mode-Specific Inputs
                authSection(draft)

                Divider()
                    .opacity(0.6)

                // Framework picker
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        fieldLabel("开发框架")
                        Circle()
                            .fill(frameworkAccentColor(draft.framework))
                            .frame(width: 6, height: 6)
                    }
                    Picker("", selection: frameworkBinding) {
                        ForEach(FrameworkType.allCases) { type in
                            Text(type.displayName).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                // Remote dist path
                VStack(alignment: .leading, spacing: 4) {
                    fieldLabel("远程编译产物目录")
                    TextField(draft.framework.defaultRemoteDistHint, text: remoteDistPathBinding)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .focused($focusedField, equals: .remoteDistPath)
                    Text(remotePathHintText(for: draft.framework))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // One-click verification button
                HStack(spacing: 8) {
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
                                    .font(.system(size: 11))
                            }
                            Text("测试连接与目录")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!canRunSSHTest)

                    Spacer()
                }

                if let result = draft.sshTestResult {
                    sshTestResultBadge(result)
                }
            }
        }
    }

    @ViewBuilder
    private func authSection(_ draft: ProjectFormDraft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("认证方式")
                Picker("", selection: authModeBinding) {
                    ForEach(SSHAuthMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            switch draft.authMode {
            case .sshConfig:
                Text("使用 ~/.ssh/config、ssh-agent 或本机默认密钥免密连接")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)

            case .privateKey:
                privateKeyAuthFields(draft)

            case .password:
                passwordAuthFields(draft)
            }
        }
    }

    private func privateKeyAuthFields(_ draft: ProjectFormDraft) -> some View {
        let validation = privateKeyValidation(for: draft)

        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("私钥路径")
                HStack(spacing: 6) {
                    TextField("~/.ssh/id_ed25519 或 .pem 文件", text: identityFilePathBinding)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .focused($focusedField, equals: .identityFilePath)

                    Button("选择…") {
                        choosePrivateKeyFile()
                    }
                    .controlSize(.small)
                }

                if let validation, !validation.isValid, let warning = validation.warningMessage {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                            .padding(.top, 1)

                        Text(warning)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 4)

                        if case .permissionsTooOpen(let expandedPath, _) = validation {
                            Button("修复权限") {
                                if store.fixPrivateKeyPermissions(atPath: expandedPath) {
                                    keyValidationRevision += 1
                                    updateDraft { $0.sshTestResult = nil }
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    .padding(7)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.orange.opacity(0.1))
                    )
                }
            }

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
                        .help("清除已保存的私钥口令（保存项目后生效）")
                    }
                }

                HStack(spacing: 5) {
                    Group {
                        if showPassphrase {
                            TextField(
                                draft.hasExistingSavedSecret ? "已保存口令，留空保持不变" : "无加密可留空",
                                text: passphraseInputBinding
                            )
                        } else {
                            SecureField(
                                draft.hasExistingSavedSecret ? "已保存口令，留空保持不变" : "无加密可留空",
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
        }
        .padding(9)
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
                fieldLabel("登录密码")
                HStack(spacing: 5) {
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
                    .focused($focusedField, equals: .password)

                    HoverIconButton(
                        systemName: showPassword ? "eye.slash" : "eye",
                        help: showPassword ? "隐藏密码" : "显示密码",
                        size: 11.5,
                        frameSize: 24
                    ) {
                        showPassword.toggle()
                    }
                }
            }

            HStack(alignment: .top, spacing: 5) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.top, 1)
                Text("密码仅安全存储在本机受保护凭据库中，不写入明文配置")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(9)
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
        let primaryEntries = Array(store.sshHostEntries.prefix(6))
        let overflowEntries = Array(store.sshHostEntries.dropFirst(6))

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: "terminal")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Text("快速选择（~/.ssh/config）")
                    .font(.system(size: 10.5))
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
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium, design: .monospaced))
                                .lineLimit(1)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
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
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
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
    private func sshTestResultBadge(_ result: SSHConnectionTestResult) -> some View {
        let status: (icon: String, color: Color, message: String, detail: String?) = {
            if result.reachable {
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
                            "SSH 连通正常（\(result.latencyMs)ms），目录已存在（暂未检测到 app.json / project.config.json，请确认编译产物路径）",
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
                        "SSH 连通正常（\(result.latencyMs)ms），远程目录尚未生成；仍可先保存，启动前请先在远程编译",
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
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: status.icon)
                    .font(.system(size: 11.5))
                    .foregroundStyle(status.color)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(status.message)
                        .font(.system(size: 11))
                        .foregroundStyle(status.color)
                        .fixedSize(horizontal: false, vertical: true)

                    if let detail = status.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 10.5))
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
                    .controlSize(.mini)
                }
            }
        }
        .padding(8)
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
        MiniBeamCard {
            VStack(alignment: .leading, spacing: 11) {
                SectionTitleRow(title: "本地目录与预览", icon: "folder.fill")

                VStack(alignment: .leading, spacing: 4) {
                    fieldLabel("项目名称")
                    TextField("填写远程目录后自动推断，或手动输入", text: nameBinding)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .focused($focusedField, equals: .name)
                }

                VStack(alignment: .leading, spacing: 4) {
                    fieldLabel("本地预览目录")
                    HStack(spacing: 6) {
                        TextField("~/MiniBeam/my-app", text: localPreviewPathBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .focused($focusedField, equals: .localPreviewPath)

                        Button("选择…") {
                            chooseLocalDirectory()
                        }
                        .controlSize(.small)
                    }

                    Text("默认存于可见目录 ~/MiniBeam，方便 Finder 与微信开发者工具打开")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()
                    .opacity(0.6)

                HStack(spacing: 8) {
                    Text("首次同步完成后自动打开微信开发者工具")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)

                    Spacer(minLength: 8)

                    Toggle("", isOn: autoOpenDevToolsBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Card 3: Advanced Options (Collapsible)

    private func advancedOptionsCard(_ draft: ProjectFormDraft) -> some View {
        let ruleCount = draft.ignoreRulesText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .count

        return MiniBeamCard {
            DisclosureGroup(isExpanded: isAdvancedExpandedBinding) {
                VStack(alignment: .leading, spacing: 10) {
                    Divider()
                        .opacity(0.6)
                        .padding(.top, 4)

                    VStack(alignment: .leading, spacing: 4) {
                        fieldLabel("同步模式")
                        Text("单向镜像（远程 → 本地，不修改服务器文件）")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(MiniBeamTheme.surfaceFill)
                            )
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        fieldLabel("忽略规则（每行一条）")
                        TextEditor(text: ignoreRulesBinding)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(height: 66)
                            .padding(4)
                            .focused($focusedField, equals: .ignoreRules)
                            .background(
                                RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                                    .fill(Color(nsColor: .textBackgroundColor))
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
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("高级选项")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("单向镜像 · \(ruleCount) 条忽略规则")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Bottom Bar

    private func bottomBar(_ draft: ProjectFormDraft) -> some View {
        HStack(spacing: 8) {
            Button(isGuidedFirstProject ? "稍后配置" : "取消") {
                store.cancelProjectForm()
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            if isEditing {
                Button("保存修改") {
                    save(startImmediately: false)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!isValid)
                .keyboardShortcut(focusedField == .ignoreRules ? nil : .defaultAction)
            } else {
                Button("仅保存") {
                    save(startImmediately: false)
                }
                .buttonStyle(.bordered)
                .disabled(!isValid)

                Button("保存并开始同步") {
                    save(startImmediately: true)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!isValid)
                .keyboardShortcut(focusedField == .ignoreRules ? nil : .defaultAction)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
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
                    if !isEditing && !draft.ignoreRulesManuallyEdited {
                        draft.ignoreRulesText = newFramework.defaultIgnoreRules.joined(separator: "\n")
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
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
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

    private func remotePathHintText(for framework: FrameworkType) -> String {
        switch framework {
        case .taro:
            return "Taro 编译产物通常位于 <项目目录>/dist"
        case .uniapp:
            return "Uni-app 微信小程序产物通常位于 <项目目录>/dist/dev/mp-weixin"
        case .native:
            return "原生小程序填写包含 app.json / project.config.json 的目录"
        case .custom:
            return "填写远程服务器上最终给微信开发者工具打开的编译产物目录"
        }
    }

    private func selectSSHHostEntry(_ entry: SSHHostEntry) {
        updateDraft { draft in
            draft.authMode = .sshConfig
            draft.remoteHost = entry.alias
            // ~/.ssh/config already carries User/Port for this alias; keep overrides empty.
            draft.remoteUsername = ""
            draft.remotePortText = ""
            draft.hasExistingSavedSecret = false
            draft.sshTestResult = nil
        }
    }

    private func shouldAutoParseImmediately(oldValue: String, newValue: String) -> Bool {
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, oldValue != newValue else { return false }

        // Single-character typing or deletion is deferred until blur/submit/test/save
        // so typing `root@1.2.3.4:2222` or `ssh dev-server` manually is never interrupted mid-keystroke.
        return !SSHInputParser.isSingleCharacterEdit(from: oldValue, to: newValue)
    }

    private func applySmartHostParseIfNeeded(showFeedback: Bool) {
        guard let draft = currentDraft else { return }
        let raw = draft.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        let parsed = SSHInputParser.parseConnectionInput(raw)
        let hostChanged = !parsed.host.isEmpty && parsed.host != raw
        let usernameExtracted = parsed.username != nil
        let portExtracted = parsed.port != nil

        guard hostChanged || usernameExtracted || portExtracted else { return }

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
            mutable.sshTestResult = nil
        }

        if showFeedback {
            var summary = parsed.host
            if let user = parsed.username {
                summary = "\(user)@\(summary)"
            }
            if let port = parsed.port {
                summary = "\(summary):\(port)"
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
        let distPath = draft.remoteDistPath.trimmingCharacters(in: .whitespacesAndNewlines)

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

    private func choosePrivateKeyFile() {
        let currentKeyPath = currentDraft?.identityFilePath.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let chosenPath: String? = store.withModalPanel {
            let panel = NSOpenPanel()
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

            if panel.runModal() == .OK {
                return panel.url?.path
            }
            return nil
        }

        if let chosenPath {
            let displayPath = abbreviatingHomeDirectory(chosenPath)
            updateDraft { draft in
                draft.identityFilePath = displayPath
                draft.sshTestResult = nil
            }
            keyValidationRevision += 1
        }
    }

    private func chooseLocalDirectory() {
        let currentPath = currentDraft?.localPreviewPath ?? ""
        let defaultBasePath = store.config.globalSettings.defaultLocalBaseDir
        let chosenPath: String? = store.withModalPanel {
            let panel = NSOpenPanel()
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

            if panel.runModal() == .OK {
                return panel.url?.path
            }
            return nil
        }

        if let chosenPath {
            let displayPath = abbreviatingHomeDirectory(chosenPath)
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

        let project = SyncProject(
            id: draft.projectID,
            name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
            framework: draft.framework,
            remote: remote,
            local: LocalConfig(
                previewPath: draft.localPreviewPath.trimmingCharacters(in: .whitespacesAndNewlines)
            ),
            syncOptions: SyncOptions(
                mode: .oneWayReplica,
                ignore: ignores,
                autoOpenDevTools: draft.autoOpenDevTools
            ),
            createdAt: draft.createdAt,
            updatedAt: Date()
        )
        store.saveProject(project, secretUpdate: secretUpdate, startImmediately: startImmediately)
    }
}
