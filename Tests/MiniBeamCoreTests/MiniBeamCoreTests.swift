import Darwin
import Foundation
import MiniBeamCore
import os
import Testing

// MARK: - Test Doubles

final class MockProcessRunner: ProcessRunning, Sendable {
    struct RecordedCall: Sendable, Equatable {
        let executable: String
        let arguments: [String]
        let extraEnvironment: [String: String]

        init(
            executable: String,
            arguments: [String],
            extraEnvironment: [String: String] = [:]
        ) {
            self.executable = executable
            self.arguments = arguments
            self.extraEnvironment = extraEnvironment
        }
    }

    private let callsLock = OSAllocatedUnfairLock(initialState: [RecordedCall]())
    private let handler: @Sendable (String, [String]) throws -> ProcessResult

    init(handler: @escaping @Sendable (String, [String]) throws -> ProcessResult) {
        self.handler = handler
    }

    var calls: [RecordedCall] {
        callsLock.withLock { $0 }
    }

    func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        logSource: String?,
        quietLog: Bool
    ) async throws -> ProcessResult {
        try await run(
            executable: executable,
            arguments: arguments,
            timeout: timeout,
            logSource: logSource,
            quietLog: quietLog,
            extraEnvironment: [:]
        )
    }

    func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        logSource: String?,
        quietLog: Bool,
        extraEnvironment: [String: String]
    ) async throws -> ProcessResult {
        callsLock.withLock {
            $0.append(
                RecordedCall(
                    executable: executable,
                    arguments: arguments,
                    extraEnvironment: extraEnvironment
                )
            )
        }
        return try handler(executable, arguments)
    }
}

// MARK: - Mutagen JSON & Status Tests

@Suite("MutagenService Tests")
struct MutagenServiceTests {
    @Test("Parses PascalCase and camelCase Mutagen JSON session payloads")
    func parsesMultipleCaseFormats() throws {
        let json = """
        [
          {
            "Identifier": "sync_abc123",
            "Name": "minibeam-12345678",
            "Status": "watching",
            "Paused": false,
            "Labels": { "minibeam-sig": "deadbeef" },
            "Alpha": { "Connected": true },
            "Beta": { "Connected": true },
            "SuccessfulCycles": 5
          },
          {
            "identifier": "sync_def456",
            "name": "minibeam-87654321",
            "status": "staging-beta",
            "paused": false,
            "labels": { "minibeam-sig": "cafebabe" },
            "alpha": { "connected": true },
            "beta": { "connected": true },
            "successfulCycles": 2
          }
        ]
        """

        let sessions = try MutagenService.parseSessionsJSON(json)
        #expect(sessions.count == 2)

        #expect(sessions[0].name == "minibeam-12345678")
        #expect(sessions[0].configSignature == "deadbeef")
        #expect(sessions[0].toSyncPhase() == .watching)
        #expect(sessions[0].successfulCycles == 5)

        #expect(sessions[1].name == "minibeam-87654321")
        #expect(sessions[1].toSyncPhase() == .syncing(detail: "传输文件"))
    }

    @Test("Handles empty or null Mutagen output gracefully")
    func parsesEmptyOutput() throws {
        #expect(try MutagenService.parseSessionsJSON("").isEmpty)
        #expect(try MutagenService.parseSessionsJSON("null").isEmpty)
        #expect(try MutagenService.parseSessionsJSON("[]").isEmpty)
    }

    @Test("Maps halted or errored session to error phase")
    func mapsHaltedSessionToError() {
        let halted = MutagenSessionInfo(
            identifier: "sync_1",
            name: "minibeam-11111111",
            status: "halted-on-root-emptied",
            paused: false
        )
        if case .error(.mutagenSessionHalted(let status, _)) = halted.toSyncPhase() {
            #expect(status == "halted-on-root-emptied")
        } else {
            Issue.record("Expected halted error phase")
        }
    }

    @Test("Falls back to default mutagen executable when custom binary path is missing, non-executable, or a directory")
    func fallsBackWhenCustomBinaryPathIsInvalid() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-mutagen-bin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let nonExecFile = tempDir.appendingPathComponent("not-executable")
        try Data("#!/bin/sh\necho 0.17.0\n".utf8).write(to: nonExecFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: nonExecFile.path)

        let execFile = tempDir.appendingPathComponent("custom-mutagen")
        try Data("#!/bin/sh\necho 0.17.6\n".utf8).write(to: execFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execFile.path)

        let runner = MockProcessRunner { executable, arguments in
            ProcessResult(executable: executable, arguments: arguments, exitCode: 0, stdout: "0.17.6", stderr: "")
        }

        // 1. Missing path -> falls back to "mutagen"
        let missingService = MutagenService(
            processRunner: runner,
            binaryPathProvider: { tempDir.appendingPathComponent("missing-mutagen").path }
        )
        _ = try await missingService.version()
        #expect(runner.calls[0].executable == "mutagen")

        // 2. Non-executable file -> falls back to "mutagen"
        let nonExecService = MutagenService(
            processRunner: runner,
            binaryPathProvider: { nonExecFile.path }
        )
        _ = try await nonExecService.version()
        #expect(runner.calls[1].executable == "mutagen")

        // 3. Directory path -> falls back to "mutagen"
        let dirService = MutagenService(
            processRunner: runner,
            binaryPathProvider: { tempDir.path }
        )
        _ = try await dirService.version()
        #expect(runner.calls[2].executable == "mutagen")

        // 4. Valid executable file -> uses expanded custom path
        let validService = MutagenService(
            processRunner: runner,
            binaryPathProvider: { execFile.path }
        )
        _ = try await validService.version()
        #expect(runner.calls[3].executable == execFile.path)
    }
}

// MARK: - SSH Config Parser & Service Tests

@Suite("SSHService & Config Parser Tests")
struct SSHTests {
    @Test("Parses ~/.ssh/config aliases while filtering wildcards and comments")
    func parsesSSHConfigAliases() {
        let config = """
        # Global defaults
        Host *
            ServerAliveInterval 60

        Host dev-cloud
            HostName 10.0.1.50
            User root
            Port 2222

        Host staging prod # inline comment
            HostName 192.168.1.20
            User ubuntu

        Host *.internal !bastion
            User ops
        """

        let parser = SSHConfigParser()
        let entries = parser.parseContent(config)

        #expect(entries.map(\.alias) == ["dev-cloud", "staging", "prod"])
        #expect(entries[0].subtitle == "root@10.0.1.50:2222")
        #expect(entries[1].subtitle == "ubuntu@192.168.1.20")
    }

    @Test("Detects missing remote directory via SSH exit code 42")
    func detectsMissingRemoteDirectory() async {
        let runner = MockProcessRunner { executable, arguments in
            #expect(executable == "ssh")
            #expect(arguments.contains("BatchMode=yes"))
            return ProcessResult(
                executable: "/usr/bin/ssh",
                arguments: arguments,
                exitCode: 42,
                stdout: "",
                stderr: ""
            )
        }

        let service = SSHService(processRunner: runner)
        let result = await service.testConnection(host: "dev-cloud", remotePath: "/app/dist")

        #expect(result.reachable == true)
        #expect(result.remoteDirectoryExists == false)
        #expect(result.error == .remoteDirectoryNotFound(host: "dev-cloud", path: "/app/dist"))
    }

    @Test("Classifies SSH permission denied errors")
    func classifiesSSHAuthError() {
        let error = SSHService.classifySSHError(
            host: "dev-cloud",
            stderr: "root@10.0.1.50: Permission denied (publickey,keyboard-interactive).",
            stdout: ""
        )
        if case .sshAuthFailed(let host, _) = error {
            #expect(host == "dev-cloud")
        } else {
            Issue.record("Expected sshAuthFailed, got \(error)")
        }
    }
}

// MARK: - WeChat CLI Tests

@Suite("WeChatDevToolsService Tests")
struct WeChatCLITests {
    @Test("Detects service port disabled in Chinese and English CLI messages")
    func detectsServicePortDisabled() async {
        let runner = MockProcessRunner { _, args in
            ProcessResult(
                executable: GlobalSettings.defaultWeChatCLIPath,
                arguments: args,
                exitCode: 1,
                stdout: "",
                stderr: "[error] 工具的服务端口已关闭。要使用命令行调用工具，请打开工具 -> 设置 -> 安全设置，将服务端口开启。"
            )
        }

        let service = WeChatDevToolsService(processRunner: runner)
        do {
            try await service.openProject(atPath: "~/MiniBeam/demo")
            Issue.record("Expected weChatServicePortDisabled")
        } catch let error as MiniBeamError {
            #expect(error == .weChatServicePortDisabled)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("Normalizes WeChat DevTools .app and CLI paths and resolves app bundle path")
    func normalizesWeChatPathsAndResolvesBundle() {
        #expect(
            GlobalSettings.normalizeWeChatCLIPath("")
                == GlobalSettings.defaultWeChatCLIPath
        )
        #expect(
            GlobalSettings.normalizeWeChatCLIPath("   \n ")
                == GlobalSettings.defaultWeChatCLIPath
        )
        #expect(
            GlobalSettings.normalizeWeChatCLIPath("/Applications/wechatwebdevtools.app")
                == "/Applications/wechatwebdevtools.app/Contents/MacOS/cli"
        )
        #expect(
            GlobalSettings.normalizeWeChatCLIPath("/Applications/wechatwebdevtools.app/")
                == "/Applications/wechatwebdevtools.app/Contents/MacOS/cli"
        )
        #expect(
            GlobalSettings.normalizeWeChatCLIPath("  /Users/dev/Tools/WeChat.app///  ")
                == "/Users/dev/Tools/WeChat.app/Contents/MacOS/cli"
        )
        #expect(
            GlobalSettings.normalizeWeChatCLIPath("/Applications/wechatwebdevtools.app/Contents/MacOS/cli")
                == "/Applications/wechatwebdevtools.app/Contents/MacOS/cli"
        )
        #expect(
            GlobalSettings.normalizeWeChatCLIPath("/usr/local/bin/wechat-cli")
                == "/usr/local/bin/wechat-cli"
        )

        let runner = MockProcessRunner { executable, args in
            ProcessResult(executable: executable, arguments: args, exitCode: 0, stdout: "", stderr: "")
        }

        let fromAppBundle = WeChatDevToolsService(
            processRunner: runner,
            cliPathProvider: { "/Users/dev/Apps/wechatwebdevtools.app/" }
        )
        #expect(fromAppBundle.resolvedCLIPath() == "/Users/dev/Apps/wechatwebdevtools.app/Contents/MacOS/cli")
        #expect(fromAppBundle.resolvedAppBundlePath() == "/Users/dev/Apps/wechatwebdevtools.app")

        let fromNonBundle = WeChatDevToolsService(
            processRunner: runner,
            cliPathProvider: { "/usr/local/bin/wechat-cli" }
        )
        #expect(fromNonBundle.resolvedCLIPath() == "/usr/local/bin/wechat-cli")
        #expect(fromNonBundle.resolvedAppBundlePath() == "/Applications/wechatwebdevtools.app")
    }
}

// MARK: - SyncCoordinator State Machine Tests

@Suite("SyncCoordinator Tests")
struct SyncCoordinatorTests {
    @Test("Recreates Mutagen session when project signature changes and auto-opens WeChat on first watching")
    func recreatesOnSignatureChangeAndAutoOpensWeChat() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let project = SyncProject(
            name: "TaroShop",
            framework: .taro,
            remote: RemoteConfig(host: "dev-box", distPath: "/workspace/dist"),
            local: LocalConfig(previewPath: tempDir.path),
            syncOptions: SyncOptions(ignore: [".git", "*.map"], autoOpenDevTools: true)
        )

        let sessionName = project.mutagenSessionName
        let currentSig = project.syncSignature
        let createdFlag = OSAllocatedUnfairLock(initialState: false)

