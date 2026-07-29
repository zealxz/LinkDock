import Foundation

struct HostServiceEndpoint: Hashable, Sendable {
    let serviceName: String
    let host: String
    let port: UInt16
}

struct AuthenticatedHostDevice: Identifiable, Hashable, Sendable {
    let id: String
    let serviceName: String
    let host: String
    let port: UInt16
    let accessibilityEnabled: Bool
    let commandsEnabled: Bool
    /// `nil` keeps paired Hosts released before the explicit gesture-capability
    /// signal compatible. Newer Hosts report whether Android is actually able
    /// to inject screen touches, separately from hardware-style actions.
    let gesturesEnabled: Bool?
    let screenSharingEnabled: Bool
    /// Older Host versions do not report lock state, so this remains optional
    /// for a backwards-compatible authenticated handshake.
    let screenLocked: Bool?
    let authenticatedAt: Date
}

enum HostRemoteAction: String, CaseIterable, Identifiable, Sendable {
    case back
    case home
    case recents
    case swipeLeft
    case swipeRight
    case swipeUp
    case swipeDown
    case volumeDown
    case volumeUp
    case wake
    case lock
    case notifications

    var id: String { rawValue }

    var title: String {
        switch self {
        case .back: "返回"
        case .home: "主页"
        case .recents: "最近任务"
        case .swipeLeft: "左滑"
        case .swipeRight: "右滑"
        case .swipeUp: "上滑"
        case .swipeDown: "下滑"
        case .volumeDown: "音量−"
        case .volumeUp: "音量+"
        case .wake: "唤醒"
        case .lock: "锁屏"
        case .notifications: "通知栏"
        }
    }

    var systemImage: String {
        switch self {
        case .back: "arrow.uturn.backward"
        case .home: "house.fill"
        case .recents: "square.on.square"
        case .swipeLeft: "arrow.left"
        case .swipeRight: "arrow.right"
        case .swipeUp: "arrow.up"
        case .swipeDown: "arrow.down"
        case .volumeDown: "speaker.minus.fill"
        case .volumeUp: "speaker.plus.fill"
        case .wake: "sun.max.fill"
        case .lock: "lock.fill"
        case .notifications: "bell.fill"
        }
    }

    /// Android accepts only a small set of benign hardware-style actions on
    /// the secure lock surface. Keep those discoverable, while preventing the
    /// workspace from implying that normal app navigation or touch control is
    /// available before the owner has unlocked the phone.
    var remainsAvailableWhileScreenLocked: Bool {
        switch self {
        case .wake, .volumeDown, .volumeUp:
            true
        case .back, .home, .recents, .swipeLeft, .swipeRight,
                .swipeUp, .swipeDown, .lock, .notifications:
            false
        }
    }

    var requiresTouchGesture: Bool {
        switch self {
        case .swipeLeft, .swipeRight, .swipeUp, .swipeDown:
            true
        case .back, .home, .recents, .volumeDown, .volumeUp, .wake, .lock, .notifications:
            false
        }
    }
}

struct HostRemoteCommand: Encodable, Sendable {
    /// Byte budget for the clipboard text *after* JSON escaping. The wire
    /// line is `frame{counter, base64url(AES-GCM(innerJSON))}` and installed
    /// phone Hosts enforce a 16 384-character line bound; the inner JSON must
    /// therefore stay ≤ (16384 − envelope) × 3/4 − GCM tag. 11 500 escaped
    /// bytes leaves ~800 characters of margin for the envelope and counter.
    static let maximumClipboardEscapedBytes = 11_500

    let type = "command"
    let id: String
    let action: String
    let x: Double?
    let y: Double?
    let endX: Double?
    let endY: Double?
    let durationMs: Int?
    let text: String?
    let packageName: String?

    init(action: HostRemoteAction) {
        id = UUID().uuidString.lowercased()
        self.action = action.rawValue
        x = nil
        y = nil
        endX = nil
        endY = nil
        durationMs = nil
        text = nil
        packageName = nil
    }

    init(tapX: Double, y tapY: Double) {
        id = UUID().uuidString.lowercased()
        action = "tap"
        x = min(max(tapX, 0), 1)
        y = min(max(tapY, 0), 1)
        endX = nil
        endY = nil
        durationMs = nil
        text = nil
        packageName = nil
    }

    /// Explicit Mac-to-phone clipboard push. Truncation is computed against
    /// the escaped-and-encrypted wire size — not the character count — so an
    /// oversized paste degrades predictably instead of blowing past the phone
    /// Host's session line bound and tearing down the whole connection.
    init(clipboardText: String) {
        id = UUID().uuidString.lowercased()
        action = "setClipboard"
        x = nil
        y = nil
        endX = nil
        endY = nil
        durationMs = nil
        text = Self.truncatedClipboardText(clipboardText)
        packageName = nil
    }

