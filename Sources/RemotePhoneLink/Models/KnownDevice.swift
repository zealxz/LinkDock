import Foundation

enum ConnectionPreference: String, CaseIterable, Codable, Identifiable, Sendable {
    case automatic
    case wifi
    case usb

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "自动"
        case .wifi: "优先 Wi-Fi"
        case .usb: "优先 USB"
        }
    }

    var systemImage: String {
        switch self {
        case .automatic: "arrow.triangle.branch"
        case .wifi: "wifi"
        case .usb: "cable.connector"
        }
    }

    var summary: String {
        switch self {
        case .automatic: "有无线时使用 Wi-Fi，断线后自动回退 USB"
        case .wifi: "优先无线控制，Wi-Fi 不可用时回退 USB"
        case .usb: "优先最低延迟的 USB，拔线后回退 Wi-Fi"
        }
    }
}

/// A phone remembered locally by its hardware identity. Connection endpoints
/// are deliberately treated as replaceable transports: Android may change a
/// Wireless Debugging port after every reboot while the phone remains the same.
struct KnownDevice: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var customName: String? = nil
    var model: String?
    var androidVersion: String?
    var apiLevel: Int?
    var resolution: String?
    var firstSeenAt: Date
    var lastSeenAt: Date
    var lastWiFiAddress: String?
    var wirelessServiceName: String?
    var permanentlyTrustsThisMac: Bool
    var connectionPreference: ConnectionPreference?
    var automaticallyStartsControl: Bool?
    var preferredStreamProfile: StreamProfile?
    /// A device-specific result learned from an actual scrcpy input error.
    /// Nil means normal direct touch has not been rejected.
    var verifiedControlInputMode: ResolvedControlInputMode? = nil

    var displayName: String {
        let trimmedName = customName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedName, !trimmedName.isEmpty { return trimmedName }
        return model?.replacingOccurrences(of: "_", with: " ") ?? "Android 设备"
    }

    var effectiveConnectionPreference: ConnectionPreference {
        connectionPreference ?? .automatic
    }

    var effectiveAutomaticallyStartsControl: Bool {
        automaticallyStartsControl ?? true
    }
}

struct ManagedDevice: Identifiable, Hashable, Sendable {
    let known: KnownDevice
    let transports: [DeviceDescriptor]

    var id: String { known.id }
    var displayName: String { known.displayName }

    var authorizedTransports: [DeviceDescriptor] {
        transports.filter { $0.availability == .device }
    }

    var usbTransport: DeviceDescriptor? {
        transports.first { $0.connectionMode == .usb && $0.availability == .device }
            ?? transports.first { $0.connectionMode == .usb }
    }

    var wifiTransport: DeviceDescriptor? {
        transports.first { $0.connectionMode == .wifi && $0.availability == .device }
            ?? transports.first { $0.connectionMode == .wifi }
    }

    /// Prefer an already-authorized wireless path so a USB cable can be removed
    /// without changing the selected device. USB remains the automatic fallback.
    var preferredTransport: DeviceDescriptor? {
        let wifi = wifiTransport.flatMap { $0.availability == .device ? $0 : nil }
        let usb = usbTransport.flatMap { $0.availability == .device ? $0 : nil }
        switch known.effectiveConnectionPreference {
        case .automatic, .wifi:
            return wifi ?? usb ?? wifiTransport ?? usbTransport
        case .usb:
            return usb ?? wifi ?? usbTransport ?? wifiTransport
        }
    }

    var availability: DeviceAvailability {
        if transports.contains(where: { $0.availability == .device }) { return .device }
        if transports.contains(where: { $0.availability == .unauthorized }) { return .unauthorized }
        if transports.contains(where: { $0.availability == .offline }) { return .offline }
        return transports.isEmpty ? .offline : .unknown
    }

    var isOnline: Bool { availability == .device }
    var hasAuthorizedUSB: Bool { usbTransport?.availability == .device }
    var hasAuthorizedWiFi: Bool { wifiTransport?.availability == .device }

    var activeConnectionTitle: String {
        let modes = [
            hasAuthorizedWiFi ? "Wi-Fi" : nil,
            hasAuthorizedUSB ? "USB" : nil,
        ].compactMap { $0 }
        return modes.isEmpty ? availability.title : modes.joined(separator: " + ")
    }
}

enum KnownDeviceLibrary {
    static func load(from defaults: UserDefaults, key: String) -> [KnownDevice] {
        guard let data = defaults.data(forKey: key),
              let devices = try? JSONDecoder().decode([KnownDevice].self, from: data)
        else { return [] }
        return devices
    }

    static func save(_ devices: [KnownDevice], to defaults: UserDefaults, key: String) {
        guard let data = try? JSONEncoder().encode(devices) else { return }
        defaults.set(data, forKey: key)
    }