        let runner = MockProcessRunner { executable, arguments in
            if executable == "ssh" {
                return ProcessResult(executable: "/usr/bin/ssh", arguments: arguments, exitCode: 0, stdout: "", stderr: "")
            }
            if executable == "mutagen" {
                if arguments == ["daemon", "start"] {
                    return ProcessResult(executable: "mutagen", arguments: arguments, exitCode: 0, stdout: "", stderr: "")
                }
                if arguments.starts(with: ["sync", "list"]) {
                    let isNew = createdFlag.withLock { $0 }
                    let json: String
                    if !isNew {
                        // Old session with outdated signature
                        json = """
                        [{"Identifier":"sync_old","Name":"\(sessionName)","Status":"watching","Paused":true,"Labels":{"minibeam-sig":"old-sig"}}]
                        """
                    } else {
                        json = """
                        [{"Identifier":"sync_new","Name":"\(sessionName)","Status":"watching","Paused":false,"Labels":{"minibeam-sig":"\(currentSig)"},"SuccessfulCycles":1}]
                        """
                    }
                    return ProcessResult(executable: "mutagen", arguments: arguments, exitCode: 0, stdout: json, stderr: "")
                }
                if arguments.starts(with: ["sync", "terminate"]) {
                    return ProcessResult(executable: "mutagen", arguments: arguments, exitCode: 0, stdout: "", stderr: "")
                }
                if arguments.starts(with: ["sync", "create"]) {
                    createdFlag.withLock { $0 = true }
                    return ProcessResult(executable: "mutagen", arguments: arguments, exitCode: 0, stdout: "", stderr: "")
                }
            }
            // WeChat CLI open
            return ProcessResult(executable: executable, arguments: arguments, exitCode: 0, stdout: "opened", stderr: "")
        }

        let coordinator = SyncCoordinator(
            mutagenService: MutagenService(processRunner: runner),
            sshService: SSHService(processRunner: runner),
            weChatService: WeChatDevToolsService(processRunner: runner),
            localDirectoryReadyCheck: { _ in true }
        )

        await coordinator.startProject(project)
        await coordinator.refreshStatuses(projects: [project])

        // Give async auto-open task a brief moment to run
        try await Task.sleep(nanoseconds: 100_000_000)

        let state = await coordinator.state(for: project.id)
        #expect(state.phase == .watching)
        #expect(state.pendingAutoOpenDevTools == false)

        let calls = runner.calls
        #expect(calls.contains { $0.executable == "mutagen" && $0.arguments == ["sync", "terminate", sessionName] })
        #expect(calls.contains { $0.executable == "mutagen" && $0.arguments.starts(with: ["sync", "create"]) })
        #expect(calls.contains { $0.arguments.starts(with: ["open", "--project"]) })
    }

    @Test("Aggregates global menu bar status by priority Error > Syncing > Watching > Idle")
    func aggregatesGlobalStatus() {
        let idle = ProjectRuntimeState(phase: .idle)
        let watching = ProjectRuntimeState(phase: .watching)
        let syncing = ProjectRuntimeState(phase: .syncing(detail: "传输文件"))
        let errored = ProjectRuntimeState(phase: .error(.mutagenNotFound))

        #expect(GlobalMenuBarStatus.aggregate(from: [idle]) == .idle)
        #expect(GlobalMenuBarStatus.aggregate(from: [idle, watching]) == .watching)
        #expect(GlobalMenuBarStatus.aggregate(from: [watching, syncing]) == .syncing)
        #expect(GlobalMenuBarStatus.aggregate(from: [watching, syncing, errored]) == .error)

        #expect(GlobalMenuBarStatus.idle.displayTitle == "空闲")
        #expect(GlobalMenuBarStatus.watching.displayTitle == "实时同步中")
        #expect(GlobalMenuBarStatus.syncing.displayTitle == "正在同步")
        #expect(GlobalMenuBarStatus.error.displayTitle == "存在异常")
    }

    @Test("Provides compact SyncPhase shortLabel and optional detailLabel")
    func syncPhaseLabelsAndDetails() {
        #expect(SyncPhase.idle.shortLabel == "已停止")
        #expect(SyncPhase.idle.detailLabel == nil)

        #expect(SyncPhase.prechecking.shortLabel == "检查中")
        #expect(SyncPhase.prechecking.detailLabel == "正在检查远程连接")

        #expect(SyncPhase.starting.shortLabel == "启动中")
        #expect(SyncPhase.starting.detailLabel == "正在建立同步通道")

        #expect(SyncPhase.syncing(detail: "传输文件").shortLabel == "同步中")
        #expect(SyncPhase.syncing(detail: "传输文件").detailLabel == "传输文件")
        #expect(SyncPhase.syncing(detail: "   ").detailLabel == nil)
        #expect(SyncPhase.syncing(detail: nil).detailLabel == nil)

        #expect(SyncPhase.watching.shortLabel == "实时同步")
        #expect(SyncPhase.watching.detailLabel == nil)

        #expect(SyncPhase.stopping.shortLabel == "停止中")
        #expect(SyncPhase.stopping.detailLabel == "正在停止同步")

        #expect(SyncPhase.error(.mutagenNotFound).shortLabel == "同步异常")
        #expect(SyncPhase.error(.mutagenNotFound).detailLabel == nil)
    }

    @Test("Formats bundled sync engine errors without Homebrew or Mutagen jargon")
    func userFriendlySyncEngineErrors() {
        let notFound = MiniBeamError.mutagenNotFound
        #expect(notFound.errorDescription == "内置同步引擎不可用，请重新安装 MiniBeam 应用。")
        #expect(notFound.recoverySuggestion == "请重新下载或重新构建完整的 MiniBeam.app 后再试。")
        #expect(!(notFound.errorDescription?.localizedCaseInsensitiveContains("homebrew") ?? false))
        #expect(!(notFound.recoverySuggestion?.localizedCaseInsensitiveContains("brew") ?? false))

        let daemonFailed = MiniBeamError.mutagenDaemonFailed("permission denied")
        #expect(daemonFailed.errorDescription == "同步服务启动失败：permission denied")

        let cmdFailed = MiniBeamError.mutagenCommandFailed(command: "sync create", message: "connection refused")
        #expect(cmdFailed.errorDescription == "同步操作失败：connection refused")
    }

    @Test("Passes custom SSH port to precheck and Mutagen endpoint during startProject")
    func passesCustomPortToSSHAndMutagen() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-port-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let project = SyncProject(
            name: "CustomPortApp",
            framework: .uniapp,
            remote: RemoteConfig(host: "root@10.20.30.40", port: 2222, distPath: "/workspace/shop/dist/dev/mp-weixin"),
            local: LocalConfig(previewPath: tempDir.path),
            syncOptions: SyncOptions(autoOpenDevTools: false)
        )

        let runner = MockProcessRunner { executable, arguments in
            if executable == "ssh" {
                // Exit 43: remote dir exists without config json yet; start should still proceed
                return ProcessResult(executable: "/usr/bin/ssh", arguments: arguments, exitCode: 43, stdout: "", stderr: "")
            }
            if executable == "mutagen" {
                if arguments.starts(with: ["sync", "list"]) {
                    return ProcessResult(executable: "mutagen", arguments: arguments, exitCode: 0, stdout: "[]", stderr: "")
                }
                return ProcessResult(executable: "mutagen", arguments: arguments, exitCode: 0, stdout: "", stderr: "")
            }
            return ProcessResult(executable: executable, arguments: arguments, exitCode: 0, stdout: "", stderr: "")
        }

        let coordinator = SyncCoordinator(
            mutagenService: MutagenService(processRunner: runner),
            sshService: SSHService(processRunner: runner),
            weChatService: WeChatDevToolsService(processRunner: runner)
        )

        await coordinator.startProject(project)

        let calls = runner.calls
        let sshCall = calls.first { $0.executable == "ssh" }
        #expect(sshCall != nil)
        if let sshArgs = sshCall?.arguments, let pIndex = sshArgs.firstIndex(of: "-p") {
            #expect(sshArgs.indices.contains(pIndex + 1))
            #expect(sshArgs[pIndex + 1] == "2222")
        } else {
            Issue.record("Expected -p 2222 in SSH precheck call")
        }

        let createCall = calls.first { $0.executable == "mutagen" && $0.arguments.starts(with: ["sync", "create"]) }
        #expect(createCall != nil)
        #expect(createCall?.arguments.contains("root@10.20.30.40:2222:/workspace/shop/dist/dev/mp-weixin") == true)
    }
}

// MARK: - AppConfig & RemoteConfig Codable & Endpoint Tests

@Suite("Config & Model Backward Compatibility Tests")
struct ConfigAndModelTests {
    @Test("Uses ~/MiniBeam as default local base directory and preserves custom paths on decode")
    func defaultLocalBaseDirAndDecodeCompatibility() throws {
        #expect(GlobalSettings.defaultLocalBaseDirectory == "~/MiniBeam")
        #expect(GlobalSettings().defaultLocalBaseDir == "~/MiniBeam")
        #expect(SyncProject.suggestedLocalPath(projectName: "demo-app", baseDir: "") == "~/MiniBeam/demo-app")

        let decoder = JSONDecoder()

        let missingDefaultsJSON = "{}"
        let decodedDefault = try decoder.decode(GlobalSettings.self, from: Data(missingDefaultsJSON.utf8))
        #expect(decodedDefault.defaultLocalBaseDir == "~/MiniBeam")
        #expect(decodedDefault.weChatCLIPath == GlobalSettings.defaultWeChatCLIPath)
        #expect(decodedDefault.quitBehavior == .ask)

        let customJSON = """
        {
          "weChatCLIPath": "/Applications/wechatwebdevtools.app",
          "defaultLocalBaseDir": "~/Work/CustomSyncDir",
          "quitBehavior": "keepRunning",
          "launchAtLogin": true
        }
        """
        let decodedCustom = try decoder.decode(GlobalSettings.self, from: Data(customJSON.utf8))
        #expect(decodedCustom.defaultLocalBaseDir == "~/Work/CustomSyncDir")
        #expect(decodedCustom.weChatCLIPath == "/Applications/wechatwebdevtools.app/Contents/MacOS/cli")
        #expect(decodedCustom.quitBehavior == .keepRunning)
        #expect(decodedCustom.launchAtLogin == true)
    }

    @Test("Decodes legacy AppConfig without hasCompletedOnboarding using !projects.isEmpty")
    func decodesLegacyAppConfig() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let emptyProjectsJSON = """
        {
          "schemaVersion": 1,
          "globalSettings": {
            "weChatCLIPath": "/Applications/wechatwebdevtools.app/Contents/MacOS/cli",
            "defaultLocalBaseDir": "~/MiniBeam",
            "quitBehavior": "ask",
            "launchAtLogin": false
          },
          "projects": []
        }
        """
        let emptyConfig = try decoder.decode(AppConfig.self, from: Data(emptyProjectsJSON.utf8))
        #expect(emptyConfig.hasCompletedOnboarding == false)
        #expect(emptyConfig.globalSettings.defaultLocalBaseDir == "~/MiniBeam")

