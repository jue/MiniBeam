import CryptoKit
import Foundation
import MiniBeamCore
import os
import Testing

private final class MockUpdateHTTPClient: UpdateHTTPClient, Sendable {
    private let dataHandler: @Sendable (URLRequest) throws -> (Data, HTTPURLResponse)
    private let downloadHandler: @Sendable (URL, URL, @escaping @Sendable (Int64, Int64?) -> Void) throws -> Void
    private let recordedRequestsLock = OSAllocatedUnfairLock(initialState: [URLRequest]())

    init(
        dataHandler: @escaping @Sendable (URLRequest) throws -> (Data, HTTPURLResponse),
        downloadHandler: @escaping @Sendable (URL, URL, @escaping @Sendable (Int64, Int64?) -> Void) throws -> Void = { _, _, _ in }
    ) {
        self.dataHandler = dataHandler
        self.downloadHandler = downloadHandler
    }

    var recordedRequests: [URLRequest] {
        recordedRequestsLock.withLock { $0 }
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        recordedRequestsLock.withLock { $0.append(request) }
        return try dataHandler(request)
    }

    func download(
        from url: URL,
        to destinationURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64?) -> Void
    ) async throws {
        try downloadHandler(url, destinationURL, onProgress)
    }
}

@Suite("AppUpdateService & SemanticVersion Tests")
struct AppUpdateServiceTests {
    @Test("Parses and orders SemanticVersion strings including v-prefixes and pre-releases")
    func semanticVersionParsingAndOrdering() {
        let v100rc1 = SemanticVersion(parsing: "v1.0.0-rc.1")
        let v100rc2 = SemanticVersion(parsing: "1.0.0-rc.2")
        let v100rc10 = SemanticVersion(parsing: "1.0.0-rc.10")
        let v100 = SemanticVersion(parsing: "v1.0.0+20261204")
        let v101 = SemanticVersion(parsing: "1.0.1")
        let v12 = SemanticVersion(parsing: "v1.2")
        let v200 = SemanticVersion(parsing: "2.0.0")

        #expect(v100rc1 != nil)
        #expect(v100 != nil)
        #expect(v12?.normalizedString == "1.2.0")
        #expect(v100?.normalizedString == "1.0.0")
        #expect(v100rc1! < v100rc2!)
        #expect(v100rc2! < v100rc10!)
        #expect(v100rc10! < v100!)
        #expect(v100! < v101!)
        #expect(v101! < v12!)
        #expect(v12! < v200!)

        #expect(SemanticVersion(parsing: "") == nil)
        #expect(SemanticVersion(parsing: "invalid") == nil)
        #expect(SemanticVersion(parsing: "1") == nil)
        #expect(SemanticVersion(parsing: "1.0.0-") == nil)
    }

    @Test("Parses GitHub release payload, dedents notes, and selects matching architecture assets")
    func parsesGitHubReleaseAndSelectsArchAssets() throws {
        let json = """
        {
          "tag_name": "v1.2.0",
          "name": "MiniBeam v1.2.0",
          "draft": false,
          "prerelease": false,
          "html_url": "https://github.com/jue/MiniBeam/releases/tag/v1.2.0",
          "published_at": "2026-12-04T08:00:00Z",
          "body": "          ## MiniBeam v1.2.0\\n\\n          - 新增应用内自动升级\\n          - 优化同步体验\\n",
          "assets": [
            {
              "name": "MiniBeam-1.2.0-macos-x86_64.zip",
              "browser_download_url": "https://example.com/MiniBeam-1.2.0-macos-x86_64.zip",
              "size": 5000000
            },
            {
              "name": "MiniBeam-1.2.0-macos-arm64.zip",
              "browser_download_url": "https://example.com/MiniBeam-1.2.0-macos-arm64.zip",
              "size": 5200000
            },
            {
              "name": "MiniBeam-1.2.0-macos-arm64.dmg",
              "browser_download_url": "https://example.com/MiniBeam-1.2.0-macos-arm64.dmg",
              "size": 5400000
            },
            {
              "name": "SHA256SUMS.txt",
              "browser_download_url": "https://example.com/SHA256SUMS.txt",
              "size": 256
            }
          ]
        }
        """

        let armRelease = try #require(
            try AppUpdateService.parseGitHubRelease(data: Data(json.utf8), architecture: "arm64")
        )
        #expect(armRelease.versionString == "1.2.0")
        #expect(armRelease.displayVersion == "v1.2.0")
        #expect(armRelease.zipAsset?.name == "MiniBeam-1.2.0-macos-arm64.zip")
        #expect(armRelease.dmgAsset?.name == "MiniBeam-1.2.0-macos-arm64.dmg")
        #expect(armRelease.checksumAsset?.name == "SHA256SUMS.txt")
        #expect(armRelease.notes.hasPrefix("## MiniBeam v1.2.0"))
        #expect(armRelease.canInstallInApp)

