import Foundation

/// Tracks long-lived child processes spawned by MiniBeam (e.g., future v1.1 `ssh -N -L` port forwards)
/// and guarantees cleanup on shutdown to prevent zombie processes.
public actor ManagedProcessGroup {
    private var runningProcesses: [String: Process] = [:]
    private let environmentResolver: EnvironmentResolver

    public init(environmentResolver: EnvironmentResolver = .init()) {
        self.environmentResolver = environmentResolver
    }

    public func launch(
        key: String,
        executable: String,
        arguments: [String]
    ) throws {
        stop(key: key)

        guard let path = environmentResolver.resolveExecutable(named: executable) else {
            throw MiniBeamError.unknown("找不到可执行文件: \(executable)")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environmentResolver.buildEnvironment()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        try process.run()
        runningProcesses[key] = process
    }

    public func stop(key: String) {
        guard let process = runningProcesses.removeValue(forKey: key) else { return }
        terminateProcess(process)
    }

    public func stopAll() {
        let processes = runningProcesses.values
        runningProcesses.removeAll()
        for process in processes {
            terminateProcess(process)
        }
    }

    public func activeKeys() -> [String] {
        runningProcesses.compactMap { key, process in
            process.isRunning ? key : nil
        }
    }

    private func terminateProcess(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        if pid > 0 {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) {
                if process.isRunning {
                    kill(pid, SIGKILL)
                }
            }
        }
    }
}