        let existingProjectsJSON = """
        {
          "schemaVersion": 1,
          "globalSettings": {
            "weChatCLIPath": "/Applications/wechatwebdevtools.app/Contents/MacOS/cli",
            "defaultLocalBaseDir": "~/CustomMiniApps",
            "quitBehavior": "keepRunning",
            "launchAtLogin": true
          },
          "projects": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "name": "LegacyApp",
              "framework": "taro",
              "remote": {
                "host": "dev-cloud",
                "distPath": "/workspace/legacy/dist"
              },
              "local": {
                "previewPath": "~/CustomMiniApps/LegacyApp"
              },
              "syncOptions": {
                "mode": "one-way-replica",
                "ignore": [".git"],
                "autoOpenDevTools": true
              },
              "portForwards": [],
              "createdAt": "2026-01-01T00:00:00Z",
              "updatedAt": "2026-01-01T00:00:00Z"
            }
          ]
        }
        """
        let legacyConfig = try decoder.decode(AppConfig.self, from: Data(existingProjectsJSON.utf8))
        #expect(legacyConfig.hasCompletedOnboarding == true)
        #expect(legacyConfig.globalSettings.defaultLocalBaseDir == "~/CustomMiniApps")
        #expect(legacyConfig.projects.count == 1)
        #expect(legacyConfig.projects[0].remote.port == nil)
        #expect(legacyConfig.projects[0].remote.mutagenEndpoint == "dev-cloud:/workspace/legacy/dist")
    }

    @Test("Respects explicit hasCompletedOnboarding and round-trips port")
    func roundTripsAppConfigAndPort() throws {
        let project = SyncProject(
            name: "Mall",
            framework: .uniapp,
            remote: RemoteConfig(host: "root@1.2.3.4", port: 2222, distPath: "/workspace/dist"),
            local: LocalConfig(previewPath: "~/MiniBeam/Mall")
        )
        let config = AppConfig(projects: [project], hasCompletedOnboarding: false)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(config)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(AppConfig.self, from: data)

        #expect(decoded.hasCompletedOnboarding == false)
        #expect(decoded.projects.first?.remote.port == 2222)
        #expect(decoded.projects.first?.remote.mutagenEndpoint == "root@1.2.3.4:2222:/workspace/dist")

        let skippedConfig = AppConfig(projects: [], hasCompletedOnboarding: true)
        let skippedDecoded = try decoder.decode(AppConfig.self, from: try encoder.encode(skippedConfig))
        #expect(skippedDecoded.hasCompletedOnboarding == true)
    }

    @Test("Formats Mutagen endpoints for standard, custom port, and IPv6 hosts")
    func formatsMutagenEndpoints() {
        #expect(
            RemoteConfig(host: "dev-server", distPath: "/workspace/dist").mutagenEndpoint
                == "dev-server:/workspace/dist"
        )
        #expect(
            RemoteConfig(host: "root@1.2.3.4", port: 2222, distPath: "/workspace/dist").mutagenEndpoint
                == "root@1.2.3.4:2222:/workspace/dist"
        )
        #expect(
            RemoteConfig(host: "root@2001:db8::1", port: 2222, distPath: "/workspace/dist").mutagenEndpoint
                == "root@[2001:db8::1]:2222:/workspace/dist"
        )
        #expect(
            RemoteConfig(host: "2001:db8::1", port: nil, distPath: "/workspace/dist").mutagenEndpoint
                == "[2001:db8::1]:/workspace/dist"
        )
        #expect(
            RemoteConfig(host: "root@[2001:db8::1]", port: 2222, distPath: "/workspace/dist").mutagenEndpoint
                == "root@[2001:db8::1]:2222:/workspace/dist"
        )
        #expect(
            RemoteConfig(host: "root@1.2.3.4", port: 70000, distPath: "/workspace/dist").mutagenEndpoint
                == "root@1.2.3.4:/workspace/dist"
        )
        #expect(RemoteConfig(host: "root@1.2.3.4", port: 0, distPath: "/workspace/dist").validPort == nil)
    }

    @Test("Includes custom port in syncSignature while preserving nil-port signature")
    func syncSignatureReflectsPortChanges() {
        let base = SyncProject(
            name: "App",
            remote: RemoteConfig(host: "root@1.2.3.4", port: nil, distPath: "/workspace/dist"),
            local: LocalConfig(previewPath: "/tmp/minibeam-app")
        )
        let invalidPort = SyncProject(
            id: base.id,
            name: "App",
            remote: RemoteConfig(host: "root@1.2.3.4", port: 0, distPath: "/workspace/dist"),
            local: LocalConfig(previewPath: "/tmp/minibeam-app")
        )
        let port2222 = SyncProject(
            id: base.id,
            name: "App",
            remote: RemoteConfig(host: "root@1.2.3.4", port: 2222, distPath: "/workspace/dist"),
            local: LocalConfig(previewPath: "/tmp/minibeam-app")
        )
        let port2223 = SyncProject(
            id: base.id,
            name: "App",
            remote: RemoteConfig(host: "root@1.2.3.4", port: 2223, distPath: "/workspace/dist"),
            local: LocalConfig(previewPath: "/tmp/minibeam-app")
        )

        #expect(base.syncSignature == invalidPort.syncSignature)
        #expect(base.syncSignature != port2222.syncSignature)
        #expect(port2222.syncSignature != port2223.syncSignature)
    }
}

// MARK: - SSHInputParser Tests

@Suite("SSHInputParser Tests")
struct SSHInputParserTests {
    @Test("Parses pasted SSH commands with flags, ports, and users")
    func parsesSSHCommands() {
        let a = SSHInputParser.parseHostInput("ssh -p 2222 root@192.168.1.10")
        #expect(a.host == "root@192.168.1.10")
        #expect(a.port == 2222)

        let b = SSHInputParser.parseHostInput("ssh root@192.168.1.10 -p 2222")
        #expect(b.host == "root@192.168.1.10")
        #expect(b.port == 2222)

        let c = SSHInputParser.parseHostInput("ssh -p2222 root@192.168.1.10")
        #expect(c.host == "root@192.168.1.10")
        #expect(c.port == 2222)

        let d = SSHInputParser.parseHostInput("ssh dev-server")
        #expect(d.host == "dev-server")
        #expect(d.port == nil)

        let e = SSHInputParser.parseHostInput("ssh -i ~/.ssh/id_ed25519 -o StrictHostKeyChecking=no -p 2200 ubuntu@10.0.0.5")
        #expect(e.host == "ubuntu@10.0.0.5")
        #expect(e.port == 2200)

        let f = SSHInputParser.parseHostInput("ssh -l deploy -p 2222 10.0.0.8")
        #expect(f.host == "deploy@10.0.0.8")
        #expect(f.port == 2222)

        let g = SSHInputParser.parseHostInput("$ ssh -p 2222 root@192.168.1.10")
        #expect(g.host == "root@192.168.1.10")
        #expect(g.port == 2222)

        let h = SSHInputParser.parseHostInput("`ssh -p 2222 root@192.168.1.10`")
        #expect(h.host == "root@192.168.1.10")
        #expect(h.port == 2222)
    }

    @Test("Parses host:port, ssh:// URIs, aliases, and IPv6 safely")
    func parsesHostPortAndIPv6() {
        let a = SSHInputParser.parseHostInput("root@192.168.1.10:2222")
        #expect(a.host == "root@192.168.1.10")
        #expect(a.port == 2222)

        let b = SSHInputParser.parseHostInput("dev-server")
        #expect(b.host == "dev-server")
        #expect(b.port == nil)

        let c = SSHInputParser.parseHostInput("ssh://root@192.168.1.10:2222")
        #expect(c.host == "root@192.168.1.10")
        #expect(c.port == 2222)

        let d = SSHInputParser.parseHostInput("root@[2001:db8::1]:2222")
        #expect(d.host == "root@2001:db8::1")
        #expect(d.port == 2222)

        let e = SSHInputParser.parseHostInput("[2001:db8::1]:2222")
        #expect(e.host == "2001:db8::1")
        #expect(e.port == 2222)

        let f = SSHInputParser.parseHostInput("[2001:db8::1]")
        #expect(f.host == "2001:db8::1")
        #expect(f.port == nil)

        let g = SSHInputParser.parseHostInput("2001:db8::1")
        #expect(g.host == "2001:db8::1")
        #expect(g.port == nil)

        let h = SSHInputParser.parseHostInput("root@2001:db8::1")
        #expect(h.host == "root@2001:db8::1")
        #expect(h.port == nil)
    }

    @Test("Ignores invalid port numbers without corrupting host input")
    func handlesInvalidPortsSafely() {
        let tooHigh = SSHInputParser.parseHostInput("root@192.168.1.10:70000")
        #expect(tooHigh.host == "root@192.168.1.10:70000")
        #expect(tooHigh.port == nil)

        let zeroPort = SSHInputParser.parseHostInput("root@192.168.1.10:0")
        #expect(zeroPort.host == "root@192.168.1.10:0")
        #expect(zeroPort.port == nil)

        let alphaPort = SSHInputParser.parseHostInput("root@192.168.1.10:abc")
        #expect(alphaPort.host == "root@192.168.1.10:abc")
        #expect(alphaPort.port == nil)

        let sshBadPort = SSHInputParser.parseHostInput("ssh -p 99999 root@192.168.1.10")
        #expect(sshBadPort.host == "root@192.168.1.10")
        #expect(sshBadPort.port == nil)

        let loneSSH = SSHInputParser.parseHostInput("ssh")
        #expect(loneSSH.host == "ssh")
        #expect(loneSSH.port == nil)
    }

    @Test("Infers project names from remote dist paths while skipping generic build segments")
    func infersProjectNameFromRemotePath() {
        #expect(SSHInputParser.inferProjectName(fromRemotePath: "/workspace/mall-miniapp/dist/dev/mp-weixin") == "mall-miniapp")
        #expect(SSHInputParser.inferProjectName(fromRemotePath: "/home/dev/my-shop/dist") == "my-shop")
        #expect(SSHInputParser.inferProjectName(fromRemotePath: "/workspace/shop/unpackage/dist/build/mp-weixin/") == "shop")
        #expect(SSHInputParser.inferProjectName(fromRemotePath: "/srv/wechat-crm/miniprogram") == "wechat-crm")
        #expect(SSHInputParser.inferProjectName(fromRemotePath: "/workspace/taro-mall/dist/weapp") == "taro-mall")
        #expect(SSHInputParser.inferProjectName(fromRemotePath: "/workspace/my-app/build/release/output") == "my-app")
        #expect(SSHInputParser.inferProjectName(fromRemotePath: "/workspace/native-shop") == "native-shop")
        #expect(SSHInputParser.inferProjectName(fromRemotePath: "/home/dev/dist") == nil)
        #expect(SSHInputParser.inferProjectName(fromRemotePath: "/dist") == nil)
        #expect(SSHInputParser.inferProjectName(fromRemotePath: "/") == nil)
        #expect(SSHInputParser.inferProjectName(fromRemotePath: "   ") == nil)
    }
}

// MARK: - Enhanced SSH Probing Tests

@Suite("Enhanced SSHService Tests")
struct EnhancedSSHServiceTests {
    @Test("Passes -p flag for valid port and omits for nil or invalid port")
    func passesPortFlagCorrectly() async {
        let runner = MockProcessRunner { _, arguments in
            ProcessResult(executable: "/usr/bin/ssh", arguments: arguments, exitCode: 0, stdout: "", stderr: "")
        }
        let service = SSHService(processRunner: runner)

        let resValid = await service.testConnection(host: "root@[2001:db8::1]", port: 2222, remotePath: "/workspace/dist/")
        #expect(resValid.reachable == true)
        #expect(resValid.remoteDirectoryExists == true)
        #expect(resValid.hasMiniProgramConfig == true)
        #expect(resValid.error == nil)

        let firstCallArgs = runner.calls[0].arguments
        if let pIdx = firstCallArgs.firstIndex(of: "-p") {
            #expect(firstCallArgs[pIdx + 1] == "2222")
        } else {
            Issue.record("Expected -p 2222 in SSH args")
        }
        // Bracketed IPv6 should be normalized for OpenSSH
        #expect(firstCallArgs.contains("root@2001:db8::1"))
        // Remote command should check project.config.json and app.json without double slash
        let command = firstCallArgs.last ?? ""
        #expect(command.contains("/workspace/dist/project.config.json"))
        #expect(command.contains("/workspace/dist/app.json"))
        #expect(!command.contains("/workspace/dist//"))

        _ = await service.testConnection(host: "dev-box", port: nil, remotePath: nil)
        #expect(!runner.calls[1].arguments.contains("-p"))

        _ = await service.testConnection(host: "dev-box", port: 99999, remotePath: nil)
        #expect(!runner.calls[2].arguments.contains("-p"))
    }

    @Test("Handles exit code 43 as existing directory without mini program config")
    func handlesDirectoryWithoutMiniProgramConfig() async throws {
        let runner = MockProcessRunner { _, arguments in
            ProcessResult(executable: "/usr/bin/ssh", arguments: arguments, exitCode: 43, stdout: "", stderr: "")
        }
        let service = SSHService(processRunner: runner)

        let result = await service.testConnection(host: "dev-box", port: 2222, remotePath: "/workspace/dist")
        #expect(result.reachable == true)
        #expect(result.remoteDirectoryExists == true)
        #expect(result.hasMiniProgramConfig == false)
        #expect(result.error == nil)

        // verifyRemoteDirectory should succeed when directory exists (even if config JSON not yet generated)
        try await service.verifyRemoteDirectory(host: "dev-box", port: 2222, path: "/workspace/dist")
    }
}

// MARK: - Bundled Mutagen Discovery, Isolation & Diagnostics Tests

