import Foundation

final class RuntimeCleanup: @unchecked Sendable {
    static let shared = RuntimeCleanup()

    private let lock = NSLock()
    private var runtime: ToolRuntime?

    private init() {}

    func configure(runtime: ToolRuntime) {
        lock.lock()
        self.runtime = runtime
        lock.unlock()
    }

    func terminateAll() {
        ChildProcessRegistry.shared.terminateAll()

        lock.lock()
        let configuredRuntime = runtime
        runtime = nil
        lock.unlock()

        guard let configuredRuntime else { return }
        let process = Process()
        process.executableURL = configuredRuntime.adbURL
        process.arguments = ["kill-server"]
        process.environment = configuredRuntime.environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            // App termination must continue even if ADB was already gone.
        }
    }
}