    /// Launches only an installed application's exported launcher activity.
    /// Package names are validated locally before they ever reach the wire.
    init?(packageName: String) {
        let normalized = packageName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidAndroidPackageName(normalized) else { return nil }
        id = UUID().uuidString.lowercased()
        action = "launchApp"
        x = nil
        y = nil
        endX = nil
        endY = nil
        durationMs = nil
        text = nil
        self.packageName = normalized
    }

    static func isValidAndroidPackageName(_ value: String) -> Bool {
        guard value.count <= 255,
              let expression = try? NSRegularExpression(
                pattern: #"^[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+$"#
              )
        else { return false }
        return expression.firstMatch(
            in: value,
            range: NSRange(value.startIndex..., in: value)
        ) != nil
    }

    /// Truncates at grapheme-cluster boundaries so the JSON-escaped UTF-8
    /// representation fits within `maximumClipboardEscapedBytes`.
    static func truncatedClipboardText(_ value: String) -> String {
        var escapedBytes = 0
        var end = value.startIndex
        for index in value.indices {
            var characterBytes = 0
            for scalar in value[index].unicodeScalars {
                switch scalar {
                case "\"", "\\":
                    characterBytes += 2
                case "\n", "\r", "\t":
                    characterBytes += 2
                case let scalar where scalar.value < 0x20:
                    // JSONEncoder emits \u00XX for other control characters.
                    characterBytes += 6
                case let scalar where scalar.value < 0x80:
                    characterBytes += 1
                case let scalar where scalar.value < 0x800:
                    characterBytes += 2
                case let scalar where scalar.value < 0x1_0000:
                    characterBytes += 3
                default:
                    characterBytes += 4
                }
            }
            if escapedBytes + characterBytes > maximumClipboardEscapedBytes {
                break
            }
            escapedBytes += characterBytes
            end = value.index(after: index)
        }
        return String(value[value.startIndex..<end])
    }

    init(
        swipeFromX startX: Double,
        y startY: Double,
        toX finishX: Double,
        y finishY: Double,
        durationMs: Int = 300
    ) {
        id = UUID().uuidString.lowercased()
        action = "swipe"
        x = min(max(startX, 0), 1)
        y = min(max(startY, 0), 1)
        endX = min(max(finishX, 0), 1)
        endY = min(max(finishY, 0), 1)
        self.durationMs = min(max(durationMs, 1), 10_000)
        text = nil
        packageName = nil
    }

    /// UI-only left/right shortcuts deliberately reuse the stable generic
    /// swipe command. That lets a newly packaged Mac client work immediately
    /// with an already-authorized phone Host, without forcing an Android
    /// update (which some Android versions treat as a new Accessibility
    /// confirmation).
    static func shortcut(for action: HostRemoteAction) -> HostRemoteCommand {
        switch action {
        case .swipeLeft:
            HostRemoteCommand(
                swipeFromX: 0.76,
                y: 0.5,
                toX: 0.24,
                y: 0.5,
                durationMs: 280
            )
        case .swipeRight:
            HostRemoteCommand(
                swipeFromX: 0.24,
                y: 0.5,
                toX: 0.76,
                y: 0.5,
                durationMs: 280
            )
        case .swipeUp:
            HostRemoteCommand(
                swipeFromX: 0.5,
                y: 0.76,
                toX: 0.5,
                y: 0.24,
                durationMs: 280
            )
        case .swipeDown:
            HostRemoteCommand(
                swipeFromX: 0.5,
                y: 0.24,
                toX: 0.5,
                y: 0.76,
                durationMs: 280
            )
        default:
            HostRemoteCommand(action: action)
        }
    }
}

enum HostDiscoveryError: LocalizedError {
    case connectionFailed(String)
    case invalidStatus
    case notPaired
    case keychainUnavailable(Int32)
    case authenticationFailed
    case invalidEncryptedResponse
    case commandsUnavailable
    case commandRejected

    var errorDescription: String? {
        switch self {
        case let .connectionFailed(message):
            "手机端连接失败：\(message)"
        case .invalidStatus:
            "手机端返回了无效状态"
        case .notPaired:
            "这台手机还没有与当前 Mac 安全配对"
        case let .keychainUnavailable(status):
            "无法读取钥匙串中的配对密钥（错误 \(status)），请解锁钥匙串后重试；无需重新配对"
        case .authenticationFailed:
            "手机端双向认证失败"
        case .invalidEncryptedResponse:
            "手机端的加密响应无效"
        case .commandsUnavailable:
            "手机尚未开启“远程手机控制”辅助功能权限"
        case .commandRejected:
            "手机拒绝了这次控制操作"
        }
    }
}
