import Foundation

/// The control workspace has several independently reported capabilities:
/// discovery can say the phone is online while the encrypted video stream is
/// still connecting, Android can permit hardware actions without accepting
/// touch gestures, and the lock screen intentionally hides its pixels.  Keep
/// those combinations in one semantic state so the header, stage, inspector,
/// and input surface cannot contradict one another.
enum HostWorkspacePhase: Equatable, Sendable {
    case failed
    case connecting
    case secureUnlock(isRecoveringChannel: Bool)
    case waitingForScreenShare
    case waitingForFirstFrame
    case viewOnly
    case shortcutControl
    case directControl

    var statusText: String {
        switch self {
        case .failed: "需要处理"
        case .connecting: "正在连接"
        case let .secureUnlock(isRecoveringChannel):
            isRecoveringChannel ? "正在恢复安全解锁" : "等待安全解锁"
        case .waitingForScreenShare: "等待屏幕共享"
        case .waitingForFirstFrame: "正在接收画面"
        case .viewOnly: "正在查看"
        case .shortcutControl: "快捷控制"
        case .directControl: "正在控制"
        }
    }
}

/// One source of truth for the control workspace's visible availability.
/// Keeping the title, bottom hint, gesture surface, and command rail aligned
/// matters most on Android's protected lock screen, where a live encrypted
/// video session must not be presented as normal app control.
enum HostControlPresentation {
    /// Resolve every independently reported signal to the single state that
    /// the owner should perceive.  A retained old video frame must not make a
    /// reconnect look interactive, and a real lock screen must have a visible
    /// recovery route even before a new video frame arrives.
    static func phase(
        isConnecting: Bool,
        hasFirstFrame: Bool,
        screenSharingEnabled: Bool,
        commandsEnabled: Bool,
        gesturesEnabled: Bool = true,
        screenLocked: Bool,
        isRecoveringUnlockChannel: Bool,
        hasFailure: Bool
    ) -> HostWorkspacePhase {
        // A confirmed Android lock state is a security workflow, not a video
        // transport state. Keep its owner-operated unlock route visible even
        // when the decoder has also failed or the retained frame is currently
        // reconnecting; otherwise a secondary stream error can make the PIN
        // action appear to vanish again.
        if screenLocked {
            return .secureUnlock(isRecoveringChannel: isRecoveringUnlockChannel)
        }
        if hasFailure { return .failed }
        if isConnecting { return .connecting }
        if hasFirstFrame {
            if !commandsEnabled { return .viewOnly }
            return gesturesEnabled ? .directControl : .shortcutControl
        }
        if !screenSharingEnabled { return .waitingForScreenShare }
        return .waitingForFirstFrame
    }

    /// A rejected encrypted input command is a capability change on the
    /// phone, not a video-transport failure. Keeping the last decoded frame
    /// visible lets the owner correct the on-device setting instead of being
    /// thrown onto a generic reconnect error after one unsuccessful tap.
    static func isRecoverableControlError(_ error: Error) -> Bool {
        guard let hostError = error as? HostDiscoveryError else { return false }
        return switch hostError {
        case .commandRejected, .commandsUnavailable:
            true
        default:
            false
        }
    }

    static func statusText(
        isConnecting: Bool,
        hasFirstFrame: Bool,
        screenSharingEnabled: Bool,
        commandsEnabled: Bool,
        gesturesEnabled: Bool = true,
        screenLocked: Bool,
        isRecoveringUnlockChannel: Bool,
        hasFailure: Bool
    ) -> String {
        phase(
            isConnecting: isConnecting,
            hasFirstFrame: hasFirstFrame,
            screenSharingEnabled: screenSharingEnabled,
            commandsEnabled: commandsEnabled,
            gesturesEnabled: gesturesEnabled,
            screenLocked: screenLocked,
            isRecoveringUnlockChannel: isRecoveringUnlockChannel,
            hasFailure: hasFailure
        ).statusText
    }

    static func connectionHint(
        isConnecting: Bool = false,
        hasFirstFrame: Bool = true,
        screenSharingEnabled: Bool,
        commandsEnabled: Bool,
        gesturesEnabled: Bool = true,
        screenLocked: Bool,
        isRecoveringUnlockChannel: Bool,
        hasFailure: Bool = false
    ) -> String {
        switch phase(
            isConnecting: isConnecting,
            hasFirstFrame: hasFirstFrame,
            screenSharingEnabled: screenSharingEnabled,
            commandsEnabled: commandsEnabled,
            gesturesEnabled: gesturesEnabled,
            screenLocked: screenLocked,
            isRecoveringUnlockChannel: isRecoveringUnlockChannel,
            hasFailure: hasFailure
        ) {
        case .failed:
            return "画面需要重新连接或在手机确认共享状态"
        case .connecting:
            return "正在建立加密画面通道"
        case let .secureUnlock(isRecoveringChannel):
            return isRecoveringChannel
                ? "正在恢复已信任的 PIN 解锁通道"
                : "安全画面：输入 PIN 后自动恢复控制"
        case .waitingForScreenShare:
            return "在手机确认屏幕共享后，画面会自动显示"
        case .waitingForFirstFrame:
            return "手机已经确认，正在接收第一帧画面"
        case .viewOnly:
            return "画面已显示；在手机开启控制权限后可点击或拖动"
        case .shortcutControl:
            return "快捷控制可用；请在手机重新开启“远程手机控制”以恢复点击和滑动"
        case .directControl:
            return "可直接点击或拖动画面"
        }
    }

    static func allowsDirectManipulation(
        hasActiveSession: Bool,
        commandsEnabled: Bool,
        gesturesEnabled: Bool = true,
        screenLocked: Bool
    ) -> Bool {
        hasActiveSession && commandsEnabled && gesturesEnabled && !screenLocked
    }

    static func allows(
        _ action: HostRemoteAction,
        hasActiveSession: Bool,
        commandsEnabled: Bool,
        gesturesEnabled: Bool = true,
        screenLocked: Bool
    ) -> Bool {
        guard hasActiveSession, commandsEnabled else { return false }
        guard !action.requiresTouchGesture || gesturesEnabled else { return false }
        return !screenLocked || action.remainsAvailableWhileScreenLocked
    }
}
