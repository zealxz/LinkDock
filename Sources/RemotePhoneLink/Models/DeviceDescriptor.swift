import Foundation

enum DeviceAvailability: String, Codable, Sendable {
    case device
    case unauthorized
    case offline
    case unknown

    var title: String {
        switch self {
        case .device: "已授权"
        case .unauthorized: "等待手机授权"
        case .offline: "设备离线"
        case .unknown: "未知状态"
        }
    }

    var systemImage: String {
        switch self {
        case .device: "checkmark.circle.fill"
        case .unauthorized: "exclamationmark.triangle.fill"
        case .offline: "wifi.slash"
        case .unknown: "questionmark.circle"
        }
    }
}

enum ConnectionMode: String, Codable, Sendable {
    case usb
    case wifi

    var title: String { self == .usb ? "USB" : "Wi-Fi" }
    var systemImage: String { self == .usb ? "cable.connector" : "wifi" }
}

struct DeviceDescriptor: Identifiable, Hashable, Codable, Sendable {
    let serial: String
    var availability: DeviceAvailability
    var model: String?
    var product: String?
    var transportID: String?
    var androidVersion: String?
    var apiLevel: Int?
    var resolution: String?
    var hardwareSerial: String? = nil

    var id: String { serial }
    var stableDeviceID: String { hardwareSerial ?? serial }
    var connectionMode: ConnectionMode { serial.contains(":") ? .wifi : .usb }
    var usesLegacyWiFi: Bool { connectionMode == .wifi && serial.hasSuffix(":5555") }
    var displayName: String { model?.replacingOccurrences(of: "_", with: " ") ?? "Android 设备" }
    /// Realme models conventionally use an RMX identifier. Recent ColorOS
    /// builds can reject ADB's API-level simulated touch while still allowing
    /// screen capture. Prefer the UHID mouse fallback in automatic mode.
    var prefersCompatibilityMouse: Bool {
        [model, product]
            .compactMap { $0?.uppercased() }
            .contains { identifier in
                identifier.hasPrefix("RMX") || identifier.contains("REALME")
            }
    }
    var detailLine: String {
        let version = androidVersion.map { "Android \($0)" } ?? availability.title
        let transport = connectionMode == .wifi && !usesLegacyWiFi ? "Wi-Fi 配对" : connectionMode.title
        return "\(transport) · \(version)"
    }
}