        // When no x86_64 dmg exists, should not wrongly pick arm64 dmg on x86_64
        let x64Release = try #require(
            try AppUpdateService.parseGitHubRelease(data: Data(json.utf8), architecture: "x86_64")
        )
        #expect(x64Release.zipAsset?.name == "MiniBeam-1.2.0-macos-x86_64.zip")
        #expect(x64Release.dmgAsset == nil)
    }

    @Test("Checks for updates with ETag caching, 404 empty-release fallback, and version comparison")
    func checkForUpdatesWithETagAndStatusHandling() async throws {
        let releaseJSON = """
        {
          "tag_name": "v1.1.0",
          "name": "MiniBeam v1.1.0",
          "draft": false,
          "prerelease": false,
          "html_url": "https://github.com/jue/MiniBeam/releases/tag/v1.1.0",
          "body": "Bug fixes",
          "assets": []
        }
        """

        let callCounter = OSAllocatedUnfairLock(initialState: 0)
        let httpClient = MockUpdateHTTPClient { request in
            let index = callCounter.withLock { count -> Int in
                count += 1
                return count
            }
            let url = request.url!
            if index == 1 {
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["ETag": "\"etag-v110\""]
                )!
                return (Data(releaseJSON.utf8), resp)
            } else {
                #expect(request.value(forHTTPHeaderField: "If-None-Match") == "\"etag-v110\"")
                let resp = HTTPURLResponse(url: url, statusCode: 304, httpVersion: "HTTP/1.1", headerFields: nil)!
                return (Data(), resp)
            }
        }

        let runner = MockProcessRunner { exe, args in
            ProcessResult(executable: exe, arguments: args, exitCode: 0, stdout: "", stderr: "")
        }

        let service = AppUpdateService(
            httpClient: httpClient,
            processRunner: runner,
            repository: "jue/MiniBeam",
            currentVersionProvider: { "1.0.0" },
            architecture: "arm64"
        )

        let first = try await service.checkForUpdates(ignoreCache: false)
        if case .updateAvailable(let release) = first {
            #expect(release.versionString == "1.1.0")
        } else {
            Issue.record("Expected updateAvailable on first check")
        }

        // Second check hits 304 Not Modified and still returns cached 1.1.0 update
        let second = try await service.checkForUpdates(ignoreCache: false)
        if case .updateAvailable(let release) = second {
            #expect(release.versionString == "1.1.0")
        } else {
            Issue.record("Expected updateAvailable on 304 cached check")
        }

        // 404 when repository has no releases -> upToDate instead of throwing
        let notFoundClient = MockUpdateHTTPClient { request in
            let resp = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(), resp)
        }
        let emptyRepoService = AppUpdateService(
            httpClient: notFoundClient,
            processRunner: runner,
            repository: "jue/MiniBeam",
            currentVersionProvider: { "1.0.0" }
        )
        let emptyResult = try await emptyRepoService.checkForUpdates()
        #expect(emptyResult == .upToDate(currentVersion: SemanticVersion(major: 1, minor: 0, patch: 0)))
    }

    @Test("Prepares update by verifying SHA256SUMS.txt, extracting bundle, and rejecting tampered archives")
    func prepareUpdateVerifiesChecksumAndBundle() async throws {
        let fakeArchiveBytes = Data("fake-minibeam-zip-payload-v1.1.0".utf8)
        let validHash = SHA256.hash(data: fakeArchiveBytes).map { String(format: "%02x", $0) }.joined()
        let zipName = "MiniBeam-1.1.0-macos-arm64.zip"
        let sumsContent = """
        0000000000000000000000000000000000000000000000000000000000000000  MiniBeam-1.1.0-macos-arm64.dmg
        \(validHash)  \(zipName)
        """

        let parsedSums = AppUpdateService.parseSHA256Sums(sumsContent)
        #expect(parsedSums[zipName] == validHash)

        let release = AppReleaseInfo(
            version: SemanticVersion(major: 1, minor: 1, patch: 0),
            tagName: "v1.1.0",
            title: "MiniBeam v1.1.0",
            notes: "Update notes",
            htmlURL: URL(string: "https://github.com/jue/MiniBeam/releases/tag/v1.1.0")!,
            zipAsset: AppReleaseAsset(
                name: zipName,
                downloadURL: URL(string: "https://example.com/\(zipName)")!,
                size: Int64(fakeArchiveBytes.count)
            ),
            checksumAsset: AppReleaseAsset(
                name: "SHA256SUMS.txt",
                downloadURL: URL(string: "https://example.com/SHA256SUMS.txt")!,
                size: Int64(sumsContent.utf8.count)
            )
        )

        // Case 1: Valid SHA-256 + valid extracted .app bundle
        let validClient = MockUpdateHTTPClient(
            dataHandler: { request in
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
                return (Data(sumsContent.utf8), resp)
            },
            downloadHandler: { _, destinationURL, onProgress in
                try fakeArchiveBytes.write(to: destinationURL)
                onProgress(Int64(fakeArchiveBytes.count), Int64(fakeArchiveBytes.count))
            }
        )

        let runner = MockProcessRunner { executable, arguments in
            if executable == "/usr/bin/ditto" {
                let extractDir = URL(fileURLWithPath: arguments[3], isDirectory: true)
                let appDir = extractDir.appendingPathComponent("MiniBeam.app", isDirectory: true)
                let macOSDir = appDir.appendingPathComponent("Contents/MacOS", isDirectory: true)
                try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)

                let infoPlist: [String: Any] = [
                    "CFBundleIdentifier": "com.minibeam.app",
                    "CFBundleExecutable": "MiniBeam",
                    "CFBundleShortVersionString": "1.1.0",
                ]
                let plistData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
                try plistData.write(to: appDir.appendingPathComponent("Contents/Info.plist"))

                let binURL = macOSDir.appendingPathComponent("MiniBeam")
                try Data("#!/bin/sh\nexit 0\n".utf8).write(to: binURL)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binURL.path)
            }
            return ProcessResult(executable: executable, arguments: arguments, exitCode: 0, stdout: "", stderr: "")
        }

        let service = AppUpdateService(
            httpClient: validClient,
            processRunner: runner,
            repository: "jue/MiniBeam",
            currentVersionProvider: { "1.0.0" },
            bundleIdentifierProvider: { "com.minibeam.app" },
            architecture: "arm64"
        )

        let prepared = try await service.prepareUpdate(for: release) { _ in }
        defer { try? FileManager.default.removeItem(at: prepared.stagingDirectory) }
        #expect(FileManager.default.fileExists(atPath: prepared.extractedAppBundleURL.path))
        #expect(prepared.extractedAppBundleURL.lastPathComponent == "MiniBeam.app")

        // Case 2: Tampered archive -> fails with checksumMismatch and cleans up staging directory
        let tamperedClient = MockUpdateHTTPClient(
            dataHandler: { request in
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
                return (Data(sumsContent.utf8), resp)
            },
            downloadHandler: { _, destinationURL, _ in
                try Data("tampered-corrupted-bytes".utf8).write(to: destinationURL)
            }
        )

        let tamperedService = AppUpdateService(
            httpClient: tamperedClient,
            processRunner: runner,
            repository: "jue/MiniBeam",
            currentVersionProvider: { "1.0.0" },
            bundleIdentifierProvider: { "com.minibeam.app" },
            architecture: "arm64"
        )

        await #expect(throws: AppUpdateError.self) {
            _ = try await tamperedService.prepareUpdate(for: release) { _ in }
        }
    }

    @Test("GlobalSettings backward-compatibly defaults autoCheckUpdates to true")
    func globalSettingsBackwardCompatibility() throws {
        let legacyJSON = """
        {
          "weChatCLIPath": "/Applications/wechatwebdevtools.app/Contents/MacOS/cli",
          "defaultLocalBaseDir": "~/MiniBeam",
          "quitBehavior": "ask",
          "launchAtLogin": false
        }
        """
        let decoded = try JSONDecoder().decode(GlobalSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.autoCheckUpdates == true)
        #expect(decoded.skippedUpdateVersion == nil)
    }
}