@Suite("Bundled Mutagen Discovery & Isolation Tests")
struct BundledMutagenTests {
    private func makeExecutableFile(at url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("#!/bin/sh\necho 0.18.1\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    @Test("Resolves Mutagen in strict priority order: custom > bundled > system > missing")
    func resolvesMutagenByPriorityOrder() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-priority-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let customBin = tempDir.appendingPathComponent("custom/mutagen")
        let bundledBin = tempDir.appendingPathComponent("MiniBeam.app/Contents/Resources/bin/mutagen")
        let systemBinDir = tempDir.appendingPathComponent("homebrew/bin", isDirectory: true)
        let systemBin = systemBinDir.appendingPathComponent("mutagen")

        try makeExecutableFile(at: customBin)
        try makeExecutableFile(at: bundledBin)
        try makeExecutableFile(at: systemBin)

        let resolverWithSystem = EnvironmentResolver(
            searchPaths: [systemBinDir.path],
            includeProcessPath: false
        )
        let resolverWithoutSystem = EnvironmentResolver(
            searchPaths: [],
            includeProcessPath: false
        )

        // 1. All three exist -> custom wins
        let resCustom = resolverWithSystem.resolveMutagen(
            customPath: customBin.path,
            bundledPath: bundledBin.path
        )
        #expect(resCustom == MutagenResolution(source: .custom, path: customBin.path))
        #expect(resCustom.isAvailable == true)

        // 2. No custom -> bundled wins over system
        let resBundled = resolverWithSystem.resolveMutagen(
            customPath: nil,
            bundledPath: bundledBin.path
        )
        #expect(resBundled == MutagenResolution(source: .bundled, path: bundledBin.path))
        #expect(resBundled.isAvailable == true)

        // 3. No custom & no bundled -> system wins
        let resSystem = resolverWithSystem.resolveMutagen(
            customPath: nil,
            bundledPath: nil
        )
        #expect(resSystem == MutagenResolution(source: .system, path: systemBin.path))
        #expect(resSystem.isAvailable == true)

        // 4. None available -> missing
        let resMissing = resolverWithoutSystem.resolveMutagen(
            customPath: nil,
            bundledPath: nil
        )
        #expect(resMissing == MutagenResolution(source: .missing, path: nil))
        #expect(resMissing.isAvailable == false)

        // 5. Display labels
        #expect(MutagenSource.custom.displayTitle == "自定义路径")
        #expect(MutagenSource.bundled.displayTitle == "内置精简引擎")
        #expect(MutagenSource.system.displayTitle == "系统已安装")
        #expect(MutagenSource.missing.displayTitle == "未安装")
    }

    @Test("Falls back cleanly when bundled path is missing, non-executable, or a directory")
    func fallsBackWhenBundledPathInvalid() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-bundled-fallback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let nonExecBundled = tempDir.appendingPathComponent("bin/mutagen-nonexec")
        try FileManager.default.createDirectory(
            at: nonExecBundled.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("#!/bin/sh\necho 0.18.1\n".utf8).write(to: nonExecBundled)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: nonExecBundled.path)

        let systemBinDir = tempDir.appendingPathComponent("sysbin", isDirectory: true)
        let systemBin = systemBinDir.appendingPathComponent("mutagen")
        try makeExecutableFile(at: systemBin)

        let resolverWithSystem = EnvironmentResolver(
            searchPaths: [systemBinDir.path],
            includeProcessPath: false
        )
        let resolverNoSystem = EnvironmentResolver(
            searchPaths: [],
            includeProcessPath: false
        )
        let runner = MockProcessRunner { executable, arguments in
            ProcessResult(executable: executable, arguments: arguments, exitCode: 0, stdout: "0.18.1", stderr: "")
        }

        // Missing bundled -> falls back to system and runs "mutagen" without isolated data dir
        let missingBundledService = MutagenService(
            processRunner: runner,
            environmentResolver: resolverWithSystem,
            bundledMutagenPath: tempDir.appendingPathComponent("missing/mutagen").path,
            bundledDataDirectory: tempDir.appendingPathComponent("isolated-data").path
        )
        #expect(missingBundledService.resolvedSource() == .system)
        #expect(missingBundledService.resolvedBinaryPath() == systemBin.path)
        _ = try await missingBundledService.version()
        #expect(runner.calls[0].executable == "mutagen")
        #expect(runner.calls[0].extraEnvironment.isEmpty)

        // Non-executable bundled -> falls back to system
        let nonExecService = MutagenService(
            processRunner: runner,
            environmentResolver: resolverWithSystem,
            bundledMutagenPath: nonExecBundled.path,
            bundledDataDirectory: tempDir.appendingPathComponent("isolated-data").path
        )
        #expect(nonExecService.resolvedSource() == .system)

        // Directory as bundled path -> falls back to missing when no system binary exists
        let dirBundledService = MutagenService(
            processRunner: runner,
            environmentResolver: resolverNoSystem,
            bundledMutagenPath: tempDir.path,
            bundledDataDirectory: tempDir.appendingPathComponent("isolated-data").path
        )
        #expect(dirBundledService.resolvedSource() == .missing)
        #expect(dirBundledService.resolvedBinaryPath() == nil)
    }

    @Test("Passes isolated MUTAGEN_DATA_DIRECTORY only when running bundled Mutagen")
    func isolatesMutagenDataDirectoryForBundledEngine() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-isolation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let customBin = tempDir.appendingPathComponent("custom/mutagen")
        let bundledBin = tempDir.appendingPathComponent("MiniBeam.app/Contents/Resources/bin/mutagen")
        let isolatedDataDir = tempDir.appendingPathComponent("minibeam-mutagen-data").path
        try makeExecutableFile(at: customBin)
        try makeExecutableFile(at: bundledBin)

        let resolver = EnvironmentResolver(searchPaths: [], includeProcessPath: false)
        let runner = MockProcessRunner { executable, arguments in
            let stdout = arguments.starts(with: ["sync", "list"]) ? "[]" : "0.18.1"
            return ProcessResult(executable: executable, arguments: arguments, exitCode: 0, stdout: stdout, stderr: "")
        }

        // Bundled active -> absolute bundled executable + MUTAGEN_DATA_DIRECTORY set
        let bundledService = MutagenService(
            processRunner: runner,
            environmentResolver: resolver,
            binaryPathProvider: { nil },
            bundledMutagenPath: bundledBin.path,
            bundledDataDirectory: isolatedDataDir
        )
        #expect(bundledService.resolvedSource() == .bundled)
        _ = try await bundledService.version()
        try await bundledService.ensureDaemonRunning()
        _ = try await bundledService.listManagedSessions()

        #expect(runner.calls.count == 3)
        for call in runner.calls {
            #expect(call.executable == bundledBin.path)
            #expect(call.extraEnvironment["MUTAGEN_DATA_DIRECTORY"] == isolatedDataDir)
        }

        // Custom overrides bundled -> runs custom absolute path WITHOUT isolated MUTAGEN_DATA_DIRECTORY
        let customService = MutagenService(
            processRunner: runner,
            environmentResolver: resolver,
            binaryPathProvider: { customBin.path },
            bundledMutagenPath: bundledBin.path,
            bundledDataDirectory: isolatedDataDir
        )
        #expect(customService.resolvedSource() == .custom)
        _ = try await customService.version()
        #expect(runner.calls[3].executable == customBin.path)
        #expect(runner.calls[3].extraEnvironment["MUTAGEN_DATA_DIRECTORY"] == nil)
    }

    @Test("EnvironmentResolver and SystemProcessRunner propagate extraEnvironment and override inherited vars")
    func propagatesExtraEnvironmentToChildProcess() async throws {
        let resolver = EnvironmentResolver()
        let env = resolver.buildEnvironment(
            base: ["MUTAGEN_DATA_DIRECTORY": "/tmp/user-mutagen", "PATH": "/usr/bin:/bin"],
            extraEnvironment: ["MUTAGEN_DATA_DIRECTORY": "/tmp/minibeam-isolated"]
        )
        #expect(env["MUTAGEN_DATA_DIRECTORY"] == "/tmp/minibeam-isolated")

        let systemRunner = SystemProcessRunner(environmentResolver: resolver)
        let result = try await systemRunner.run(
            executable: "/bin/sh",
            arguments: ["-c", "printf '%s' \"$MUTAGEN_DATA_DIRECTORY\""],
            timeout: 5,
            extraEnvironment: ["MUTAGEN_DATA_DIRECTORY": "/tmp/minibeam-child-check"]
        )
        #expect(result.succeeded)
        #expect(result.stdout == "/tmp/minibeam-child-check")
    }

    @Test("DiagnosticsService reports accurate mutagenSource for bundled, custom, system, and missing")
    func diagnosticsReportsMutagenSource() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-diag-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bundledBin = tempDir.appendingPathComponent("Resources/bin/mutagen")
        let customBin = tempDir.appendingPathComponent("custom/mutagen")
        let systemBinDir = tempDir.appendingPathComponent("sys/bin", isDirectory: true)
        let systemBin = systemBinDir.appendingPathComponent("mutagen")
        try makeExecutableFile(at: bundledBin)
        try makeExecutableFile(at: customBin)
        try makeExecutableFile(at: systemBin)

        let runner = MockProcessRunner { executable, arguments in
            ProcessResult(executable: executable, arguments: arguments, exitCode: 0, stdout: "0.18.1\n", stderr: "")
        }
        let weChat = WeChatDevToolsService(processRunner: runner, cliPathProvider: { "/nonexistent/cli" })

        // 1. Bundled
        let bundledDiag = await DiagnosticsService(
            mutagenService: MutagenService(
                processRunner: runner,
                environmentResolver: EnvironmentResolver(searchPaths: [systemBinDir.path], includeProcessPath: false),
                bundledMutagenPath: bundledBin.path
            ),
            weChatService: weChat
        ).runCheck()
        #expect(bundledDiag.mutagenInstalled == true)
        #expect(bundledDiag.mutagenSource == .bundled)
        #expect(bundledDiag.mutagenPath == bundledBin.path)
        #expect(bundledDiag.mutagenVersion == "0.18.1")

        // 2. Custom
        let customDiag = await DiagnosticsService(
            mutagenService: MutagenService(
                processRunner: runner,
                environmentResolver: EnvironmentResolver(searchPaths: [systemBinDir.path], includeProcessPath: false),
                binaryPathProvider: { customBin.path },
                bundledMutagenPath: bundledBin.path
            ),
            weChatService: weChat
        ).runCheck()
        #expect(customDiag.mutagenInstalled == true)
        #expect(customDiag.mutagenSource == .custom)
        #expect(customDiag.mutagenPath == customBin.path)

        // 3. System
        let systemDiag = await DiagnosticsService(
            mutagenService: MutagenService(
                processRunner: runner,
                environmentResolver: EnvironmentResolver(searchPaths: [systemBinDir.path], includeProcessPath: false),
                bundledMutagenPath: nil
            ),
            weChatService: weChat
        ).runCheck()
        #expect(systemDiag.mutagenInstalled == true)
        #expect(systemDiag.mutagenSource == .system)
        #expect(systemDiag.mutagenPath == systemBin.path)

        // 4. Missing
        let missingDiag = await DiagnosticsService(
            mutagenService: MutagenService(
                processRunner: runner,
                environmentResolver: EnvironmentResolver(searchPaths: [], includeProcessPath: false),
                bundledMutagenPath: nil
            ),
            weChatService: weChat
        ).runCheck()
        #expect(missingDiag.mutagenInstalled == false)
        #expect(missingDiag.mutagenSource == .missing)
        #expect(missingDiag.mutagenPath == nil)
        #expect(missingDiag.mutagenVersion == nil)
    }
}

// MARK: - SSH Auth Core Tests (Models, Parser, CredentialStore, RuntimeManager, Services)

@Suite("SSH Auth Models & Input Parser Tests")
struct SSHAuthModelsAndParserTests {
    @Test("Decodes legacy RemoteConfig JSON without new auth fields and round-trips new fields")
    func backwardCompatibleRemoteConfigCodable() throws {
        let legacyJSON = """
        {
          "host": "dev-cloud",
          "distPath": "/workspace/dist"
        }
        """
        let legacy = try JSONDecoder().decode(RemoteConfig.self, from: Data(legacyJSON.utf8))
        #expect(legacy.host == "dev-cloud")
        #expect(legacy.username == nil)
        #expect(legacy.port == nil)
        #expect(legacy.authMode == .sshConfig)
        #expect(legacy.identityFilePath == nil)
        #expect(legacy.distPath == "/workspace/dist")
        #expect(legacy.needsManagedSSHConfig == false)
        #expect(legacy.effectiveUserHost == "dev-cloud")
        #expect(legacy.displayEndpoint == "dev-cloud:/workspace/dist")

        let modern = RemoteConfig(
            host: "192.168.1.50",
            username: "deploy",
            port: 2222,
            authMode: .privateKey,
            identityFilePath: "~/.ssh/deploy key",
            distPath: "/srv/app/dist"
        )
        let encoded = try JSONEncoder().encode(modern)
        let decoded = try JSONDecoder().decode(RemoteConfig.self, from: encoded)
        #expect(decoded == modern)
        #expect(decoded.trimmedUsername == "deploy")
        #expect(decoded.trimmedIdentityFilePath == "~/.ssh/deploy key")
        #expect(decoded.expandedIdentityFilePath == ("~/.ssh/deploy key" as NSString).expandingTildeInPath)
        #expect(decoded.effectiveUserHost == "deploy@192.168.1.50")
        #expect(decoded.displayEndpoint == "deploy@192.168.1.50:2222:/srv/app/dist")
        #expect(decoded.needsManagedSSHConfig == true)
    }

