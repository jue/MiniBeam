import Foundation
import os

public struct ProcessResult: Sendable, Equatable {
    public let executable: String
    public let arguments: [String]
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let duration: TimeInterval

    public init(
        executable: String,
        arguments: [String],
        exitCode: Int32,
        stdout: String,
        stderr: String,
        duration: TimeInterval = 0
    ) {
        self.executable = executable
        self.arguments = arguments
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.duration = duration
    }

    public var succeeded: Bool { exitCode == 0 }

    public var combinedOutput: String {
        [stdout.trimmingCharacters(in: .whitespacesAndNewlines),
         stderr.trimmingCharacters(in: .whitespacesAndNewlines)]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

public protocol ProcessRunning: Sendable {
    func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        logSource: String?,
        quietLog: Bool
    ) async throws -> ProcessResult

    func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        logSource: String?,
        quietLog: Bool,
        extraEnvironment: [String: String]
    ) async throws -> ProcessResult
}

public extension ProcessRunning {
    func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval = 15,
        logSource: String? = nil,
        quietLog: Bool = false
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
        timeout: TimeInterval = 15,
        logSource: String? = nil,
        quietLog: Bool = false,
        extraEnvironment: [String: String]
    ) async throws -> ProcessResult {
        try await run(
            executable: executable,
            arguments: arguments,
            timeout: timeout,
            logSource: logSource,
            quietLog: quietLog
        )
    }
}

private final class LockedDataBuffer: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: Data())

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock { $0.append(data) }
    }

    func snapshot() -> Data {
        lock.withLock { $0 }
    }
}

private final class ExecutionGate: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: false)

    func claimOnce() -> Bool {
        lock.withLock { finished in
            if finished { return false }
            finished = true
            return true
        }
    }
}

private final class ProcessBox: @unchecked Sendable {
    let process: Process

    init(_ process: Process) {
        self.process = process
    }

    func terminateGracefully() {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        if pid > 0 {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
                if self.process.isRunning {
                    kill(pid, SIGKILL)
                }
            }
        }
    }
}

public final class SystemProcessRunner: ProcessRunning {
    private let environmentResolver: EnvironmentResolver
    private let logBuffer: LogBuffer?

    public init(
        environmentResolver: EnvironmentResolver = .init(),
        logBuffer: LogBuffer? = nil
    ) {
        self.environmentResolver = environmentResolver
        self.logBuffer = logBuffer
    }

    public func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval = 15,
        logSource: String? = nil,
        quietLog: Bool = false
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

    public func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval = 15,
        logSource: String? = nil,
        quietLog: Bool = false,
        extraEnvironment: [String: String]
    ) async throws -> ProcessResult {
        let resolvedPath: String
        if let path = environmentResolver.resolveExecutable(named: executable) {
            resolvedPath = path
        } else {
            if let logBuffer {
                await logBuffer.append(
                    level: .error,
                    source: logSource ?? "Process",
                    message: "找不到可执行文件: \(executable)"
                )
            }
            if executable == "mutagen" || URL(fileURLWithPath: executable).lastPathComponent == "mutagen" {
                throw MiniBeamError.mutagenNotFound
            }
            throw MiniBeamError.unknown("找不到可执行文件: \(executable)")
        }

        let startTime = Date()
        let commandDisplay = ([URL(fileURLWithPath: resolvedPath).lastPathComponent] + arguments).joined(separator: " ")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: resolvedPath)
        process.arguments = arguments
        process.environment = environmentResolver.buildEnvironment(extraEnvironment: extraEnvironment)
        process.standardInput = FileHandle.nullDevice

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdoutBuffer = LockedDataBuffer()
        let stderrBuffer = LockedDataBuffer()

        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                stdoutBuffer.append(chunk)
            }
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                stderrBuffer.append(chunk)
            }
        }

        let gate = ExecutionGate()
        let box = ProcessBox(process)

        let result: ProcessResult = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timeoutTask: Task<Void, Never>? = timeout > 0 ? Task {
                    let nanos = UInt64(timeout * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: nanos)
                    guard !Task.isCancelled else { return }
                    guard gate.claimOnce() else { return }
                    box.terminateGracefully()
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(
                        throwing: MiniBeamError.processTimedOut(command: commandDisplay, seconds: timeout)
                    )
                } : nil

                process.terminationHandler = { finishedProcess in
                    timeoutTask?.cancel()
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil

                    let remainingStdout = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let remainingStderr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    stdoutBuffer.append(remainingStdout)
                    stderrBuffer.append(remainingStderr)

                    guard gate.claimOnce() else { return }

                    let duration = Date().timeIntervalSince(startTime)
                    let outStr = String(data: stdoutBuffer.snapshot(), encoding: .utf8) ?? ""
                    let errStr = String(data: stderrBuffer.snapshot(), encoding: .utf8) ?? ""

                    continuation.resume(returning: ProcessResult(
                        executable: resolvedPath,
                        arguments: arguments,
                        exitCode: finishedProcess.terminationStatus,
                        stdout: outStr,
                        stderr: errStr,
                        duration: duration
                    ))
                }

                do {
                    try process.run()
                } catch {
                    timeoutTask?.cancel()
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    if gate.claimOnce() {
                        continuation.resume(throwing: MiniBeamError.unknown(error.localizedDescription))
                    }
                }
            }
        } onCancel: {
            if gate.claimOnce() {
                box.terminateGracefully()
            }
        }

        if let logBuffer, (!quietLog || !result.succeeded) {
            let level: LogLevel = result.succeeded ? .info : .error
            let durationMs = Int(result.duration * 1000)
            let detail = result.succeeded ? nil : result.combinedOutput
            await logBuffer.append(
                level: level,
                source: logSource ?? "Process",
                message: "\(commandDisplay) [exit=\(result.exitCode), \(durationMs)ms]",
                detail: detail
            )
        }

        return result
    }
}
