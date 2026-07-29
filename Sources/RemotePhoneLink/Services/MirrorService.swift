import Foundation

struct MirrorConfiguration: Sendable {
    let profile: StreamProfile
    let controlInputMode: ResolvedControlInputMode
    let audioEnabled: Bool
    let clipboardSyncEnabled: Bool
    /// scrcpy `--new-display`: mirror into an independent virtual display so
    /// the phone screen can stay off while the Mac gets its own workspace.
    /// Requires Android 10+; scrcpy reports a clear error on older phones.
    var virtualDisplayEnabled = false
    /// scrcpy `--keyboard=uhid`: kernel-level keyboard with full layout
    /// support. Falls back to the compatible `sdk` injection when disabled.
    var uhidKeyboardEnabled = false
}

final class MirrorSession: @unchecked Sendable {
    let device: DeviceDescriptor
    let configuration: MirrorConfiguration
    let process: ManagedProcess

    init(device: DeviceDescriptor, configuration: MirrorConfiguration, process: ManagedProcess) {
        self.device = device
        self.configuration = configuration
        self.process = process
    }

    func stop() { process.terminate() }
}

protocol MirrorServicing: Sendable {
    func version() async throws -> String
    func start(device: DeviceDescriptor, configuration: MirrorConfiguration) async throws -> MirrorSession
}

final class MirrorService: MirrorServicing, @unchecked Sendable {
    private let runtime: ToolRuntime
    private let runner: ProcessRunning

    init(runtime: ToolRuntime, runner: ProcessRunning = ProcessRunner()) {
        self.runtime = runtime
        self.runner = runner
    }

    func version() async throws -> String {
        let result = try await runner.run(
            executable: runtime.scrcpyURL,
            arguments: ["--version"],
            environment: runtime.environment,
            timeout: 10
        )
        guard result.exitCode == 0 else {
            throw SessionError.commandFailed(result.combinedOutput)
        }
        return result.output
            .split(separator: "\n")
            .first
            .map(String.init) ?? "scrcpy"
    }

    func start(
        device: DeviceDescriptor,
        configuration: MirrorConfiguration
    ) async throws -> MirrorSession {
        // A screen that was turned off remains black until Android receives a
        // wake event.  Do this before scrcpy starts so the first frame is
        // useful, and keep simulating activity for the lifetime of the
        // session.  A secure lock screen is intentionally not bypassed.
        _ = try? await runner.run(
            executable: runtime.adbURL,
            arguments: ["-s", device.serial, "shell", "input", "keyevent", "224"],
            environment: runtime.environment,
            timeout: 5
        )

        let arguments = MirrorService.launchArguments(
            device: device,
            configuration: configuration
        )

        let managed = try runner.launch(
            executable: runtime.scrcpyURL,
            arguments: arguments,
            environment: runtime.environment
        )
        try await Task.sleep(for: .milliseconds(900))

        if !managed.isRunning {
            let result = await managed.waitForExit()
            let message = result.combinedOutput.isEmpty ? "退出码 \(result.exitCode)" : result.combinedOutput
            throw SessionError.mirrorFailed(PrivacySanitizer.log(message))
        }

        return MirrorSession(device: device, configuration: configuration, process: managed)
    }

    /// Pure argument assembly, kept separate from process launching so the
    /// scrcpy invocation stays locked by tests.
    static func launchArguments(
        device: DeviceDescriptor,
        configuration: MirrorConfiguration
    ) -> [String] {
        var arguments = [
            "--serial=\(device.serial)",
            "--video-codec=h264",
            "--max-size=\(configuration.profile.maxSize)",
            "--max-fps=\(configuration.profile.maxFPS)",
            "--video-bit-rate=\(configuration.profile.bitRate)",
            "--window-title=LinkDock · \(device.displayName)",
            "--disable-screensaver",
            "--keep-active",
            configuration.controlInputMode.scrcpyMouseArgument,
            configuration.uhidKeyboardEnabled ? "--keyboard=uhid" : "--keyboard=sdk",
        ]

        if configuration.virtualDisplayEnabled {
            // Follow the phone's native resolution; scrcpy sizes the new
            // display itself and --max-size above still caps the stream.
            arguments.append("--new-display")
        }
        if !configuration.audioEnabled {
            arguments.append("--no-audio")
        }
        if !configuration.clipboardSyncEnabled {
            arguments.append("--no-clipboard-autosync")
        }
        return arguments
    }
}