    @Test("Computes effectiveUserHost, managedHostAlias, needsManagedSSHConfig, and syncSignature accurately")
    func remoteConfigHelpersAndSignature() {
        let projectID = UUID(uuidString: "A1B2C3D4-1111-2222-3333-444455556666")!

        // Inline user@host takes precedence over separate username
        let inlineUser = RemoteConfig(host: "root@10.0.0.1", username: "ubuntu", port: 22, authMode: .sshConfig, distPath: "/dist")
        #expect(inlineUser.effectiveUserHost == "root@10.0.0.1")
        #expect(inlineUser.effectiveUsername == "root")
        #expect(inlineUser.bareHostName == "10.0.0.1")
        #expect(inlineUser.needsManagedSSHConfig == false)

        // Separate username without @ triggers managed SSH config
        let separateUser = RemoteConfig(host: "10.0.0.1", username: "ubuntu", port: 2200, authMode: .sshConfig, distPath: "/dist")
        #expect(separateUser.effectiveUserHost == "ubuntu@10.0.0.1")
        #expect(separateUser.needsManagedSSHConfig == true)
        #expect(separateUser.managedHostAlias(for: projectID) == "minibeam-host-a1b2c3d4")
        #expect(separateUser.mutagenEndpoint(for: projectID) == "minibeam-host-a1b2c3d4:/dist")

        // Legacy syncSignature stays identical when username/authMode/identityFilePath are defaults
        let legacyBase = SyncProject(
            id: projectID,
            name: "Demo",
            remote: RemoteConfig(host: "dev-box", distPath: "/app/dist"),
            local: LocalConfig(previewPath: "/tmp/demo")
        )
        let explicitDefaults = SyncProject(
            id: projectID,
            name: "Demo",
            remote: RemoteConfig(host: "dev-box", username: "   ", port: nil, authMode: .sshConfig, identityFilePath: "", distPath: "/app/dist"),
            local: LocalConfig(previewPath: "/tmp/demo")
        )
        #expect(legacyBase.syncSignature == explicitDefaults.syncSignature)

        // Changing username, authMode, or identityFilePath updates syncSignature
        let withUser = SyncProject(
            id: projectID,
            name: "Demo",
            remote: RemoteConfig(host: "dev-box", username: "root", distPath: "/app/dist"),
            local: LocalConfig(previewPath: "/tmp/demo")
        )
        let withPassword = SyncProject(
            id: projectID,
            name: "Demo",
            remote: RemoteConfig(host: "dev-box", username: "root", authMode: .password, distPath: "/app/dist"),
            local: LocalConfig(previewPath: "/tmp/demo")
        )
        let withKey = SyncProject(
            id: projectID,
            name: "Demo",
            remote: RemoteConfig(host: "dev-box", username: "root", authMode: .privateKey, identityFilePath: "~/.ssh/id_ed25519", distPath: "/app/dist"),
            local: LocalConfig(previewPath: "/tmp/demo")
        )

        #expect(legacyBase.syncSignature != withUser.syncSignature)
        #expect(withUser.syncSignature != withPassword.syncSignature)
        #expect(withPassword.syncSignature != withKey.syncSignature)
    }

    @Test("SSHInputParser.parseConnectionInput extracts username, host, and port across formats")
    func parsesConnectionInputs() {
        #expect(
            SSHInputParser.parseConnectionInput("ssh -p 2222 root@192.168.1.10")
                == ParsedSSHInput(username: "root", host: "192.168.1.10", port: 2222)
        )
        #expect(
            SSHInputParser.parseConnectionInput("ssh -l ubuntu -p 2200 10.0.0.5")
                == ParsedSSHInput(username: "ubuntu", host: "10.0.0.5", port: 2200)
        )
        #expect(
            SSHInputParser.parseConnectionInput("root@192.168.1.10:2222")
                == ParsedSSHInput(username: "root", host: "192.168.1.10", port: 2222)
        )
        #expect(
            SSHInputParser.parseConnectionInput("ssh://root@192.168.1.10:2222")
                == ParsedSSHInput(username: "root", host: "192.168.1.10", port: 2222)
        )
        #expect(
            SSHInputParser.parseConnectionInput("dev-server")
                == ParsedSSHInput(username: nil, host: "dev-server", port: nil)
        )
        #expect(
            SSHInputParser.parseConnectionInput("root@[2001:db8::1]:2222")
                == ParsedSSHInput(username: "root", host: "2001:db8::1", port: 2222)
        )
        #expect(
            SSHInputParser.parseConnectionInput("   ")
                == ParsedSSHInput(username: nil, host: "", port: nil)
        )
    }
}

@Suite("CredentialStore & SSHAskpassCLI Tests")
struct CredentialStoreTests {
    @Test("Encrypts, persists, loads, checks, and deletes secrets with strict POSIX permissions")
    func roundTripsEncryptedCredentials() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-cred-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = CredentialStore(directoryURL: tempDir)
        let projectID = UUID()
        let key = CredentialStore.secretKey(for: projectID)
        let secret = "S3cr3t!Pass#2026\nwith-special'chars\""

        #expect(store.hasSecret(for: key) == false)
        #expect(store.loadSecret(for: key) == nil)

        try store.saveSecret(secret, for: key)
        #expect(store.hasSecret(for: key) == true)
        #expect(store.loadSecret(for: key) == secret)

        // Fresh instance pointing to the same directory simulates a separate askpass subprocess
        let crossProcessStore = CredentialStore(directoryURL: tempDir)
        #expect(crossProcessStore.loadSecret(for: key) == secret)

        // Verify vault file is encrypted (does not contain plaintext secret) and has 0600 permissions
        let vaultPath = tempDir.appendingPathComponent("vault.enc").path
        let keyPath = tempDir.appendingPathComponent(".vault.key").path
        let rawVault = try Data(contentsOf: URL(fileURLWithPath: vaultPath))
        #expect(rawVault.range(of: Data("S3cr3t!Pass".utf8)) == nil)

        let dirPerms = (try FileManager.default.attributesOfItem(atPath: tempDir.path)[.posixPermissions] as? NSNumber)?.uint16Value
        let vaultPerms = (try FileManager.default.attributesOfItem(atPath: vaultPath)[.posixPermissions] as? NSNumber)?.uint16Value
        let keyPerms = (try FileManager.default.attributesOfItem(atPath: keyPath)[.posixPermissions] as? NSNumber)?.uint16Value
        #expect((dirPerms ?? 0) & 0o777 == 0o700)
        #expect((vaultPerms ?? 0) & 0o777 == 0o600)
        #expect((keyPerms ?? 0) & 0o777 == 0o600)

        // Delete removes secret cleanly
        store.deleteSecret(for: key)
        #expect(store.hasSecret(for: key) == false)
        #expect(store.loadSecret(for: key) == nil)
    }

    @Test("SSHAskpassCLI handles normal launch vs --ssh-askpass mode accurately")
    func handlesAskpassCLIArguments() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-askpass-cli-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = CredentialStore(directoryURL: tempDir)
        try store.saveSecret("my-vault-pass", for: "project-abc")

        // Normal GUI launch returns nil
        #expect(SSHAskpassCLI.runIfRequested(arguments: ["MiniBeam"], credentialStore: store) == nil)

        // Valid askpass request prints secret and returns 0
        var printed: [String] = []
        let okCode = SSHAskpassCLI.runIfRequested(
            arguments: ["MiniBeam", "--ssh-askpass", "project-abc"],
            credentialStore: store,
            output: { printed.append($0) }
        )
        #expect(okCode == 0)
        #expect(printed == ["my-vault-pass"])

        // Missing secret returns 1
        let missingCode = SSHAskpassCLI.runIfRequested(
            arguments: ["MiniBeam", "--ssh-askpass", "project-missing"],
            credentialStore: store,
            output: { _ in Issue.record("Should not print on missing secret") }
        )
        #expect(missingCode == 1)

        // Missing key argument returns 1
        let malformedCode = SSHAskpassCLI.runIfRequested(
            arguments: ["MiniBeam", "--ssh-askpass"],
            credentialStore: store
        )
        #expect(malformedCode == 1)
    }
}

@Suite("SSHRuntimeManager Tests")
struct SSHRuntimeManagerTests {
    @Test("Generates managed SSH config with 0600 permissions, quoted paths, wrappers, and Include ~/.ssh/config")
    func generatesManagedConfigAndWrappers() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-ssh-runtime-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let credStore = CredentialStore(directoryURL: tempDir.appendingPathComponent("creds", isDirectory: true))
        let manager = SSHRuntimeManager(
            baseDirectoryURL: tempDir.appendingPathComponent("ssh", isDirectory: true),
            credentialStore: credStore,
            askpassExecutablePathProvider: { "/Applications/MiniBeam.app/Contents/MacOS/MiniBeam" }
        )

        let keyProjectID = UUID(uuidString: "11111111-AAAA-BBBB-CCCC-111111111111")!
        let passProjectID = UUID(uuidString: "22222222-AAAA-BBBB-CCCC-222222222222")!
        let userOnlyProjectID = UUID(uuidString: "33333333-AAAA-BBBB-CCCC-333333333333")!
        let plainProjectID = UUID(uuidString: "44444444-AAAA-BBBB-CCCC-444444444444")!

        try credStore.saveSecret("top-secret-password", for: CredentialStore.secretKey(for: passProjectID))

        let projects: [SyncProject] = [
            SyncProject(
                id: keyProjectID,
                name: "KeyProj",
                remote: RemoteConfig(
                    host: "10.0.1.10",
                    username: "deploy",
                    port: 2222,
                    authMode: .privateKey,
                    identityFilePath: "/Users/test/My Keys/id_ed25519",
                    distPath: "/app/dist"
                ),
                local: LocalConfig(previewPath: "/tmp/keyproj")
            ),
            SyncProject(
                id: passProjectID,
                name: "PassProj",
                remote: RemoteConfig(
                    host: "10.0.1.20",
                    username: "root",
                    port: 2200,
                    authMode: .password,
                    distPath: "/srv/dist"
                ),
                local: LocalConfig(previewPath: "/tmp/passproj")
            ),
            SyncProject(
                id: userOnlyProjectID,
                name: "UserOnlyProj",
                remote: RemoteConfig(
                    host: "10.0.1.30",
                    username: "ubuntu",
                    port: 22,
                    authMode: .sshConfig,
                    distPath: "/home/ubuntu/dist"
                ),
                local: LocalConfig(previewPath: "/tmp/userproj")
            ),
            SyncProject(
                id: plainProjectID,
                name: "PlainAliasProj",
                remote: RemoteConfig(
                    host: "dev-cloud",
                    distPath: "/workspace/dist"
                ),
                local: LocalConfig(previewPath: "/tmp/plainproj")
            ),
        ]

        try manager.syncConfig(projects: projects)

        let configText = try String(contentsOf: manager.configFileURL, encoding: .utf8)
        #expect(configText.contains("Host minibeam-host-11111111"))
        #expect(configText.contains("HostName 10.0.1.10"))
        #expect(configText.contains("User deploy"))
        #expect(configText.contains("Port 2222"))
        #expect(configText.contains("IdentityFile \"/Users/test/My Keys/id_ed25519\""))
        #expect(configText.contains("IdentitiesOnly yes"))
        #expect(configText.contains("PubkeyAuthentication yes"))
        #expect(configText.contains("PasswordAuthentication no"))
        #expect(configText.contains("KbdInteractiveAuthentication no"))
        #expect(configText.contains("BatchMode no"))

        #expect(configText.contains("Host minibeam-host-22222222"))
        #expect(configText.contains("PubkeyAuthentication no"))
        #expect(configText.contains("PasswordAuthentication yes"))
        #expect(configText.contains("KbdInteractiveAuthentication yes"))
        #expect(configText.contains("PreferredAuthentications keyboard-interactive,password"))
        #expect(configText.contains("NumberOfPasswordPrompts 1"))

