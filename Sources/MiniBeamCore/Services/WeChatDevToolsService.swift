import Foundation

public struct WeChatDevToolsService: Sendable {
    private let processRunner: any ProcessRunning
    private let cliPathProvider: @Sendable () -> String

    public init(
        processRunner: any ProcessRunning,
        cliPathProvider: @escaping @Sendable () -> String = { GlobalSettings.defaultWeChatCLIPath }
    ) {
        self.processRunner = processRunner
        self.cliPathProvider = cliPathProvider
    }

    public func resolvedCLIPath() -> String {
        let normalized = GlobalSettings.normalizeWeChatCLIPath(cliPathProvider())
        return (normalized as NSString).expandingTildeInPath
    }

    public func resolvedAppBundlePath() -> String {
        let cliPath = resolvedCLIPath()
        if let range = cliPath.range(of: ".app/Contents/", options: [.caseInsensitive]) {
            let appEndIndex = cliPath.index(range.lowerBound, offsetBy: 4)
            return String(cliPath[..<appEndIndex])
        }
        return "/Applications/wechatwebdevtools.app"
    }

    public func isCLIAvailable(fileManager: FileManager = .default) -> Bool {
        fileManager.isExecutableFile(atPath: resolvedCLIPath())
    }

    /// Opens a local mini-program directory in WeChat DevTools via CLI.
    public func openProject(atPath path: String) async throws {
        let cliPath = resolvedCLIPath()
        let expandedProjectPath = (path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath

        let result: ProcessResult
        do {
            result = try await processRunner.run(
                executable: cliPath,
                arguments: ["open", "--project", expandedProjectPath],
                timeout: 25,
                logSource: "WeChatCLI"
            )
        } catch let error as MiniBeamError {
            if case .unknown(let msg) = error, msg.contains("找不到可执行文件") {
                throw MiniBeamError.weChatCLINotFound(path: cliPath)
            }
            throw error
        }

        if result.succeeded {
            // Some versions of WeChat CLI print a port error even with exit code 0; double check output.
            if Self.detectsServicePortDisabled(in: result.combinedOutput) {
                throw MiniBeamError.weChatServicePortDisabled
            }
            return
        }

        let output = result.combinedOutput
        if Self.detectsServicePortDisabled(in: output) {
            throw MiniBeamError.weChatServicePortDisabled
        }

        throw MiniBeamError.weChatOpenFailed(output.isEmpty ? "CLI 返回错误码 \(result.exitCode)" : output)
    }

    public static func detectsServicePortDisabled(in output: String) -> Bool {
        let lower = output.lowercased()
        let markers = [
            "服务端口已关闭",
            "开启服务端口",
            "安全设置",
            "service port",
            "ide service port",
            "econnrefused",
            "port is not open",
            "http service",
        ]
        return markers.contains { lower.contains($0) }
    }
}
