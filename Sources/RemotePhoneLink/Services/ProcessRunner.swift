import Foundation

struct ProcessResult: Sendable {
    let exitCode: Int32
    let standardOutput: Data
    let standardError: Data

    var output: String { String(decoding: standardOutput, as: UTF8.self) }
    var errorOutput: String { String(decoding: standardError, as: UTF8.self) }
    var combinedOutput: String {
        [output, errorOutput]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

protocol ProcessRunning: Sendable {
    func run(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> ProcessResult

    func launch(
        executable: URL,
        arguments: [String],
        environment: [String: String]
    ) throws -> ManagedProcess
}

final class LockedDataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let limit = 512 * 1024

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        data.append(chunk)
        if data.count > limit {
            data.removeFirst(data.count - limit)
        }
    }

    func snapshot() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

final class ManagedProcess: @unchecked Sendable {
    private let process: Process
    private let outputBuffer: LockedDataBuffer
    private let errorBuffer: LockedDataBuffer
    private let lock = NSLock()
    private var result: ProcessResult?
    private var waiters: [CheckedContinuation<ProcessResult, Never>] = []

    var isRunning: Bool { process.isRunning }
    var processIdentifier: Int32 { process.processIdentifier }
    /// Long-running children (scrcpy) emit actionable errors while they are
    /// still alive. Expose a bounded snapshot so callers can recover without
    /// waiting for the viewer process to exit.
    var outputSnapshot: String { String(decoding: outputBuffer.snapshot(), as: UTF8.self) }
    var errorOutputSnapshot: String { String(decoding: errorBuffer.snapshot(), as: UTF8.self) }
    var combinedOutputSnapshot: String {
        [outputSnapshot, errorOutputSnapshot]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    fileprivate init(
        process: Process,
        outputBuffer: LockedDataBuffer,
        errorBuffer: LockedDataBuffer
    ) {
        self.process = process
        self.outputBuffer = outputBuffer
        self.errorBuffer = errorBuffer
    }

    fileprivate func complete(exitCode: Int32) {
        let completed = ProcessResult(
            exitCode: exitCode,
            standardOutput: outputBuffer.snapshot(),
            standardError: errorBuffer.snapshot()
        )

        lock.lock()
        guard result == nil else {
            lock.unlock()
            return
        }
        result = completed
        let continuations = waiters
        waiters.removeAll()
        lock.unlock()

        continuations.forEach { $0.resume(returning: completed) }
    }

    func waitForExit() async -> ProcessResult {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let result {
                lock.unlock()
                continuation.resume(returning: result)
            } else {
                waiters.append(continuation)
                lock.unlock()
            }
        }
    }

    func terminate() {
        guard process.isRunning else { return }
        process.terminate()

        let runningProcess = process
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
            guard runningProcess.isRunning else { return }
            kill(runningProcess.processIdentifier, SIGKILL)
        }
    }
}

final class ChildProcessRegistry: @unchecked Sendable {
    static let shared = ChildProcessRegistry()

    private let lock = NSLock()
    private var processes: [ObjectIdentifier: Process] = [:]

    private init() {}

    func register(_ process: Process) {
        lock.lock()
        processes[ObjectIdentifier(process)] = process
        lock.unlock()
    }

    func unregister(_ process: Process) {
        lock.lock()
        processes.removeValue(forKey: ObjectIdentifier(process))
        lock.unlock()
    }

    func terminateAll() {
        lock.lock()
        let active = Array(processes.values)
        processes.removeAll()
        lock.unlock()

        active.filter(\.isRunning).forEach { $0.terminate() }
    }
}

final class ProcessRunner: ProcessRunning, @unchecked Sendable {
    func run(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        timeout: TimeInterval = 20
    ) async throws -> ProcessResult {
        let managed = try launch(
            executable: executable,
            arguments: arguments,
            environment: environment
        )

        return try await withThrowingTaskGroup(of: ProcessResult.self) { group in
            group.addTask { await managed.waitForExit() }
            group.addTask {
                try await Task.sleep(for: .seconds(timeout))
                managed.terminate()
                throw SessionError.timedOut(executable.lastPathComponent)
            }

            guard let first = try await group.next() else {
                throw SessionError.commandFailed("进程没有返回结果")
            }
            group.cancelAll()
            return first
        }
    }

    func launch(
        executable: URL,
        arguments: [String],
        environment: [String: String]
    ) throws -> ManagedProcess {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw SessionError.toolsMissing(executable.lastPathComponent)
        }

        let process = Process()
        let standardOutput = Pipe()
        let standardError = Pipe()
        let outputBuffer = LockedDataBuffer()
        let errorBuffer = LockedDataBuffer()

        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = executable.deletingLastPathComponent()
        process.standardOutput = standardOutput
        process.standardError = standardError

        // Signalled when each pipe reaches EOF (all writers closed). Kept
        // separate from process exit: a grandchild that inherited the write
        // end (scrcpy helpers) can hold the pipe open after the child dies.
        let outputDrained = DispatchSemaphore(value: 0)
        let errorDrained = DispatchSemaphore(value: 0)
        standardOutput.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                outputDrained.signal()
            } else {
                outputBuffer.append(chunk)
            }
        }
        standardError.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                errorDrained.signal()
            } else {
                errorBuffer.append(chunk)
            }
        }

        let managed = ManagedProcess(
            process: process,
            outputBuffer: outputBuffer,
            errorBuffer: errorBuffer
        )

        ChildProcessRegistry.shared.register(process)
        do {
            try process.run()
            // Do not rely solely on Process.terminationHandler here.  Under
            // optimized Swift builds it may arrive after the task waiting for
            // the command has already timed out, even though the child exited
            // normally.  A dedicated waiter gives both short ADB commands and
            // the long-running scrcpy session one deterministic completion
            // path.
            let runningProcess = process
            DispatchQueue.global(qos: .utility).async {
                // `Process.waitUntilExit()` can remain blocked on macOS 26
                // even after a very short child has disappeared. Polling the
                // Process state avoids wedging app initialization while still
                // leaving Foundation responsible for reaping the child.
                while runningProcess.isRunning {
                    Thread.sleep(forTimeInterval: 0.02)
                }
                // Give the readability handlers a bounded window to observe
                // EOF. Never block indefinitely here: a surviving grandchild
                // holding the pipe write end must not stop `waitForExit()`
                // from resuming (the UI would never recover after scrcpy
                // exits). Whatever arrived by the deadline is the result.
                let drainDeadline = DispatchTime.now() + .seconds(2)
                _ = outputDrained.wait(timeout: drainDeadline)
                _ = errorDrained.wait(timeout: drainDeadline)
                standardOutput.fileHandleForReading.readabilityHandler = nil
                standardError.fileHandleForReading.readabilityHandler = nil
                ChildProcessRegistry.shared.unregister(runningProcess)
                managed.complete(exitCode: runningProcess.terminationStatus)
            }
            return managed
        } catch {
            ChildProcessRegistry.shared.unregister(process)
            throw SessionError.commandFailed(error.localizedDescription)
        }
    }
}