        let sshWrapperText = try String(contentsOf: manager.sshWrapperURL, encoding: .utf8)
        #expect(sshWrapperText.components(separatedBy: "unset DISPLAY").count >= 3)

        #expect(configText.contains("Host minibeam-host-33333333"))
        #expect(!configText.contains("Host minibeam-host-44444444"))
        #expect(configText.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("Include ~/.ssh/config"))

        // Verify askpass-hosts.conf only contains passProjectID and zero plaintext passwords
        let mapText = try String(contentsOf: manager.askpassHostsFileURL, encoding: .utf8)
        #expect(mapText.contains("minibeam-host-22222222=\(CredentialStore.secretKey(for: passProjectID))"))
        #expect(!mapText.contains("minibeam-host-11111111"))
        #expect(!mapText.contains("top-secret-password"))

        // Verify strict POSIX file permissions
        let fm = FileManager.default
        let configPerms = (try fm.attributesOfItem(atPath: manager.configFileURL.path)[.posixPermissions] as? NSNumber)?.uint16Value
        let askpassPerms = (try fm.attributesOfItem(atPath: manager.askpassScriptURL.path)[.posixPermissions] as? NSNumber)?.uint16Value
        let sshWrapPerms = (try fm.attributesOfItem(atPath: manager.sshWrapperURL.path)[.posixPermissions] as? NSNumber)?.uint16Value
        let scpWrapPerms = (try fm.attributesOfItem(atPath: manager.scpWrapperURL.path)[.posixPermissions] as? NSNumber)?.uint16Value
        #expect((configPerms ?? 0) & 0o777 == 0o600)
        #expect((askpassPerms ?? 0) & 0o777 == 0o700)
        #expect((sshWrapPerms ?? 0) & 0o777 == 0o700)
        #expect((scpWrapPerms ?? 0) & 0o777 == 0o700)

        // Verify OpenSSH actually parses our generated config cleanly via `ssh -G -F`
        let runner = SystemProcessRunner()
        let sshGResult = try await runner.run(
            executable: "/usr/bin/ssh",
            arguments: ["-G", "-F", manager.configFileURL.path, "minibeam-host-11111111"],
            timeout: 5
        )
        #expect(sshGResult.succeeded)
        #expect(sshGResult.stdout.contains("hostname 10.0.1.10"))
        #expect(sshGResult.stdout.contains("user deploy"))
        #expect(sshGResult.stdout.contains("port 2222"))
        #expect(sshGResult.stdout.contains("identityfile /Users/test/My Keys/id_ed25519"))
        #expect(sshGResult.stdout.contains("pubkeyauthentication true") || sshGResult.stdout.contains("pubkeyauthentication yes"))
        #expect(sshGResult.stdout.contains("passwordauthentication no"))
        #expect(sshGResult.stdout.contains("kbdinteractiveauthentication no"))
        #expect(sshGResult.stdout.contains("batchmode no"))

        let sshGPassResult = try await runner.run(
            executable: "/usr/bin/ssh",
            arguments: ["-G", "-F", manager.configFileURL.path, "minibeam-host-22222222"],
            timeout: 5
        )
        #expect(sshGPassResult.succeeded)
        #expect(sshGPassResult.stdout.contains("pubkeyauthentication false") || sshGPassResult.stdout.contains("pubkeyauthentication no"))
        #expect(sshGPassResult.stdout.contains("passwordauthentication yes"))
        #expect(sshGPassResult.stdout.contains("kbdinteractiveauthentication yes"))
        #expect(sshGPassResult.stdout.contains("batchmode no"))

        // Verify askpass.sh prints ephemeral secret and rejects host-key confirmation prompts
        let askpassOK = try await runner.run(
            executable: manager.askpassScriptURL.path,
            arguments: ["root@10.0.1.20's password:"],
            timeout: 5,
            extraEnvironment: manager.askpassEnvironment(ephemeralSecret: "ephemeral-p@ss!")
        )
        #expect(askpassOK.succeeded)
        #expect(askpassOK.stdout.trimmingCharacters(in: .newlines) == "ephemeral-p@ss!")

        let askpassRejectHostKey = try await runner.run(
            executable: manager.askpassScriptURL.path,
            arguments: ["Are you sure you want to continue connecting (yes/no/[fingerprint])?"],
            timeout: 5,
            extraEnvironment: manager.askpassEnvironment(ephemeralSecret: "ephemeral-p@ss!")
        )
        #expect(!askpassRejectHostKey.succeeded)
    }

    @Test("Validates private key existence and POSIX permissions and fixes overly open permissions")
    func validatesAndFixesPrivateKeyPermissions() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-keyperm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        #expect(SSHRuntimeManager.validatePrivateKey(atPath: "   ") == .empty)
        #expect(
            SSHRuntimeManager.validatePrivateKey(atPath: tempDir.appendingPathComponent("missing").path)
                == .notFound(expandedPath: tempDir.appendingPathComponent("missing").path)
        )
        #expect(SSHRuntimeManager.validatePrivateKey(atPath: tempDir.path) == .isDirectory(expandedPath: tempDir.path))

        let keyFile = tempDir.appendingPathComponent("id_test")
        try Data("-----BEGIN OPENSSH PRIVATE KEY-----\n".utf8).write(to: keyFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: keyFile.path)

        let openResult = SSHRuntimeManager.validatePrivateKey(atPath: keyFile.path)
        #expect(openResult == .permissionsTooOpen(expandedPath: keyFile.path, mode: 0o644))
        #expect(openResult.isValid == false)
        #expect(openResult.fixCommand?.contains("chmod 600") == true)

        try SSHRuntimeManager.fixPrivateKeyPermissions(atPath: keyFile.path)
        #expect(SSHRuntimeManager.validatePrivateKey(atPath: keyFile.path) == .valid(expandedPath: keyFile.path))
    }
}

@Suite("SSHService Auth Modes & Error Classification Tests")
struct SSHServiceAuthTests {
    @Test("Builds proper ssh args and askpass env for password and privateKey auth modes")
    func buildsAuthArgumentsAndEnvironment() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-ssh-auth-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let keyFile = tempDir.appendingPathComponent("id_ed25519")
        try Data("dummy-key".utf8).write(to: keyFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)

        let credStore = CredentialStore(directoryURL: tempDir.appendingPathComponent("creds", isDirectory: true))
        let runtimeManager = SSHRuntimeManager(
            baseDirectoryURL: tempDir.appendingPathComponent("ssh", isDirectory: true),
            credentialStore: credStore
        )

        let runner = MockProcessRunner { executable, arguments in
            ProcessResult(executable: executable, arguments: arguments, exitCode: 0, stdout: "", stderr: "")
        }

        let service = SSHService(
            processRunner: runner,
            credentialStore: credStore,
            sshRuntimeManager: runtimeManager
        )

        // 1. Password auth with ephemeral secret (no BatchMode=yes, secret ONLY in env, never in args)
        let passRemote = RemoteConfig(
            host: "192.168.1.99",
            username: "root",
            port: 2222,
            authMode: .password,
            distPath: "/workspace/dist"
        )
        let passResult = await service.testConnection(remote: passRemote, secret: "my-secret-pw")
        #expect(passResult.reachable == true)
        #expect(passResult.error == nil)

        let passCall = runner.calls[0]
        #expect(!passCall.arguments.contains("BatchMode=yes"))
        #expect(passCall.arguments.contains("BatchMode=no"))
        #expect(passCall.arguments.contains("PubkeyAuthentication=no"))
        #expect(passCall.arguments.contains("PasswordAuthentication=yes"))
        #expect(passCall.arguments.contains("KbdInteractiveAuthentication=yes"))
        #expect(passCall.arguments.contains("PreferredAuthentications=keyboard-interactive,password"))
        #expect(passCall.arguments.contains("NumberOfPasswordPrompts=1"))
        #expect(passCall.arguments.contains("root@192.168.1.99"))
        #expect(!passCall.arguments.joined(separator: " ").contains("my-secret-pw"))
        #expect(passCall.extraEnvironment["SSH_ASKPASS"] == runtimeManager.askpassScriptURL.path)
        #expect(passCall.extraEnvironment["SSH_ASKPASS_REQUIRE"] == "force")
        #expect(passCall.extraEnvironment["MINIBEAM_EPHEMERAL_SECRET_B64"] == Data("my-secret-pw".utf8).base64EncodedString())

        // 2. Private key without passphrase -> uses BatchMode=yes and -i <key>
        let keyRemote = RemoteConfig(
            host: "192.168.1.100",
            username: "ubuntu",
            port: 22,
            authMode: .privateKey,
            identityFilePath: keyFile.path,
            distPath: "/workspace/dist"
        )
        let keyNoPassResult = await service.testConnection(remote: keyRemote)
        #expect(keyNoPassResult.reachable == true)
        let keyNoPassCall = runner.calls[1]
        #expect(keyNoPassCall.arguments.contains("BatchMode=yes"))
        #expect(keyNoPassCall.arguments.contains("-i"))
        #expect(keyNoPassCall.arguments.contains(keyFile.path))
        #expect(keyNoPassCall.arguments.contains("IdentitiesOnly=yes"))
        #expect(keyNoPassCall.extraEnvironment.isEmpty)

        // 3. Private key with stored passphrase via projectID -> omits BatchMode=yes, sets askpass env
        let projectID = UUID()
        try credStore.saveSecret("key-passphrase-42", for: CredentialStore.secretKey(for: projectID))
        let keyWithPassResult = await service.testConnection(remote: keyRemote, secret: nil, projectID: projectID)
        #expect(keyWithPassResult.reachable == true)
        let keyWithPassCall = runner.calls[2]
        #expect(!keyWithPassCall.arguments.contains("BatchMode=yes"))
        #expect(keyWithPassCall.arguments.contains("BatchMode=no"))
        #expect(keyWithPassCall.arguments.contains("PubkeyAuthentication=yes"))
        #expect(keyWithPassCall.arguments.contains("PasswordAuthentication=no"))
        #expect(keyWithPassCall.arguments.contains("KbdInteractiveAuthentication=no"))
        #expect(keyWithPassCall.extraEnvironment["SSH_ASKPASS_REQUIRE"] == "force")
        #expect(keyWithPassCall.extraEnvironment["MINIBEAM_EPHEMERAL_SECRET_B64"] == Data("key-passphrase-42".utf8).base64EncodedString())

        // 4. Rejects overly open private key before spawning ssh
        let openKey = tempDir.appendingPathComponent("id_open")
        try Data("dummy-key".utf8).write(to: openKey)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: openKey.path)
        let openKeyRemote = RemoteConfig(
            host: "192.168.1.100",
            authMode: .privateKey,
            identityFilePath: openKey.path,
            distPath: "/workspace/dist"
        )
        let openRes = await service.testConnection(remote: openKeyRemote)
        #expect(openRes.reachable == false)
        #expect(openRes.error == .sshKeyPermissionsTooOpen(path: openKey.path))
        #expect(runner.calls.count == 3)
    }

    @Test("Classifies wrong password, disabled password auth, open key permissions, and passphrase required")
    func classifiesDetailedAuthErrors() {
        #expect(
            SSHService.classifySSHError(
                host: "root@10.0.0.5",
                stderr: "root@10.0.0.5: Permission denied (publickey,password).",
                stdout: "",
                authMode: .password
            ) == .sshWrongPassword(host: "root@10.0.0.5")
        )

        #expect(
            SSHService.classifySSHError(
                host: "root@10.0.0.5",
                stderr: "root@10.0.0.5: Permission denied (publickey).",
                stdout: "",
                authMode: .password
            ) == .sshPasswordAuthDisabled(host: "root@10.0.0.5")
        )

        #expect(
            SSHService.classifySSHError(
                host: "ubuntu@10.0.0.5",
                stderr: "WARNING: UNPROTECTED PRIVATE KEY FILE!\nPermissions 0644 for '/Users/me/.ssh/id_rsa' are too open.",
                stdout: "",
                authMode: .privateKey,
                identityFilePath: "/Users/me/.ssh/id_rsa"
            ) == .sshKeyPermissionsTooOpen(path: "/Users/me/.ssh/id_rsa")
        )

        #expect(
            SSHService.classifySSHError(
                host: "ubuntu@10.0.0.5",
                stderr: "Load key \"/Users/me/.ssh/id_ed25519\": incorrect passphrase",
                stdout: "",
                authMode: .privateKey,
                identityFilePath: "/Users/me/.ssh/id_ed25519"
            ) == .sshKeyPassphraseRequired(path: "/Users/me/.ssh/id_ed25519")
        )
    }
}

