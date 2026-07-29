import Foundation

enum RemoteControlAction: String, CaseIterable, Identifiable, Sendable {
    case back
    case home
    case recentApps
    case swipeLeft
    case swipeRight
    case swipeUp
    case swipeDown
    case volumeUp
    case volumeDown
    case wake
    case sleep
    case rotate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .back: "返回"
        case .home: "主页"
        case .recentApps: "最近任务"
        case .swipeLeft: "左滑"
        case .swipeRight: "右滑"
        case .swipeUp: "上滑"
        case .swipeDown: "下滑"
        case .volumeUp: "音量增"
        case .volumeDown: "音量减"
        case .wake: "唤醒屏幕"
        case .sleep: "锁屏"
        case .rotate: "旋转"
        }
    }

    var systemImage: String {
        switch self {
        case .back: "arrow.backward"
        case .home: "house"
        case .recentApps: "square.on.square"
        case .swipeLeft: "arrow.left"
        case .swipeRight: "arrow.right"
        case .swipeUp: "arrow.up"
        case .swipeDown: "arrow.down"
        case .volumeUp: "speaker.plus"
        case .volumeDown: "speaker.minus"
        case .wake: "sun.max"
        case .sleep: "lock"
        case .rotate: "rotate.right"
        }
    }

    var keyCode: Int? {
        switch self {
        case .back: 4
        case .home: 3
        case .recentApps: 187
        case .swipeLeft, .swipeRight, .swipeUp, .swipeDown: nil
        case .volumeUp: 24
        case .volumeDown: 25
        case .wake: 224
        case .sleep: 223
        case .rotate: nil
        }
    }
}

protocol ADBServicing: Sendable {
    func version() async throws -> String
    func listDevices(enrich: Bool) async throws -> [DeviceDescriptor]
    func enableWiFi(for serial: String) async throws -> String
    func connectWiFi(address: String) async throws -> DeviceDescriptor
    func disconnectWiFi(address: String) async throws
    func switchToUSB(serial: String) async throws
    func perform(_ action: RemoteControlAction, on serial: String) async throws
    func prepareUnlock(on serial: String) async throws
    func submitCredential(_ credential: String, on serial: String) async throws
    func authorizationTimeoutMilliseconds(on serial: String) async throws -> Int?
    func configurePermanentTrust(on serial: String) async throws
}

final class ADBService: ADBServicing, @unchecked Sendable {
    private let runtime: ToolRuntime
    private let runner: ProcessRunning

    init(runtime: ToolRuntime, runner: ProcessRunning = ProcessRunner()) {
        self.runtime = runtime
        self.runner = runner
    }

    func version() async throws -> String {
        let result = try await command(["version"])
        return result.output
            .split(separator: "\n")
            .first(where: { $0.localizedCaseInsensitiveContains("version") })
            .map(String.init) ?? "ADB"
    }

    func listDevices(enrich: Bool = true) async throws -> [DeviceDescriptor] {
        let result = try await command(["devices", "-l"])
        let baseDevices = ADBOutputParser.devices(from: result.output)
        guard enrich else { return baseDevices }

        var enriched: [DeviceDescriptor] = []
        for device in baseDevices {
            guard device.availability == .device else {
                enriched.append(device)
                continue
            }
            enriched.append(await enrichDevice(device))
        }
        return enriched
    }

    func enableWiFi(for serial: String) async throws -> String {
        let route = try await command(["-s", serial, "shell", "ip", "route"])
        guard let address = ADBOutputParser.wifiAddress(from: route.output) else {
            throw SessionError.invalidAddress
        }

        let tcp = try await command(["-s", serial, "tcpip", "5555"], timeout: 30)
        let response = tcp.combinedOutput.lowercased()
        guard response.contains("restarting in tcp mode") || response.contains("already") || tcp.exitCode == 0 else {
            throw SessionError.connectionFailed(tcp.combinedOutput)
        }

        try await Task.sleep(for: .seconds(1))
        _ = try await connectWiFi(address: "\(address):5555")
        return "\(address):5555"
    }

    func connectWiFi(address: String) async throws -> DeviceDescriptor {
        let endpoint = address.contains(":") ? address : "\(address):5555"
        guard isValidEndpoint(endpoint) else { throw SessionError.invalidAddress }

        let result = try await command(["connect", endpoint], timeout: 20)
        let response = result.combinedOutput.lowercased()
        guard response.contains("connected to") || response.contains("already connected") else {
            throw SessionError.connectionFailed(result.combinedOutput)
        }

        try await Task.sleep(for: .milliseconds(500))
        let devices = try await listDevices(enrich: true)
        guard let device = devices.first(where: { $0.serial == endpoint && $0.availability == .device }) else {
            throw SessionError.connectionFailed("ADB 未确认无线设备在线")
        }
        return device
    }

