import CryptoKit
import Foundation

public protocol UpdateHTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    func download(
        from url: URL,
        to destinationURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64?) -> Void
    ) async throws
}

public final class URLSessionUpdateHTTPClient: UpdateHTTPClient, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AppUpdateError.networkFailure(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.networkFailure("无效的 HTTP 响应")
        }
        return (data, http)
    }

    public func download(
        from url: URL,
        to destinationURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64?) -> Void
    ) async throws {
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")

        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AppUpdateError.downloadFailed(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.downloadFailed("无效的下载响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AppUpdateError.downloadFailed("服务器返回状态码 HTTP \(http.statusCode)")
        }

        let expectedBytes: Int64? = response.expectedContentLength > 0 ? response.expectedContentLength : nil
        let fm = FileManager.default
        let parentDir = destinationURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: parentDir.path) {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        _ = fm.createFile(atPath: destinationURL.path, contents: nil)

        let handle = try FileHandle(forWritingTo: destinationURL)
        defer {
            try? handle.close()
        }

        let chunkSize = 65_536
        var buffer = Data()
        buffer.reserveCapacity(chunkSize)
        var received: Int64 = 0
        var lastReported: Int64 = 0

        onProgress(0, expectedBytes)

        do {
            for try await byte in bytes {
                buffer.append(byte)
                if buffer.count >= chunkSize {
                    try Task.checkCancellation()
                    try handle.write(contentsOf: buffer)
                    received += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    if received - lastReported >= 65_536 {
                        lastReported = received
                        onProgress(received, expectedBytes)
                    }
                }
            }

            if !buffer.isEmpty {
                try Task.checkCancellation()
                try handle.write(contentsOf: buffer)
                received += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: false)
            }

            onProgress(received, expectedBytes)
        } catch is CancellationError {
            try? handle.close()
            try? fm.removeItem(at: destinationURL)
            throw CancellationError()
        } catch {
            try? handle.close()
            try? fm.removeItem(at: destinationURL)
            throw AppUpdateError.downloadFailed(error.localizedDescription)
        }
    }
}