@Suite("MutagenService & SyncCoordinator Managed SSH Integration Tests")
struct ManagedSSHIntegrationTests {
    @Test("MutagenService uses managed alias, injects MUTAGEN_SSH_PATH & PATH, and auto-restarts stale daemon once")
    func usesManagedAliasAndInjectsWrapperEnvironment() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-mutagen-ssh-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let credStore = CredentialStore(directoryURL: tempDir.appendingPathComponent("creds", isDirectory: true))
        let runtimeManager = SSHRuntimeManager(
            baseDirectoryURL: tempDir.appendingPathComponent("ssh", isDirectory: true),
            credentialStore: credStore
        )

        let projectID = UUID(uuidString: "DEADBEEF-1111-2222-3333-444455556666")!
        let passwordProject = SyncProject(
            id: projectID,
            name: "PwdApp",
            remote: RemoteConfig(
                host: "10.1.2.3",
                username: "root",
                port: 2222,
                authMode: .password,
                distPath: "/workspace/dist"
            ),
            local: LocalConfig(previewPath: tempDir.appendingPathComponent("local").path)
        )

        let attemptLock = OSAllocatedUnfairLock(initialState: 0)
        let runner = MockProcessRunner { executable, arguments in
            if arguments.starts(with: ["sync", "create"]) {
                let attempt = attemptLock.withLock { count -> Int in
                    count += 1
                    return count
                }
                if attempt == 1 {
                    return ProcessResult(
                        executable: executable,
                        arguments: arguments,
                        exitCode: 1,
                        stdout: "",
                        stderr: "ssh: Could not resolve hostname minibeam-host-deadbeef: nodename nor servname provided"
                    )
                }
            }
            return ProcessResult(executable: executable, arguments: arguments, exitCode: 0, stdout: "", stderr: "")
        }

        let service = MutagenService(
            processRunner: runner,
            environmentResolver: EnvironmentResolver(searchPaths: ["/usr/bin"], includeProcessPath: false),
            bundledMutagenPath: nil,
            sshRuntimeManager: runtimeManager
        )

        try await service.createSession(for: passwordProject)

        let calls = runner.calls
        // 1st sync create -> fails (stale daemon) -> daemon stop -> daemon start -> 2nd sync create succeeds
        #expect(calls.count == 4)
        #expect(calls[0].arguments.contains("minibeam-host-deadbeef:/workspace/dist"))
        #expect(calls[0].extraEnvironment["MUTAGEN_SSH_PATH"] == runtimeManager.binDirectoryURL.path)
        #expect(calls[0].extraEnvironment["PATH"]?.hasPrefix("\(runtimeManager.binDirectoryURL.path):") == true)
        #expect(calls[1].arguments == ["daemon", "stop"])
        #expect(calls[2].arguments == ["daemon", "start"])
        #expect(calls[3].arguments.starts(with: ["sync", "create"]))
    }

    @Test("SyncCoordinator syncs managed SSH config and runs full-auth precheck before starting Mutagen")
    func coordinatorSyncsManagedConfigAndPrechecksWithAuth() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibeam-coord-auth-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let credStore = CredentialStore(directoryURL: tempDir.appendingPathComponent("creds", isDirectory: true))
        let runtimeManager = SSHRuntimeManager(
            baseDirectoryURL: tempDir.appendingPathComponent("ssh", isDirectory: true),
            credentialStore: credStore
        )

        let project = SyncProject(
            name: "PasswordSyncApp",
            remote: RemoteConfig(
                host: "10.9.8.7",
                username: "deploy",
                port: 2200,
                authMode: .password,
                distPath: "/srv/app/dist"
            ),
            local: LocalConfig(previewPath: tempDir.appendingPathComponent("preview").path),
            syncOptions: SyncOptions(autoOpenDevTools: false)
        )
        try credStore.saveSecret("deploy-secret-99", for: CredentialStore.secretKey(for: project.id))

        let runner = MockProcessRunner { executable, arguments in
            if executable == "mutagen", arguments.starts(with: ["sync", "list"]) {
                return ProcessResult(executable: executable, arguments: arguments, exitCode: 0, stdout: "[]", stderr: "")
            }
            return ProcessResult(executable: executable, arguments: arguments, exitCode: 0, stdout: "", stderr: "")
        }

        let coordinator = SyncCoordinator(
            mutagenService: MutagenService(
                processRunner: runner,
                bundledMutagenPath: nil,
                sshRuntimeManager: runtimeManager
            ),
            sshService: SSHService(
                processRunner: runner,
                credentialStore: credStore,
                sshRuntimeManager: runtimeManager
            ),
            weChatService: WeChatDevToolsService(processRunner: runner),
            sshRuntimeManager: runtimeManager
        )

        await coordinator.startProject(project)

        // Managed config & askpass map must have been generated before Mutagen create
        let generatedConfig = try String(contentsOf: runtimeManager.configFileURL, encoding: .utf8)
        let alias = project.remote.managedHostAlias(for: project.id)
        #expect(generatedConfig.contains("Host \(alias)"))
        #expect(generatedConfig.contains("User deploy"))
        #expect(generatedConfig.contains("Port 2200"))

        let sshCall = runner.calls.first { $0.executable == "ssh" }
        #expect(sshCall != nil)
        #expect(sshCall?.arguments.contains("deploy@10.9.8.7") == true)
        #expect(sshCall?.extraEnvironment["SSH_ASKPASS_REQUIRE"] == "force")

        let createCall = runner.calls.first { $0.executable == "mutagen" && $0.arguments.starts(with: ["sync", "create"]) }
        #expect(createCall?.arguments.contains("\(alias):/srv/app/dist") == true)
        #expect(createCall?.extraEnvironment["MUTAGEN_SSH_PATH"] == runtimeManager.binDirectoryURL.path)
    }
}

@Suite("Input Paste Sanitization Tests")
struct InputPasteSanitizationTests {
    @Test("Sanitizes pasted paths without fighting interactive typing")
    func sanitizesPathInputs() {
        // Pasted paths with trailing newline, quotes, backticks, and whitespace
        #expect(SSHInputParser.sanitizePathInput("/workspace/my-app/dist\n", previousValue: "") == "/workspace/my-app/dist")
        #expect(SSHInputParser.sanitizePathInput("\r\n/workspace/my-app/dist\r\n", previousValue: "") == "/workspace/my-app/dist")
        #expect(SSHInputParser.sanitizePathInput("'/Users/me/My Project/dist'\n", previousValue: "") == "/Users/me/My Project/dist")
        #expect(SSHInputParser.sanitizePathInput("\"/workspace/app/dist\"", previousValue: "") == "/workspace/app/dist")
        #expect(SSHInputParser.sanitizePathInput("`/workspace/app/dist`", previousValue: "") == "/workspace/app/dist")
        #expect(SSHInputParser.sanitizePathInput("  /workspace/app/dist  ", previousValue: "") == "/workspace/app/dist")
        #expect(SSHInputParser.sanitizePathInput("~/.ssh/id_ed25519\nsecond line", previousValue: "") == "~/.ssh/id_ed25519")

        // Replacing existing value via select-all + paste even when length differs by 1
        #expect(SSHInputParser.sanitizePathInput("'/foo/baz'", previousValue: "/foo/bar1") == "/foo/baz")

        // Normal interactive single-character typing (including typing a space in a folder name) is preserved
        #expect(SSHInputParser.sanitizePathInput("/Users/me/My ", previousValue: "/Users/me/My") == "/Users/me/My ")
        #expect(SSHInputParser.sanitizePathInput("'", previousValue: "") == "'")
        #expect(SSHInputParser.sanitizePathInput("/workspace/a", previousValue: "/workspace/") == "/workspace/a")
    }

    @Test("Sanitizes single-line, port, and secret inputs cleanly")
    func sanitizesSingleLinePortAndSecretInputs() {
        // Single-line fields
        #expect(SSHInputParser.sanitizeSingleLineInput("192.168.1.100\n") == "192.168.1.100")
        #expect(SSHInputParser.sanitizeSingleLineInput("ssh -p 2222\r\nroot@192.168.1.100\n") == "ssh -p 2222 root@192.168.1.100")
        #expect(SSHInputParser.sanitizeSingleLineInput("my app ") == "my app ")

        // Port field (strips whitespace, newlines, colons, letters; normalizes fullwidth digits)
        #expect(SSHInputParser.sanitizePortInput(" 2222\n") == "2222")
        #expect(SSHInputParser.sanitizePortInput(":8022\r\n") == "8022")
        #expect(SSHInputParser.sanitizePortInput("２２２２") == "2222")
        #expect(SSHInputParser.sanitizePortInput("port 99999") == "99999")
        #expect(SSHInputParser.sanitizePortInput("abc") == "")

        // Secret fields (strips ONLY CR/LF, preserves spaces, quotes, and symbols)
        #expect(SSHInputParser.sanitizeSecretInput("p@ss 'word\" 123\r\n") == "p@ss 'word\" 123")
        #expect(SSHInputParser.sanitizeSecretInput(" leading and trailing ") == " leading and trailing ")
    }

    @Test("Detects single-character typing/deletion vs paste/replacement accurately")
    func detectsSingleCharacterEdits() {
        #expect(SSHInputParser.isSingleCharacterEdit(from: "", to: "a") == true)
        #expect(SSHInputParser.isSingleCharacterEdit(from: "abc", to: "abcd") == true)
        #expect(SSHInputParser.isSingleCharacterEdit(from: "abcd", to: "abc") == true)
        #expect(SSHInputParser.isSingleCharacterEdit(from: "ac", to: "abc") == true)
        #expect(SSHInputParser.isSingleCharacterEdit(from: "192.168.1.100", to: "root@10.0.0.10") == false)
        #expect(SSHInputParser.isSingleCharacterEdit(from: "", to: "/workspace/dist") == false)
        #expect(SSHInputParser.isSingleCharacterEdit(from: "abc", to: "abc") == false)
    }
}

@Suite("PollingMode Tests")
struct PollingModeTests {
    @Test("Resolves adaptive polling intervals across popover and desktop window visibility")
    func resolvesAdaptiveIntervals() {
        let idleState = ProjectRuntimeState(phase: .idle)
        let watchingState = ProjectRuntimeState(phase: .watching)
        let syncingState = ProjectRuntimeState(phase: .syncing(detail: "传输中"))

        // Suspended when no active sessions exist, even if UI is open
        #expect(PollingMode.resolve(uiVisible: true, states: []) == .suspended)
        #expect(PollingMode.resolve(uiVisible: true, states: [idleState]) == .suspended)
        #expect(PollingMode.resolve(uiVisible: false, states: [idleState]) == .suspended)

        // Fast (1.0s) when UI (popover or main window) is visible and syncing
        #expect(PollingMode.resolve(uiVisible: true, states: [watchingState, syncingState]) == .fast)

        // Normal (2.0s) when UI is visible and all active sessions are watching
        #expect(PollingMode.resolve(uiVisible: true, states: [watchingState]) == .normal)

        // Background (6.0s) when both popover and main window are closed while sessions are active
        #expect(PollingMode.resolve(uiVisible: false, states: [watchingState]) == .background)
        #expect(PollingMode.resolve(uiVisible: false, states: [syncingState]) == .background)
    }
}

// MARK: - Port Forwarding & Tunnel Tests

