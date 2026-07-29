import Foundation

/// Keeps settings copy truthful even when a user has changed one of the
/// privacy-sensitive defaults. The summary is deliberately pure so it can be
/// verified without rendering a SwiftUI settings scene.
enum SettingsPrivacySummary {
    static func text(audioEnabled: Bool, clipboardSyncEnabled: Bool) -> String {
        switch (audioEnabled, clipboardSyncEnabled) {
        case (false, false):
            "音频与剪贴板同步均已关闭，以优先保证兼容性和隐私。"
        case (true, false):
            "音频转发已开启（需要 Android 11+）；剪贴板同步仍处于关闭状态。"
        case (false, true):
            "剪贴板同步已开启；手机应用可能读取 Mac 剪贴板内容。音频转发仍处于关闭状态。"
        case (true, true):
            "音频转发与剪贴板同步均已开启。请仅在你信任的手机上保持此设置。"
        }
    }
}
