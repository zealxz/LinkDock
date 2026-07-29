import Foundation

/// Chooses how scrcpy delivers pointer input. Some vendor ROMs permit ADB
/// screen capture but reject API-level injected touch events. UHID presents a
/// real virtual mouse to Android instead, so it is a safe compatibility path
/// without weakening the phone's security settings.
enum ControlInputMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case automatic
    case directTouch
    case compatibilityMouse

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "自动"
        case .directTouch: "普通直点"
        case .compatibilityMouse: "兼容鼠标"
        }
    }

    var summary: String {
        switch self {
        case .automatic: "优先使用普通直点；系统明确拒绝注入时会自动改用兼容鼠标。"
        case .directTouch: "使用标准屏幕坐标点击，体验最接近直接触摸。"
        case .compatibilityMouse: "使用 Android 识别的硬件鼠标，绕开厂商对模拟触控的限制。鼠标会进入相对移动模式。"
        }
    }

    func resolved(for device: DeviceDescriptor) -> ResolvedControlInputMode {
        switch self {
        case .automatic:
            // UHID is a valuable vendor fallback, but it captures the Mac
            // pointer and is surprising as a first-run experience. Start
            // with the normal absolute touch route and let AppModel promote
            // a device only after scrcpy reports a real injection rejection.
            _ = device
            return .directTouch
        case .directTouch:
            return .directTouch
        case .compatibilityMouse:
            return .compatibilityMouse
        }
    }
}

enum ResolvedControlInputMode: String, Codable, Equatable, Sendable {
    case directTouch
    case compatibilityMouse

    var scrcpyMouseArgument: String {
        switch self {
        case .directTouch: "--mouse=sdk"
        case .compatibilityMouse: "--mouse=uhid"
        }
    }

    var title: String {
        switch self {
        case .directTouch: "普通直点"
        case .compatibilityMouse: "兼容鼠标"
        }
    }
}

/// Decides whether a running default input session should transparently
/// recover to the physical-mouse route. scrcpy emits these diagnostics while
/// it is still running, so we can use concrete evidence instead of a broad
/// device-brand guess.
enum ControlInputRecoveryPolicy {
    static func shouldFallbackToCompatibilityMouse(
        userPreference: ControlInputMode,
        activeMode: ResolvedControlInputMode,
        processOutput: String
    ) -> Bool {
        guard userPreference == .automatic, activeMode == .directTouch else {
            return false
        }

        let output = processOutput.lowercased()
        let injectionFailureMarkers = [
            "injecting input events requires",
            "inject_event permission",
            "could not inject",
            "could not inject input",
            "input injection failed",
        ]
        return injectionFailureMarkers.contains { output.contains($0) }
    }
}
