import SwiftUI

// MARK: - Device Status

/// Represents the unified device/connection status for UI display.
/// Each state maps to a specific color, icon, and user-facing text.
enum YQDeviceStatus {
    case online          // Green - fully controllable
    case viewOnly        // Blue/warning - can see but not touch
    case locked          // Warning - screen locked
    case recovering      // Blue progress - reconnecting
    case offline         // Gray - remembered but not reachable
    case unauthorized    // Orange - waiting for phone authorization

    var title: String {
        switch self {
        case .online: "在线 · 可控制"
        case .viewOnly: "在线 · 仅查看"
        case .locked: "在线 · 已锁定"
        case .recovering: "正在恢复连接"
        case .offline: "已记住 · 当前离线"
        case .unauthorized: "等待手机授权"
        }
    }

    var icon: String {
        switch self {
        case .online: "checkmark.circle.fill"
        case .viewOnly: "eye.fill"
        case .locked: "lock.fill"
        case .recovering: "arrow.triangle.2.circlepath"
        case .offline: "wifi.slash"
        case .unauthorized: "exclamationmark.shield.fill"
        }
    }

    var color: Color {
        switch self {
        case .online: YQColor.success
        case .viewOnly: YQColor.info
        case .locked: YQColor.warning
        case .recovering: YQColor.primary
        case .offline: YQColor.textSecondary
        case .unauthorized: YQColor.warning
        }
    }
}

// MARK: - Status Badge View

/// A unified status badge displaying device/connection state.
/// Combines color + icon + text per design system requirement.
struct YQStatusBadge: View {
    let status: YQDeviceStatus

    var body: some View {
        HStack(spacing: 6) {
            if status == .recovering {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.75)
            } else {
                Image(systemName: status.icon)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(status.title)
                .font(YQFont.captionMedium)
        }
        .foregroundStyle(status.color)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            status.color.opacity(0.10),
            in: Capsule()
        )
    }
}
