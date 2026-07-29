import Foundation

struct HostPairingInvitation: Identifiable, Equatable, Sendable {
    let id: UUID
    let macID: UUID
    let macName: String
    let host: String
    let port: UInt16
    let secret: Data
    let expiresAt: Date

    var url: URL? {
        var components = URLComponents()
        components.scheme = "remotephonelink"
        components.host = "pair"
        components.queryItems = [
            URLQueryItem(name: "v", value: "1"),
            URLQueryItem(name: "invite", value: id.uuidString.lowercased()),
            URLQueryItem(name: "mac", value: macID.uuidString.lowercased()),
            URLQueryItem(name: "name", value: macName),
            URLQueryItem(name: "host", value: host),
            URLQueryItem(name: "port", value: String(port)),
            URLQueryItem(name: "secret", value: secret.base64URLString),
            URLQueryItem(
                name: "expires",
                value: String(Int(expiresAt.timeIntervalSince1970))
            ),
        ]
        return components.url
    }
}

enum HostPairingState: Equatable, Sendable {
    case idle
    case preparing
    case ready(HostPairingInvitation)
    case paired(deviceName: String)
    case failed(message: String)

    var isActive: Bool {
        switch self {
        case .preparing, .ready: true
        default: false
        }
    }
}

struct HostPairedDevice: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var name: String
    var pairedAt: Date
    var lastSeenAt: Date?
}

struct HostPairingRequest: Codable, Sendable {
    let version: Int
    let invitationID: String
    let phoneID: String
    let phoneName: String
    let nonce: String
    let proof: String
}

struct HostPairingResponse: Codable, Sendable {
    let version: Int
    let status: String
    let macID: String
    let proof: String
}

enum HostPairingError: LocalizedError {
    case noPrivateNetwork
    case listenerFailed(String)
    case invitationExpired
    case invalidRequest
    case authenticationFailed
    case keychainFailure(OSStatus)
    case localSecretFailure(String)

    var errorDescription: String? {
        switch self {
        case .noPrivateNetwork:
            "没有找到可用于手机连接的局域网地址"
        case let .listenerFailed(message):
            "配对服务启动失败：\(message)"
        case .invitationExpired:
            "二维码已过期，请刷新后重试"
        case .invalidRequest:
            "手机返回了无效的配对请求"
        case .authenticationFailed:
            "配对认证失败，未保存任何设备信息"
        case let .keychainFailure(status):
            "无法把配对密钥写入本机钥匙串（\(status)）"
        case let .localSecretFailure(message):
            "无法把配对密钥写入本机安全存储：\(message)"
        }
    }
}
