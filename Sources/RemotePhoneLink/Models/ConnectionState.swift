import Foundation

enum ConnectionState: Equatable, Sendable {
    case idle
    case scanning
    case unauthorized
    case offline
    case connecting
    case connected
    case reconnecting(attempt: Int)
    case failed(message: String)
    case stopped

    var title: String {
        switch self {
        case .idle: "等待连接"
        case .scanning: "正在扫描"
        case .unauthorized: "等待授权"
        case .offline: "设备离线"
        case .connecting: "正在连接"
        case .connected: "控制中"
        case let .reconnecting(attempt): "正在重连（第 \(attempt) 次）"
        case .failed: "连接失败"
        case .stopped: "已停止"
        }
    }

    var isActive: Bool {
        switch self {
        case .connecting, .connected, .reconnecting: true
        default: false
        }
    }
}

enum SessionError: LocalizedError, Sendable {
    case toolsMissing(String)
    case integrityFailed(String)
    case noDevice
    case multipleDevices
    case unauthorized
    case offline
    case invalidAddress
    case commandFailed(String)
    case connectionFailed(String)
    case mirrorFailed(String)
    case invalidPIN
    case invalidHostPIN
    case unlockFailed
    case timedOut(String)

    var errorDescription: String? {
        switch self {
        case let .toolsMissing(name): "缺少运行组件：\(name)。请先运行工具安装脚本。"
        case let .integrityFailed(name): "运行组件校验失败：\(name)。请重新下载。"
        case .noDevice: "未检测到安卓设备。请连接数据线并打开 USB 调试。"
        case .multipleDevices: "检测到多台设备，请在侧栏中明确选择一台。"
        case .unauthorized: "手机尚未授权这台电脑。请解锁手机并确认 RSA 调试提示。"
        case .offline: "设备当前离线，请重新插拔数据线或重启无线连接。"
        case .invalidAddress: "没有获得有效的手机局域网地址。"
        case let .commandFailed(message): "ADB 命令失败：\(message)"
        case let .connectionFailed(message): "连接失败：\(message)"
        case let .mirrorFailed(message): "投屏启动失败：\(message)"
        case .invalidPIN: "请输入由英文字母或数字组成的非空锁屏密码。"
        case .invalidHostPIN: "当前局域网手势通道仅支持 4–16 位数字 PIN；字母数字密码请使用已信任的 Wi-Fi 或 USB 调试通道。"
        case .unlockFailed: "手机仍处于锁定状态。请确认锁屏密码正确，或先在手机上解锁一次。"
        case let .timedOut(operation): "\(operation)超时，请重试。"
        }
    }
}