public actor AppUpdateService {
    public static let defaultGitHubRepository = "jue/MiniBeam"
    public static let infoPlistRepoKey = "MBUpdateGitHubRepository"

    private let httpClient: any UpdateHTTPClient
    private let processRunner: any ProcessRunning
    private let logBuffer: LogBuffer?
    private let repository: String
    private let currentVersionProvider: @Sendable () -> String
    private let bundleIdentifierProvider: @Sendable () -> String?
    private let architecture: String

    private var cachedETag: String?
    private var cachedLatestRelease: AppReleaseInfo?

    public init(
        httpClient: any UpdateHTTPClient = URLSessionUpdateHTTPClient(),
        processRunner: any ProcessRunning,
        logBuffer: LogBuffer? = nil,
        repository: String? = nil,
        currentVersionProvider: (@Sendable () -> String)? = nil,
        bundleIdentifierProvider: (@Sendable () -> String?)? = nil,
        architecture: String = AppUpdateService.currentArchitecture
    ) {
        self.httpClient = httpClient
        self.processRunner = processRunner
        self.logBuffer = logBuffer
        let resolvedRepo = Self.resolveRepository(override: repository)
        self.repository = resolvedRepo
        self.currentVersionProvider = currentVersionProvider ?? {
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.0"
        }
        self.bundleIdentifierProvider = bundleIdentifierProvider ?? {
            Bundle.main.bundleIdentifier
        }
        self.architecture = architecture
    }

    public static var currentArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    public static func resolveRepository(override: String? = nil, bundle: Bundle = .main) -> String {
        if let override = override?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            return override
        }
        if let envRepo = ProcessInfo.processInfo.environment["MINIBEAM_UPDATE_REPO"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !envRepo.isEmpty {
            return envRepo
        }
        if let plistRepo = (bundle.object(forInfoDictionaryKey: infoPlistRepoKey) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !plistRepo.isEmpty {
            return plistRepo
        }
        return defaultGitHubRepository
    }

    public var releasesWebURL: URL {
        URL(string: "https://github.com/\(repository)/releases")
            ?? URL(string: "https://github.com/jue/MiniBeam/releases")!
    }

    // MARK: - Check for Updates

    public func checkForUpdates(ignoreCache: Bool = false) async throws -> AppUpdateCheckResult {
        let rawCurrentVersion = currentVersionProvider()
        guard let currentVersion = SemanticVersion(parsing: rawCurrentVersion) else {
            throw AppUpdateError.invalidCurrentVersion(rawCurrentVersion)
        }

        let parts = repository.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count == 2,
              let apiURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            throw AppUpdateError.invalidRepository(repository)
        }

        var request = URLRequest(url: apiURL)
        request.timeoutInterval = 15
        request.cachePolicy = ignoreCache ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("MiniBeam/\(currentVersion.normalizedString)", forHTTPHeaderField: "User-Agent")

        if !ignoreCache, let cachedETag, cachedLatestRelease != nil {
            request.setValue(cachedETag, forHTTPHeaderField: "If-None-Match")
        }

        let (data, response) = try await httpClient.data(for: request)

        if response.statusCode == 304, let cached = cachedLatestRelease {
            return Self.evaluateRelease(cached, against: currentVersion)
        }

        if response.statusCode == 404 {
            // Repository has no published releases yet
            await logBuffer?.append(
                level: .info,
                source: "Updater",
                message: "GitHub 仓库尚无正式发布的 Release (\(repository))"
            )
            return .upToDate(currentVersion: currentVersion)
        }

        if response.statusCode == 403 || response.statusCode == 429 {
            throw AppUpdateError.rateLimited
        }

        guard (200..<300).contains(response.statusCode) else {
            throw AppUpdateError.networkFailure("GitHub API 返回 HTTP \(response.statusCode)")
        }

        guard let parsedRelease = try Self.parseGitHubRelease(data: data, architecture: architecture) else {
            return .upToDate(currentVersion: currentVersion)
        }

        if let etag = response.value(forHTTPHeaderField: "ETag") {
            self.cachedETag = etag
        }
        self.cachedLatestRelease = parsedRelease

        let result = Self.evaluateRelease(parsedRelease, against: currentVersion)
        switch result {
        case .upToDate:
            await logBuffer?.append(
                level: .info,
                source: "Updater",
                message: "版本检查完成：当前已是最新版本 (v\(currentVersion.normalizedString))"
            )
        case .updateAvailable(let release):
            await logBuffer?.append(
                level: .info,
                source: "Updater",
                message: "检测到可用新版本 \(release.displayVersion)（当前 v\(currentVersion.normalizedString)）"
            )
        }
        return result
    }

    public static func evaluateRelease(
        _ release: AppReleaseInfo,
        against currentVersion: SemanticVersion
    ) -> AppUpdateCheckResult {
        if release.version > currentVersion {
            return .updateAvailable(release)
        }
        return .upToDate(currentVersion: currentVersion)
    }

    // MARK: - Download, Verify & Stage Update

    public enum PreparationStep: Sendable, Equatable {
        case downloading(receivedBytes: Int64, expectedBytes: Int64?)
        case verifying
        case extracting
    }

    public func prepareUpdate(
        for release: AppReleaseInfo,
        onStep: @escaping @Sendable (PreparationStep) -> Void
    ) async throws -> PreparedAppUpdate {
        guard let zipAsset = release.zipAsset else {
            throw AppUpdateError.missingInstallableAsset
        }

        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory
            .appendingPathComponent("MiniBeamUpdate-\(UUID().uuidString)", isDirectory: true)
        let archiveURL = stagingDir.appendingPathComponent(zipAsset.name)
        let extractDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)

        do {
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

            // 1. Download .zip asset
            await logBuffer?.append(
                level: .info,
                source: "Updater",
                message: "开始下载更新包 \(zipAsset.name)"
            )
            try await httpClient.download(from: zipAsset.downloadURL, to: archiveURL) { received, expected in
                onStep(.downloading(receivedBytes: received, expectedBytes: expected ?? (zipAsset.size > 0 ? zipAsset.size : nil)))
            }
            try Task.checkCancellation()

            // 2. Verify SHA-256 checksum when SHA256SUMS.txt is published with the release
            onStep(.verifying)
            if let checksumAsset = release.checksumAsset {
                var checksumRequest = URLRequest(url: checksumAsset.downloadURL)
                checksumRequest.timeoutInterval = 20
                let (checksumData, checksumResp) = try await httpClient.data(for: checksumRequest)
                guard (200..<300).contains(checksumResp.statusCode),
                      let checksumText = String(data: checksumData, encoding: .utf8) else {
                    throw AppUpdateError.networkFailure("无法下载 SHA-256 校验文件")
                }

                let sums = Self.parseSHA256Sums(checksumText)
                guard let expectedHash = sums[zipAsset.name] else {
                    throw AppUpdateError.invalidReleasePayload("SHA256SUMS.txt 中未包含 \(zipAsset.name) 的校验值")
                }

                let actualHash = try Self.sha256Hex(ofFileAt: archiveURL)
                guard actualHash.caseInsensitiveCompare(expectedHash) == .orderedSame else {
                    await logBuffer?.append(
                        level: .error,
                        source: "Updater",
                        message: "更新包 SHA-256 校验不匹配",
                        detail: "expected=\(expectedHash), actual=\(actualHash)"
                    )
                    throw AppUpdateError.checksumMismatch(expected: expectedHash, actual: actualHash)
                }
                await logBuffer?.append(
                    level: .info,
                    source: "Updater",
                    message: "SHA-256 校验通过 (\(actualHash.prefix(12))…)"
                )
            }

            try Task.checkCancellation()

            // 3. Extract .zip via /usr/bin/ditto
            onStep(.extracting)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            let dittoResult = try await processRunner.run(
                executable: "/usr/bin/ditto",
                arguments: ["-x", "-k", archiveURL.path, extractDir.path],
                timeout: 60,
                logSource: "Updater",
                quietLog: false
            )
            guard dittoResult.succeeded else {
                let detail = dittoResult.stderr.isEmpty ? dittoResult.stdout : dittoResult.stderr
                throw AppUpdateError.extractionFailed(detail.isEmpty ? "ditto 退出码 \(dittoResult.exitCode)" : detail)
            }

            // Remove archive file once extracted to save disk space
            try? fm.removeItem(at: archiveURL)

            guard let appBundleURL = Self.locateExtractedAppBundle(in: extractDir) else {
                throw AppUpdateError.invalidExtractedBundle("压缩包内未找到 MiniBeam.app")
            }

            // Clear quarantine attributes if present
            _ = try? await processRunner.run(
                executable: "/usr/bin/xattr",
                arguments: ["-cr", appBundleURL.path],
                timeout: 15,
                logSource: "Updater",
                quietLog: true
            )

            // Validate Info.plist & executable
            try Self.validateExtractedAppBundle(
                at: appBundleURL,
                expectedBundleIdentifier: bundleIdentifierProvider()
            )

            // Verify code signature integrity
            let codesignResult = try await processRunner.run(
                executable: "/usr/bin/codesign",
                arguments: ["--verify", "--deep", "--strict", appBundleURL.path],
                timeout: 30,
                logSource: "Updater",
                quietLog: true
            )
            guard codesignResult.succeeded else {
                let detail = codesignResult.stderr.isEmpty ? codesignResult.stdout : codesignResult.stderr
                throw AppUpdateError.invalidExtractedBundle("应用签名验证未通过：\(detail)")
            }

            await logBuffer?.append(
                level: .info,
                source: "Updater",
                message: "更新包解压与签名校验完成，已就绪待替换 (\(release.displayVersion))"
            )

            return PreparedAppUpdate(
                release: release,
                stagingDirectory: stagingDir,
                extractedAppBundleURL: appBundleURL
            )
        } catch {
            try? fm.removeItem(at: stagingDir)
            throw error
        }
    }

    // MARK: - Install & Relaunch

    public nonisolated static func validateInstallTarget(bundleURL: URL) throws {
        let standardized = bundleURL.standardizedFileURL
        guard standardized.pathExtension.lowercased() == "app" else {
            throw AppUpdateError.notRunningFromAppBundle
        }

        let path = standardized.path
        if path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") {
            throw AppUpdateError.readOnlyInstallLocation(path: path)
        }

        let fm = FileManager.default
        let parentDir = standardized.deletingLastPathComponent().path
        guard fm.isWritableFile(atPath: parentDir), fm.isWritableFile(atPath: path) else {
            throw AppUpdateError.permissionDenied(path: parentDir)
        }
    }

    public nonisolated static func launchDetachedInstaller(
        prepared: PreparedAppUpdate,
        targetBundleURL: URL = Bundle.main.bundleURL,
        currentPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        previousVersion: String? = nil
    ) throws {
        try validateInstallTarget(bundleURL: targetBundleURL)

        let fm = FileManager.default
        guard fm.fileExists(atPath: prepared.extractedAppBundleURL.path) else {
            throw AppUpdateError.invalidExtractedBundle("待安装的更新文件已被清理，请重新下载。")
        }

        let script = Self.detachedInstallerScript()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]

        var env = ProcessInfo.processInfo.environment
        env["MB_PID"] = String(currentPID)
        env["MB_NEW_APP"] = prepared.extractedAppBundleURL.standardizedFileURL.path
        env["MB_TARGET_APP"] = targetBundleURL.standardizedFileURL.path
        env["MB_STAGING_DIR"] = prepared.stagingDirectory.standardizedFileURL.path
        env["MB_PREV_VERSION"] = previousVersion ?? ""
        process.environment = env

        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw AppUpdateError.installerLaunchFailed("脚本退出状态码 \(process.terminationStatus)")
            }
        } catch let error as AppUpdateError {
            throw error
        } catch {
            throw AppUpdateError.installerLaunchFailed(error.localizedDescription)
        }
    }

    public nonisolated static func detachedInstallerScript() -> String {
        """
        (
          i=0
          while kill -0 "$MB_PID" 2>/dev/null; do
            i=$((i + 1))
            if [ "$i" -ge 200 ]; then
              exit 1
            fi
            sleep 0.1
          done

          BACKUP_APP="${MB_TARGET_APP}.backup.$$"
          rm -rf "$BACKUP_APP" 2>/dev/null || true

          if [ -d "$MB_TARGET_APP" ]; then
            if ! mv "$MB_TARGET_APP" "$BACKUP_APP"; then
              exit 1
            fi
          fi

          if mv "$MB_NEW_APP" "$MB_TARGET_APP"; then
            rm -rf "$BACKUP_APP" 2>/dev/null || true
            /usr/bin/xattr -cr "$MB_TARGET_APP" 2>/dev/null || true
            if [ -n "$MB_PREV_VERSION" ]; then
              /usr/bin/open "$MB_TARGET_APP" --args --updated-from "$MB_PREV_VERSION"
            else
              /usr/bin/open "$MB_TARGET_APP"
            fi
            rm -rf "$MB_STAGING_DIR" 2>/dev/null || true
          else
            if [ -d "$BACKUP_APP" ]; then
              mv "$BACKUP_APP" "$MB_TARGET_APP" 2>/dev/null || true
              /usr/bin/open "$MB_TARGET_APP" 2>/dev/null || true
            fi
            exit 1
          fi
        ) >/dev/null 2>&1 &
        """
    }

    // MARK: - Pure Parsing & Verification Helpers

    private struct GitHubReleaseDTO: Decodable {
        struct AssetDTO: Decodable {
            let name: String
            let browser_download_url: String
            let size: Int64
        }

        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let draft: Bool?
        let prerelease: Bool?
        let published_at: String?
        let assets: [AssetDTO]?
    }

    public static func parseGitHubRelease(
        data: Data,
        architecture: String = AppUpdateService.currentArchitecture
    ) throws -> AppReleaseInfo? {
        let dto: GitHubReleaseDTO
        do {
            dto = try JSONDecoder().decode(GitHubReleaseDTO.self, from: data)
        } catch {
            throw AppUpdateError.invalidReleasePayload(error.localizedDescription)
        }

        if dto.draft == true || dto.prerelease == true {
            return nil
        }

        guard let version = SemanticVersion(parsing: dto.tag_name) else {
            throw AppUpdateError.invalidReleasePayload("无法解析版本号标签：\(dto.tag_name)")
        }

        guard let htmlURL = URL(string: dto.html_url) else {
            throw AppUpdateError.invalidReleasePayload("无效的 Release 链接：\(dto.html_url)")
        }

        let parsedAssets: [AppReleaseAsset] = (dto.assets ?? []).compactMap { item in
            guard let url = URL(string: item.browser_download_url) else { return nil }
            return AppReleaseAsset(name: item.name, downloadURL: url, size: item.size)
        }

        let selected = selectAssets(from: parsedAssets, architecture: architecture)
        let title = (dto.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? "MiniBeam \(version.tagString)"
        let cleanedNotes = cleanReleaseNotes(dto.body ?? "")
        let publishedAt = dto.published_at.flatMap(parseISO8601Date)

        return AppReleaseInfo(
            version: version,
            tagName: dto.tag_name,
            title: title,
            notes: cleanedNotes,
            htmlURL: htmlURL,
            publishedAt: publishedAt,
            zipAsset: selected.zip,
            dmgAsset: selected.dmg,
            checksumAsset: selected.checksum
        )
    }

    public static func selectAssets(
        from assets: [AppReleaseAsset],
        architecture: String
    ) -> (zip: AppReleaseAsset?, dmg: AppReleaseAsset?, checksum: AppReleaseAsset?) {
        let archLower = architecture.lowercased()
        let conflictingArchTokens: [String]
        if archLower == "arm64" {
            conflictingArchTokens = ["x86_64", "amd64", "intel"]
        } else if archLower == "x86_64" {
            conflictingArchTokens = ["arm64", "aarch64"]
        } else {
            conflictingArchTokens = []
        }

        func pickArchive(ext: String) -> AppReleaseAsset? {
            let candidates = assets.filter { $0.name.lowercased().hasSuffix(".\(ext)") }
            if let exactArch = candidates.first(where: { $0.name.lowercased().contains(archLower) }) {
                return exactArch
            }
            if let universal = candidates.first(where: { $0.name.lowercased().contains("universal") }) {
                return universal
            }
            return candidates.first { asset in
                let lower = asset.name.lowercased()
                return !conflictingArchTokens.contains(where: { lower.contains($0) })
            }
        }

        let checksum = assets.first {
            $0.name.caseInsensitiveCompare("SHA256SUMS.txt") == .orderedSame
        } ?? assets.first {
            let lower = $0.name.lowercased()
            return lower.contains("sha256") && (lower.hasSuffix(".txt") || lower.hasSuffix(".sha256"))
        }

        return (zip: pickArchive(ext: "zip"), dmg: pickArchive(ext: "dmg"), checksum: checksum)
    }

    public static func parseSHA256Sums(_ content: String) -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in content.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }

            let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard parts.count == 2 else { continue }

            let hash = String(parts[0]).lowercased()
            guard hash.count == 64,
                  hash.allSatisfy({ $0.isHexDigit }) else {
                continue
            }

            var filename = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if filename.hasPrefix("*") {
                filename.removeFirst()
            }
            let basename = URL(fileURLWithPath: filename).lastPathComponent
            if !basename.isEmpty {
                result[basename] = hash
            }
        }
        return result
    }

    public static func sha256Hex(ofFileAt fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = (try? handle.read(upToCount: 65_536)) ?? nil
            if let chunk, !chunk.isEmpty {
                hasher.update(data: chunk)
                return true
            }
            return false
        }) {}

        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func cleanReleaseNotes(_ raw: String) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        let nonEmptyIndentations = lines.compactMap { line -> Int? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            return line.prefix(while: { $0 == " " }).count
        }

        let commonIndent = nonEmptyIndentations.min() ?? 0
        let dedented: [String]
        if commonIndent > 0 {
            dedented = lines.map { line in
                if line.trimmingCharacters(in: .whitespaces).isEmpty {
                    return ""
                }
                return String(line.dropFirst(min(commonIndent, line.count)))
            }
        } else {
            dedented = lines
        }

        return dedented
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func locateExtractedAppBundle(in directory: URL) -> URL? {
        let fm = FileManager.default
        let directCandidate = directory.appendingPathComponent("MiniBeam.app", isDirectory: true)
        if fm.fileExists(atPath: directCandidate.path) {
            return directCandidate
        }

        guard let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        if let topLevelApp = items.first(where: { $0.pathExtension.lowercased() == "app" }) {
            return topLevelApp
        }

        for subdir in items {
            guard let subItems = try? fm.contentsOfDirectory(
                at: subdir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            if let nestedApp = subItems.first(where: { $0.pathExtension.lowercased() == "app" }) {
                return nestedApp
            }
        }
        return nil
    }

    public static func validateExtractedAppBundle(
        at appBundleURL: URL,
        expectedBundleIdentifier: String?
    ) throws {
        let fm = FileManager.default
        let infoPlistURL = appBundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist")

        guard fm.fileExists(atPath: infoPlistURL.path),
              let plistData = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            throw AppUpdateError.invalidExtractedBundle("无法读取新版本的 Info.plist")
        }

        if let expectedID = expectedBundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !expectedID.isEmpty {
            let actualID = (plist["CFBundleIdentifier"] as? String) ?? ""
            guard actualID == expectedID else {
                throw AppUpdateError.invalidExtractedBundle("Bundle Identifier 不匹配（期望 \(expectedID)，实际 \(actualID)）")
            }
        }

        let executableName = (plist["CFBundleExecutable"] as? String) ?? "MiniBeam"
        let executableURL = appBundleURL
            .appendingPathComponent("Contents/MacOS", isDirectory: true)
            .appendingPathComponent(executableName)

        guard fm.isExecutableFile(atPath: executableURL.path) else {
            throw AppUpdateError.invalidExtractedBundle("找不到可执行文件 Contents/MacOS/\(executableName)")
        }
    }

    private static func parseISO8601Date(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: text)
    }
}