    static func merging(
        knownDevices: [KnownDevice],
        liveDevices: [DeviceDescriptor],
        now: Date = .now
    ) -> [KnownDevice] {
        var orderedIDs: [String] = []
        var records: [String: KnownDevice] = [:]
        for device in knownDevices {
            if records[device.id] == nil { orderedIDs.append(device.id) }
            records[device.id] = device
        }

        // A wireless endpoint can be observed before `ro.serialno` is ready.
        // Once enrichment succeeds, migrate that temporary endpoint record to
        // the hardware identity instead of leaving a duplicate offline phone.
        for device in liveDevices where device.stableDeviceID != device.serial {
            let stableID = device.stableDeviceID
            let aliasIDs = orderedIDs.filter { id in
                id != stableID && (
                    id == device.serial || records[id]?.lastWiFiAddress == device.serial
                )
            }
            for aliasID in aliasIDs {
                guard let alias = records.removeValue(forKey: aliasID) else { continue }
                let merged = coalescing(
                    primary: records[stableID],
                    alias: alias,
                    stableID: stableID
                )
                records[stableID] = merged

                if orderedIDs.contains(stableID) {
                    orderedIDs.removeAll { $0 == aliasID }
                } else if let aliasIndex = orderedIDs.firstIndex(of: aliasID) {
                    orderedIDs[aliasIndex] = stableID
                }
            }
        }

        for device in liveDevices {
            let id = device.stableDeviceID
            var record = records[id] ?? KnownDevice(
                id: id,
                model: device.model,
                androidVersion: device.androidVersion,
                apiLevel: device.apiLevel,
                resolution: device.resolution,
                firstSeenAt: now,
                lastSeenAt: now,
                lastWiFiAddress: nil,
                wirelessServiceName: nil,
                permanentlyTrustsThisMac: false,
                connectionPreference: nil,
                automaticallyStartsControl: nil,
                preferredStreamProfile: nil
            )

            if records[id] == nil { orderedIDs.append(id) }
            record.model = device.model ?? record.model
            record.androidVersion = device.androidVersion ?? record.androidVersion
            record.apiLevel = device.apiLevel ?? record.apiLevel
            record.resolution = device.resolution ?? record.resolution
            if device.availability != .offline,
               now.timeIntervalSince(record.lastSeenAt) >= 30 {
                record.lastSeenAt = now
            }
            if device.connectionMode == .wifi, device.availability == .device {
                record.lastWiFiAddress = device.serial
            }
            records[id] = record
        }

        return orderedIDs.compactMap { records[$0] }
    }

    private static func coalescing(
        primary: KnownDevice?,
        alias: KnownDevice,
        stableID: String
    ) -> KnownDevice {
        guard let primary else {
            return KnownDevice(
                id: stableID,
                customName: alias.customName,
                model: alias.model,
                androidVersion: alias.androidVersion,
                apiLevel: alias.apiLevel,
                resolution: alias.resolution,
                firstSeenAt: alias.firstSeenAt,
                lastSeenAt: alias.lastSeenAt,
                lastWiFiAddress: alias.lastWiFiAddress,
                wirelessServiceName: alias.wirelessServiceName,
                permanentlyTrustsThisMac: alias.permanentlyTrustsThisMac,
                connectionPreference: alias.connectionPreference,
                automaticallyStartsControl: alias.automaticallyStartsControl,
                preferredStreamProfile: alias.preferredStreamProfile,
                verifiedControlInputMode: alias.verifiedControlInputMode
            )
        }

        return KnownDevice(
            id: stableID,
            customName: primary.customName ?? alias.customName,
            model: primary.model ?? alias.model,
            androidVersion: primary.androidVersion ?? alias.androidVersion,
            apiLevel: primary.apiLevel ?? alias.apiLevel,
            resolution: primary.resolution ?? alias.resolution,
            firstSeenAt: min(primary.firstSeenAt, alias.firstSeenAt),
            lastSeenAt: max(primary.lastSeenAt, alias.lastSeenAt),
            lastWiFiAddress: primary.lastWiFiAddress ?? alias.lastWiFiAddress,
            wirelessServiceName: primary.wirelessServiceName ?? alias.wirelessServiceName,
            permanentlyTrustsThisMac: primary.permanentlyTrustsThisMac
                || alias.permanentlyTrustsThisMac,
            connectionPreference: primary.connectionPreference ?? alias.connectionPreference,
            automaticallyStartsControl: primary.automaticallyStartsControl
                ?? alias.automaticallyStartsControl,
            preferredStreamProfile: primary.preferredStreamProfile
                ?? alias.preferredStreamProfile,
            verifiedControlInputMode: primary.verifiedControlInputMode
                ?? alias.verifiedControlInputMode
        )
    }

    static func managedDevices(
        knownDevices: [KnownDevice],
        liveDevices: [DeviceDescriptor]
    ) -> [ManagedDevice] {
        knownDevices
            .map { known in
                ManagedDevice(
                    known: known,
                    transports: liveDevices.filter { $0.stableDeviceID == known.id }
                )
            }
            .sorted { lhs, rhs in
                if lhs.isOnline != rhs.isOnline { return lhs.isOnline }
                return lhs.known.lastSeenAt > rhs.known.lastSeenAt
            }
    }
}