    func disconnectWiFi(address: String) async throws {
        let endpoint = address.contains(":") ? address : "\(address):5555"
        _ = try await command(["disconnect", endpoint])
    }

    func switchToUSB(serial: String) async throws {
        _ = try await command(["-s", serial, "usb"], timeout: 20)
    }

    func perform(_ action: RemoteControlAction, on serial: String) async throws {
        if let keyCode = action.keyCode {
            _ = try await command(["-s", serial, "shell", "input", "keyevent", String(keyCode)])
            return
        }

        switch action {
        case .rotate:
            let rotation = try await command([
                "-s", serial, "shell", "settings", "get", "system", "user_rotation",
            ])
            let current = Int(rotation.output.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            let next = (current + 1) % 4
            _ = try await command([
                "-s", serial, "shell", "settings", "put", "system", "accelerometer_rotation", "0",
            ])
            _ = try await command([
                "-s", serial, "shell", "settings", "put", "system", "user_rotation", String(next),
            ])

        case .swipeLeft, .swipeRight, .swipeUp, .swipeDown:
            let output = try await command(["-s", serial, "shell", "wm", "size"]).output
            guard let size = DeveloperOptionsUIParser.screenSize(from: output) else {
                throw SessionError.connectionFailed("无法读取手机屏幕尺寸")
            }
            let centerX = size.width / 2
            let centerY = size.height / 2
            let leftX = Int(Double(size.width) * 0.24)
            let rightX = Int(Double(size.width) * 0.76)
            let topY = Int(Double(size.height) * 0.24)
            let bottomY = Int(Double(size.height) * 0.76)
            let coordinates: (Int, Int, Int, Int) = switch action {
            case .swipeLeft:
                (rightX, centerY, leftX, centerY)
            case .swipeRight:
                (leftX, centerY, rightX, centerY)
            case .swipeUp:
                (centerX, bottomY, centerX, topY)
            case .swipeDown:
                (centerX, topY, centerX, bottomY)
            default:
                (centerX, centerY, centerX, centerY)
            }
            _ = try await command([
                "-s", serial, "shell", "input", "swipe",
                String(coordinates.0), String(coordinates.1),
                String(coordinates.2), String(coordinates.3), "280",
            ])

        default:
            return
        }
    }

    func prepareUnlock(on serial: String) async throws {
        _ = try await command([
            "-s", serial, "shell", "input", "keyevent", "224",
        ])
        try await Task.sleep(for: .milliseconds(250))

        // Vendor lock screens do not all open their PIN pad after the same
        // event. Wake first, then use the normal upward keyguard gesture and
        // MENU event as best-effort nudges. None of these bypasses a secure
        // credential; the next step still submits only the lock credential the
        // owner types into the protected Mac sheet.
        if let screenSize = try? await command([
            "-s", serial, "shell", "wm", "size",
        ]).output,
           let size = DeveloperOptionsUIParser.screenSize(from: screenSize) {
            let centerX = size.width / 2
            let startY = Int(Double(size.height) * 0.82)
            let endY = Int(Double(size.height) * 0.24)
            _ = try? await command([
                "-s", serial, "shell", "input", "swipe",
                String(centerX), String(startY), String(centerX), String(endY), "220",
            ])
        }
        _ = try? await command([
            "-s", serial, "shell", "input", "keyevent", "82",
        ])
        _ = try? await command([
            "-s", serial, "shell", "cmd", "window", "dismiss-keyguard",
        ])
    }

    func submitCredential(_ credential: String, on serial: String) async throws {
        guard let strokes = PINInputEncoder.keyStrokes(for: credential) else {
            throw SessionError.invalidPIN
        }

        // Clear a partially entered credential without ever putting the
        // owner's actual value in a process argument, log, preference, or
        // shell command. Only non-sensitive Android keycodes are passed.
        let deleteCodes = Array(repeating: "67", count: 64)
        let deleteBatchCount = max(1, (credential.count + deleteCodes.count - 1) / deleteCodes.count)
        for _ in 0..<deleteBatchCount {
            _ = try await command(
                ["-s", serial, "shell", "input", "keyevent"] + deleteCodes
            )
        }

        // Submit one character at a time so the full plaintext credential is
        // never observable as a single process argument. Uppercase letters use
        // KEYCODE_SHIFT_LEFT (59) with Android's keycombination command.
        for stroke in strokes {
            if stroke.modifiers.isEmpty {
                _ = try await command([
                    "-s", serial, "shell", "input", "keyevent", stroke.keyCode,
                ])
            } else {
                _ = try await command(
                    ["-s", serial, "shell", "input", "keycombination"]
                        + stroke.modifiers
                        + [stroke.keyCode]
                )
            }
        }
        _ = try await command([
            "-s", serial, "shell", "input", "keyevent", "66",
        ])

        // Older vendor lock screens may need noticeably longer than one
        // animation frame to dismiss after ENTER. Poll a few times instead of
        // declaring a correct credential failed after one fixed delay.
        for attempt in 0..<6 {
            try await Task.sleep(for: .milliseconds(attempt == 0 ? 650 : 350))
            if try await !isDeviceLocked(serial: serial) {
                return
            }
        }
        throw SessionError.unlockFailed
    }

    func authorizationTimeoutMilliseconds(on serial: String) async throws -> Int? {
        let result = try await command([
            "-s", serial, "shell", "settings", "get", "global", "adb_allowed_connection_time",
        ])
        let value = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value != "null" else { return nil }
        return Int(value)
    }

    func configurePermanentTrust(on serial: String) async throws {
        if try await authorizationTimeoutMilliseconds(on: serial) == 0 { return }

        // AOSP-based devices may allow the shell user to write this setting,
        // while Realme/ColorOS correctly reserves WRITE_SECURE_SETTINGS for
        // the system Settings app. Prefer the direct path, then fall back to
        // the visible Developer Options switch and verify the result.
        _ = try? await command([
            "-s", serial, "shell", "settings", "put", "global", "adb_allowed_connection_time", "0",
        ])
        if try await authorizationTimeoutMilliseconds(on: serial) == 0 { return }

        _ = try await command([
            "-s", serial, "shell", "am", "start", "-a",
            "android.settings.APPLICATION_DEVELOPMENT_SETTINGS",
        ])
        try await Task.sleep(for: .milliseconds(500))

        let screenSize = try await command(["-s", serial, "shell", "wm", "size"]).output
        let size = DeveloperOptionsUIParser.screenSize(from: screenSize) ?? (1080, 2400)
        let centerX = size.width / 2
        let swipeStartY = Int(Double(size.height) * 0.84)
        let swipeEndY = Int(Double(size.height) * 0.2)

        // Settings restores its previous scroll position. Move to the top
        // first so a prior visit below the ADB section cannot hide the switch.
        for _ in 0..<8 {
            _ = try await command([
                "-s", serial, "shell", "input", "swipe",
                String(centerX), String(swipeEndY), String(centerX), String(swipeStartY), "120",
            ])
            try await Task.sleep(for: .milliseconds(60))
        }

        for _ in 0..<12 {
            let hierarchy = try await command(
                ["-s", serial, "exec-out", "uiautomator", "dump", "/dev/tty"],
                timeout: 20
            ).output
            if let point = DeveloperOptionsUIParser.authorizationTimeoutSwitchCenter(
                from: hierarchy
            ) {
                _ = try await command([
                    "-s", serial, "shell", "input", "tap", String(point.x), String(point.y),
                ])
                try await Task.sleep(for: .milliseconds(400))
                if try await authorizationTimeoutMilliseconds(on: serial) == 0 { return }
                break
            }

            _ = try await command([
                "-s", serial, "shell", "input", "swipe",
                String(centerX), String(swipeStartY), String(centerX), String(swipeEndY), "260",
            ])
            try await Task.sleep(for: .milliseconds(120))
        }

        guard try await authorizationTimeoutMilliseconds(on: serial) == 0 else {
            throw SessionError.connectionFailed(
                "请在手机开发者选项中开启“停用 adb 授权超时功能”"
            )
        }
    }

    private func isDeviceLocked(serial: String) async throws -> Bool {
        let trust = try await command(["-s", serial, "shell", "dumpsys", "trust"])
        if trust.output.range(of: #"deviceLocked=(?:1|true)"#, options: .regularExpression) != nil {
            return true
        }
        if trust.output.range(of: #"deviceLocked=(?:0|false)"#, options: .regularExpression) != nil {
            return false
        }

        let window = try await command(["-s", serial, "shell", "dumpsys", "window"])
        return window.output.contains("mDreamingLockscreen=true")
            || window.output.contains("mShowingLockscreen=true")
    }

    private func enrichDevice(_ device: DeviceDescriptor) async -> DeviceDescriptor {
        var copy = device
        copy.model = await property("ro.product.model", serial: device.serial) ?? device.model
        copy.androidVersion = await property("ro.build.version.release", serial: device.serial)
        copy.apiLevel = await property("ro.build.version.sdk", serial: device.serial).flatMap(Int.init)
        if let hardwareSerial = await property("ro.serialno", serial: device.serial) {
            copy.hardwareSerial = hardwareSerial
        } else {
            copy.hardwareSerial = await property("ro.boot.serialno", serial: device.serial)
        }

        if let size = try? await command(["-s", device.serial, "shell", "wm", "size"]).output {
            copy.resolution = size
                .split(whereSeparator: \.isWhitespace)
                .last(where: { $0.contains("x") })
                .map(String.init)
        }
        return copy
    }

    private func property(_ name: String, serial: String) async -> String? {
        guard let output = try? await command(["-s", serial, "shell", "getprop", name]).output else {
            return nil
        }
        let value = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func command(_ arguments: [String], timeout: TimeInterval = 15) async throws -> ProcessResult {
        let result = try await runner.run(
            executable: runtime.adbURL,
            arguments: arguments,
            environment: runtime.environment,
            timeout: timeout
        )
        guard result.exitCode == 0 else {
            let message = result.combinedOutput.isEmpty ? "退出码 \(result.exitCode)" : result.combinedOutput
            throw SessionError.commandFailed(PrivacySanitizer.log(message))
        }
        return result
    }

    private func isValidEndpoint(_ endpoint: String) -> Bool {
        guard let separator = endpoint.lastIndex(of: ":"),
              let port = Int(endpoint[endpoint.index(after: separator)...]),
              (1...65535).contains(port)
        else { return false }

        let host = String(endpoint[..<separator])
        let octetParts = host.split(separator: ".", omittingEmptySubsequences: true)
        if octetParts.count == 4,
           octetParts.allSatisfy({ part in
               guard let value = Int(part) else { return false }
               return (0...255).contains(value)
           }) {
            return true
        }

        // Bonjour resolves Android Wireless Debugging to a local hostname
        // such as `Android.local.`. Arguments are passed directly to Process,
        // never through a shell, but still reject malformed host input.
        guard host.count <= 253,
              host.contains("."),
              host.unicodeScalars.allSatisfy({ scalar in
                  CharacterSet.alphanumerics.contains(scalar)
                      || scalar == "."
                      || scalar == "-"
              })
        else { return false }
        return true
    }
}

enum DeveloperOptionsUIParser {
    static func screenSize(from output: String) -> (width: Int, height: Int)? {
        guard let expression = try? NSRegularExpression(pattern: #"(\d+)x(\d+)"#),
              let match = expression.firstMatch(
                in: output,
                range: NSRange(output.startIndex..., in: output)
              ),
              let widthRange = Range(match.range(at: 1), in: output),
              let heightRange = Range(match.range(at: 2), in: output),
              let width = Int(output[widthRange]),
              let height = Int(output[heightRange])
        else { return nil }
        return (width, height)
    }

    static func authorizationTimeoutSwitchCenter(from hierarchy: String) -> (x: Int, y: Int)? {
        let titles = [
            "停用 adb 授权超时功能",
            "停用 ADB 授权超时功能",
            "Disable adb authorization timeout",
        ]
        guard let titleRange = titles.compactMap({ hierarchy.range(of: $0) })
            .min(by: { $0.lowerBound < $1.lowerBound })
        else { return nil }

        let end = hierarchy.index(
            titleRange.upperBound,
            offsetBy: 3_000,
            limitedBy: hierarchy.endIndex
        ) ?? hierarchy.endIndex
        let suffix = String(hierarchy[titleRange.lowerBound..<end])
        let pattern = #"resource-id="android:id/switch_widget"[^>]*checked="false"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]""#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(
                in: suffix,
                range: NSRange(suffix.startIndex..., in: suffix)
              ),
              match.numberOfRanges == 5,
              let x1Range = Range(match.range(at: 1), in: suffix),
              let y1Range = Range(match.range(at: 2), in: suffix),
              let x2Range = Range(match.range(at: 3), in: suffix),
              let y2Range = Range(match.range(at: 4), in: suffix),
              let x1 = Int(suffix[x1Range]),
              let y1 = Int(suffix[y1Range]),
              let x2 = Int(suffix[x2Range]),
              let y2 = Int(suffix[y2Range])
        else { return nil }
        return ((x1 + x2) / 2, (y1 + y2) / 2)
    }
}