@Suite("Port Forwarding & Tunnel Tests")
struct PortForwardingTests {
    @Test("Backward-compatibly decodes legacy PortForwardRule JSON and round-trips extended fields")
    func decodesLegacyAndExtendedPortForwardRules() throws {
        let legacyJSON = """
        {
          "id": "22222222-2222-2222-2222-222222222222",
          "localPort": 3000,
          "remotePort": 8080,
          "enabled": true
        }
        """
        let decoder = JSONDecoder()
        let legacyRule = try decoder.decode(PortForwardRule.self, from: Data(legacyJSON.utf8))
        #expect(legacyRule.localPort == 3000)
        #expect(legacyRule.remotePort == 8080)
        #expect(legacyRule.enabled == true)
        #expect(legacyRule.label == "")
        #expect(legacyRule.effectiveRemoteHost == "127.0.0.1")
        #expect(legacyRule.effectiveLocalBindAddress == "127.0.0.1")
        #expect(legacyRule.allowsLANAccess == false)
        #expect(legacyRule.autoOpenInBrowser == false)
        #expect(legacyRule.localMutagenSourceEndpoint == "tcp:127.0.0.1:3000")
        #expect(legacyRule.mappingSummary == "localhost:3000 ← :8080")
        #expect(legacyRule.looksLikeHTTPPort == true)

        var lanRule = PortForwardRule(
            localPort: 5173,
            remotePort: 5173,
            enabled: true,
            label: "H5 预览",
            remoteHost: "172.17.0.2",
            localBindAddress: "0.0.0.0",
            autoOpenInBrowser: true
        )
        #expect(lanRule.allowsLANAccess == true)
        #expect(lanRule.localMutagenSourceEndpoint == "tcp:0.0.0.0:5173")
        #expect(lanRule.mappingSummary == "localhost:5173 ← 172.17.0.2:5173")
        #expect(lanRule.compactBadgeTitle == "H5 预览 :5173")
        #expect(lanRule.lanAccessString(lanIP: "192.168.1.88") == "http://192.168.1.88:5173")

        let encoded = try JSONEncoder().encode(lanRule)
        let roundTripped = try decoder.decode(PortForwardRule.self, from: encoded)
        #expect(roundTripped == lanRule)

        lanRule.allowsLANAccess = false
        #expect(lanRule.effectiveLocalBindAddress == "127.0.0.1")

        let mysqlRule = PortForwardRule(localPort: 3306, remotePort: 3306)
        #expect(mysqlRule.looksLikeHTTPPort == false)
        #expect(mysqlRule.localAccessString == "127.0.0.1:3306")
    }

    @Test("Formats Mutagen forward endpoints and computes distinct forwardSignatures")
    func formatsForwardEndpointsAndSignatures() {
        let projectID = UUID(uuidString: "abcdef12-3456-7890-abcd-ef1234567890")!

        let standardRemote = RemoteConfig(host: "root@10.0.0.5", port: 2222, distPath: "")
        #expect(standardRemote.displayEndpoint == "root@10.0.0.5:2222")
        #expect(
            standardRemote.mutagenForwardEndpoint(for: projectID, remoteTargetHost: "127.0.0.1", remotePort: 8080)
                == "root@10.0.0.5:2222:tcp:127.0.0.1:8080"
        )
        #expect(
            standardRemote.mutagenForwardEndpoint(for: projectID, remoteTargetHost: "::1", remotePort: 8080)
                == "root@10.0.0.5:2222:tcp:[::1]:8080"
        )

        let managedRemote = RemoteConfig(
            host: "10.0.0.5",
            username: "ubuntu",
            port: 2222,
            authMode: .password,
            distPath: ""
        )
        #expect(
            managedRemote.mutagenForwardEndpoint(for: projectID, remoteTargetHost: "127.0.0.1", remotePort: 3000)
                == "minibeam-host-abcdef12:tcp:127.0.0.1:3000"
        )

        let project = SyncProject(
            id: projectID,
            name: "API Tunnel",
            framework: .portOnly,
            remote: standardRemote
        )
        let ruleA = PortForwardRule(localPort: 8080, remotePort: 8080)
        let ruleB = PortForwardRule(id: ruleA.id, localPort: 8081, remotePort: 8080)
        let ruleLAN = PortForwardRule(id: ruleA.id, localPort: 8080, remotePort: 8080, localBindAddress: "0.0.0.0")

        #expect(project.forwardSignature(for: ruleA) != project.forwardSignature(for: ruleB))
        #expect(project.forwardSignature(for: ruleA) != project.forwardSignature(for: ruleLAN))
    }

    @Test("Parses pasted port forward specs from plain ports, pairs, URLs, and ssh -L commands")
    func parsesPortForwardSpecs() {
        #expect(
            SSHInputParser.parsePortForwardSpec("8080")
                == ParsedPortForwardSpec(localPort: 8080, remoteHost: nil, remotePort: 8080)
        )
        #expect(
            SSHInputParser.parsePortForwardSpec(":5173")
                == ParsedPortForwardSpec(localPort: 5173, remoteHost: nil, remotePort: 5173)
        )
        #expect(
            SSHInputParser.parsePortForwardSpec("3000:8080")
                == ParsedPortForwardSpec(localPort: 3000, remoteHost: nil, remotePort: 8080)
        )
        #expect(
            SSHInputParser.parsePortForwardSpec("3000:172.18.0.3:8080")
                == ParsedPortForwardSpec(localPort: 3000, remoteHost: "172.18.0.3", remotePort: 8080)
        )
        #expect(
            SSHInputParser.parsePortForwardSpec("0.0.0.0:3000:127.0.0.1:8080")
                == ParsedPortForwardSpec(localPort: 3000, remoteHost: nil, remotePort: 8080, allowLAN: true)
        )
        #expect(
            SSHInputParser.parsePortForwardSpec("http://localhost:10086/#/pages/index")
                == ParsedPortForwardSpec(localPort: 10086, remoteHost: nil, remotePort: 10086)
        )

        let sshSpecs = SSHInputParser.parsePortForwardSpecs(
            "$ ssh -N -L 3000:localhost:8080 -L 0.0.0.0:5173:10.0.0.9:5173 root@192.168.1.20"
        )
        #expect(sshSpecs == [
            ParsedPortForwardSpec(localPort: 3000, remoteHost: nil, remotePort: 8080),
            ParsedPortForwardSpec(localPort: 5173, remoteHost: "10.0.0.9", remotePort: 5173, allowLAN: true),
        ])
    }

    @Test("Parses Mutagen forward list JSON and classifies local port conflict errors")
    func parsesMutagenForwardSessionsAndErrors() throws {
        let json = """
        [
          {
            "identifier": "fwrd_123",
            "name": "minibeam-fwd-abcdef12-11223344",
            "status": "forwarding",
            "paused": false,
            "labels": { "minibeam-sig": "aabbccdd" },
            "source": { "endpoint": "tcp:127.0.0.1:8080", "connected": true },
            "destination": { "endpoint": "dev:tcp:127.0.0.1:8080", "connected": true },
            "openConnections": 2,
            "totalConnections": 15
          },
          {
            "Identifier": "fwrd_456",
            "Name": "minibeam-fwd-abcdef12-55667788",
            "Status": "connecting-source",
            "Paused": false,
            "LastError": "unable to create listener: listen tcp 127.0.0.1:3000: bind: address already in use"
          }
        ]
        """

        let parsed = try MutagenService.parseForwardSessionsJSON(json)
        #expect(parsed.count == 2)
        #expect(parsed[0].toTunnelPhase(localPort: 8080) == .forwarding)
        #expect(parsed[0].openConnections == 2)
        #expect(parsed[0].totalConnections == 15)

        if case .error(.localPortInUse(let port, _)) = parsed[1].toTunnelPhase(localPort: 3000) {
            #expect(port == 3000)
        } else {
            Issue.record("Expected localPortInUse error phase for conflicting listener")
        }
    }

    @Test("Detects occupied local TCP ports accurately via PortAvailabilityChecker")
    func detectsOccupiedLocalTCPPort() throws {
        let listenFD = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        #expect(listenFD >= 0)
        defer { Darwin.close(listenFD) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0 // OS-assigned ephemeral port
        _ = "127.0.0.1".withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(bindRes == 0)
        #expect(Darwin.listen(listenFD, 4) == 0)

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(listenFD, $0, &addrLen)
            }
        }
        let assignedPort = Int(UInt16(bigEndian: boundAddr.sin_port))
        #expect(assignedPort > 0)

        let occupiedResult = PortAvailabilityChecker.checkLocalTCPPort(assignedPort)
        #expect(occupiedResult.isAvailable == false)
    }

    @Test("Isolates port conflict errors from file sync and supports pure portOnly projects")
    func coordinatorManagesPortOnlyAndHybridTunnels() async throws {
        let ruleOK = PortForwardRule(
            localPort: 18080,
            remotePort: 8080,
            enabled: true,
            label: "API",
            autoOpenInBrowser: true
        )
        let ruleConflict = PortForwardRule(
            localPort: 13000,
            remotePort: 3000,
            enabled: true,
            label: "Busy"
        )

        let portOnlyProject = SyncProject(
            name: "Backend Tunnels",
            framework: .portOnly,
            remote: RemoteConfig(host: "dev-box", distPath: ""),
            local: LocalConfig(previewPath: ""),
            portForwards: [ruleOK, ruleConflict]
        )

        let okSessionName = portOnlyProject.mutagenForwardSessionName(for: ruleOK.id)
        let okSignature = portOnlyProject.forwardSignature(for: ruleOK)
        let forwardCreated = OSAllocatedUnfairLock(initialState: false)
        let openedURLs = OSAllocatedUnfairLock(initialState: [URL]())

        let runner = MockProcessRunner { executable, arguments in
            if executable == "ssh" {
                // Verify portOnly precheck runs `exit 0` rather than `test -d`
                #expect(arguments.last == "exit 0")
                return ProcessResult(executable: "/usr/bin/ssh", arguments: arguments, exitCode: 0, stdout: "", stderr: "")
            }
            if executable == "mutagen" {
                if arguments == ["daemon", "start"] {
                    return ProcessResult(executable: "mutagen", arguments: arguments, exitCode: 0, stdout: "", stderr: "")
                }
                if arguments.starts(with: ["sync", "list"]) {
                    return ProcessResult(executable: "mutagen", arguments: arguments, exitCode: 0, stdout: "[]", stderr: "")
                }
                if arguments.starts(with: ["forward", "list"]) {
                    let isCreated = forwardCreated.withLock { $0 }
                    let stdout = isCreated
                        ? """
                        [{"identifier":"fwrd_ok","name":"\(okSessionName)","status":"forwarding","paused":false,"labels":{"minibeam-sig":"\(okSignature)"},"openConnections":1,"totalConnections":3}]
                        """
                        : "[]"
                    return ProcessResult(executable: "mutagen", arguments: arguments, exitCode: 0, stdout: stdout, stderr: "")
                }
                if arguments.starts(with: ["forward", "create"]) {
                    forwardCreated.withLock { $0 = true }
                    return ProcessResult(executable: "mutagen", arguments: arguments, exitCode: 0, stdout: "", stderr: "")
                }
                return ProcessResult(executable: "mutagen", arguments: arguments, exitCode: 0, stdout: "", stderr: "")
            }
            return ProcessResult(executable: executable, arguments: arguments, exitCode: 0, stdout: "", stderr: "")
        }

        let coordinator = SyncCoordinator(
            mutagenService: MutagenService(processRunner: runner),
            sshService: SSHService(processRunner: runner),
            weChatService: WeChatDevToolsService(processRunner: runner),
            callbacks: SyncCoordinatorCallbacks(
                onOpenBrowserURL: { url in
                    openedURLs.withLock { $0.append(url) }
                }
            ),
            portAvailabilityCheck: { port, _ in
                port == 13000 ? .inUse(detail: "本地模拟占用") : .available
            }
        )

        await coordinator.startProject(portOnlyProject)
        await coordinator.refreshStatuses(projects: [portOnlyProject])

        let state = await coordinator.state(for: portOnlyProject.id)
        // portOnly does not create a file sync session
        #expect(state.phase == .idle)
        #expect(!runner.calls.contains { $0.executable == "mutagen" && $0.arguments.starts(with: ["sync", "create"]) })

        // Healthy rule is forwarding & auto-opened browser once
        #expect(state.tunnelState(for: ruleOK.id).phase == .forwarding)
        #expect(state.tunnelState(for: ruleOK.id).openConnections == 1)
        #expect(openedURLs.withLock { $0 } == [URL(string: "http://localhost:18080")!])

        // Conflicting rule failed independently with localPortInUse
        if case .error(.localPortInUse(let port, _)) = state.tunnelState(for: ruleConflict.id).phase {
            #expect(port == 13000)
        } else {
            Issue.record("Expected localPortInUse on ruleConflict")
        }

        // Global status & polling mode reflect tunnel states accurately
        #expect(GlobalMenuBarStatus.aggregate(from: [state]) == .error)
        #expect(PollingMode.resolve(uiVisible: true, states: [state]) == .normal)
        #expect(PollingMode.resolve(uiVisible: false, states: [state]) == .background)
    }
}
