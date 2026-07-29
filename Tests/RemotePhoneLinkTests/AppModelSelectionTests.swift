import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("控制台选择状态")
struct AppModelSelectionTests {
    @Test("Host 不可用时会转到同一手机已授权的直接控制通道")
    @MainActor
    func preservesHostWorkspaceDuringADBRefresh() {
        let suiteName = "RemotePhoneLink.selection-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let hostID = "aced28b0d8d1"
        let model = AppModel(defaults: defaults)
        model.hostPairedDevices = [
            HostPairedDevice(
                id: hostID,
                name: "RMX3370",
                pairedAt: .now,
                lastSeenAt: nil
            ),
        ]
        model.knownDevices = [
            KnownDevice(
                id: "ADB-RMX3370",
                model: "RMX3370",
                firstSeenAt: .now,
                lastSeenAt: .now,
                permanentlyTrustsThisMac: true
            ),
        ]
        model.devices = [
            DeviceDescriptor(
                serial: "ADB-RMX3370",
                availability: .device,
                model: "RMX3370",
                hardwareSerial: "ADB-RMX3370"
            ),
        ]
        model.selection = .hostDevice(hostID)

        model.reconcileSelection()

        #expect(model.selection == .device("ADB-RMX3370"))
    }

    @Test("Host 已具备画面和控制能力时保留 Host 工作台")
    @MainActor
    func preservesUsableHostWorkspaceDuringADBRefresh() {
        let suiteName = "RemotePhoneLink.usable-host-selection-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let hostID = "aced28b0d8d1"
        let model = AppModel(defaults: defaults)
        model.hostPairedDevices = [
            HostPairedDevice(id: hostID, name: "RMX3370", pairedAt: .now, lastSeenAt: .now),
        ]
        model.authenticatedHostDevices = [
            AuthenticatedHostDevice(
                id: hostID,
                serviceName: "RemotePhoneHost",
                host: "phone.local",
                port: 45_000,
                accessibilityEnabled: true,
                commandsEnabled: true,
                gesturesEnabled: true,
                screenSharingEnabled: true,
                screenLocked: false,
                authenticatedAt: .now
            ),
        ]
        model.knownDevices = [
            KnownDevice(
                id: "ADB-RMX3370",
                model: "RMX3370",
                firstSeenAt: .now,
                lastSeenAt: .now,
                permanentlyTrustsThisMac: true
            ),
        ]
        model.devices = [
            DeviceDescriptor(
                serial: "ADB-RMX3370",
                availability: .device,
                model: "RMX3370",
                hardwareSerial: "ADB-RMX3370"
            ),
        ]
        model.selection = .hostDevice(hostID)

        model.reconcileSelection()

        #expect(model.selection == .hostDevice(hostID))
    }

    @Test("Host 工作台会复用同一手机已授权的无线通道来安全解锁")
    @MainActor
    func resolvesUnlockTransportForMatchingHostDevice() {
        let suiteName = "RemotePhoneLink.unlock-transport-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let hostID = "aced28b0d8d1"
        let serial = "Android.local.:42915"
        let model = AppModel(defaults: defaults)
        model.hostPairedDevices = [
            HostPairedDevice(
                id: hostID,
                name: "realme RMX3370",
                pairedAt: .now,
                lastSeenAt: nil
            ),
        ]
        model.knownDevices = [
            KnownDevice(
                id: "hardware-rmx3370",
                model: "RMX3370",
                firstSeenAt: .now,
                lastSeenAt: .now,
                permanentlyTrustsThisMac: true
            ),
        ]
        model.devices = [
            DeviceDescriptor(
                serial: serial,
                availability: .device,
                model: "RMX3370",
                hardwareSerial: "hardware-rmx3370"
            ),
        ]

        #expect(model.unlockTransport(forHostDeviceID: hostID)?.serial == serial)
    }

    @Test("PIN 解锁在 Wi-Fi 端点尚未完成硬件序列号归并时仍可恢复")
    @MainActor
    func resolvesUnlockTransportDuringTransientEndpointIdentity() {
        let suiteName = "RemotePhoneLink.unlock-endpoint-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let hostID = "aced28b0d8d1"
        let serial = "Android.local.:39093"
        let model = AppModel(defaults: defaults)
        model.hostPairedDevices = [
            HostPairedDevice(
                id: hostID,
                name: "realme RMX3370",
                pairedAt: .now,
                lastSeenAt: nil
            ),
        ]
        model.knownDevices = [
            KnownDevice(
                id: "25630a21",
                model: "RMX3370",
                firstSeenAt: .now,
                lastSeenAt: .now,
                lastWiFiAddress: serial,
                permanentlyTrustsThisMac: true
            ),
        ]
        // This reproduces the transient state observed on the real phone:
        // the Wi-Fi endpoint is online, but enrichment has not yet supplied
        // `ro.serialno`, so normal managed-device grouping cannot link it.
        model.devices = [
            DeviceDescriptor(
                serial: serial,
                availability: .device,
                model: "RMX3370"
            ),
        ]

        #expect(model.unlockTransport(forHostDeviceID: hostID)?.serial == serial)
    }

    @Test("已通过 RSA 授权的 USB 可直接恢复 PIN 解锁通道")
    @MainActor
    func resolvesUnlockTransportFromAuthorizedUSBWithoutPersistedTrust() {
        let suiteName = "RemotePhoneLink.unlock-usb-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let hostID = "aced28b0d8d1"
        let serial = "25630a21"
        let model = AppModel(defaults: defaults)
        model.hostPairedDevices = [
            HostPairedDevice(
                id: hostID,
                name: "realme RMX3370",
                pairedAt: .now,
                lastSeenAt: nil
            ),
        ]
        model.knownDevices = [
            KnownDevice(
                id: serial,
                model: "RMX3370",
                firstSeenAt: .now,
                lastSeenAt: .now,
                permanentlyTrustsThisMac: false
            ),
        ]
        let authorizedUSB = DeviceDescriptor(
            serial: serial,
            availability: .device,
            model: "RMX3370"
        )

        #expect(
            model.unlockTransport(
                forHostDeviceID: hostID,
                liveDevices: [authorizedUSB]
            )?.serial == serial
        )
    }

    @Test("未记住信任的 Wi-Fi 端点不能用于 PIN 解锁")
    @MainActor
    func rejectsUntrustedWiFiUnlockTransport() {
        let suiteName = "RemotePhoneLink.unlock-untrusted-wifi-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let hostID = "aced28b0d8d1"
        let serial = "Android.local.:39093"
        let model = AppModel(defaults: defaults)
        model.hostPairedDevices = [
            HostPairedDevice(
                id: hostID,
                name: "realme RMX3370",
                pairedAt: .now,
                lastSeenAt: nil
            ),
        ]
        model.knownDevices = [
            KnownDevice(
                id: "25630a21",
                model: "RMX3370",
                firstSeenAt: .now,
                lastSeenAt: .now,
                lastWiFiAddress: serial,
                permanentlyTrustsThisMac: false
            ),
        ]
        let untrustedWiFi = DeviceDescriptor(
            serial: serial,
            availability: .device,
            model: "RMX3370"
        )

        #expect(
            model.unlockTransport(
                forHostDeviceID: hostID,
                liveDevices: [untrustedWiFi]
            ) == nil
        )
    }

    @Test("PIN 恢复会优先使用刚从 ADB 取得的端点快照")
    @MainActor
    func freshUnlockSnapshotWinsOverStaleBackgroundScan() {
        let suiteName = "RemotePhoneLink.unlock-snapshot-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let hostID = "aced28b0d8d1"
        let staleSerial = "Android.local.:39093"
        let refreshedSerial = "Android.local.:41762"
        let model = AppModel(defaults: defaults)
        model.hostPairedDevices = [
            HostPairedDevice(
                id: hostID,
                name: "realme RMX3370",
                pairedAt: .now,
                lastSeenAt: nil
            ),
        ]
        model.knownDevices = [
            KnownDevice(
                id: "25630a21",
                model: "RMX3370",
                firstSeenAt: .now,
                lastSeenAt: .now,
                lastWiFiAddress: refreshedSerial,
                permanentlyTrustsThisMac: true
            ),
        ]
        // Simulate a slower normal scan that finishes with the endpoint from
        // before Android rotated its Wireless Debugging port.
        model.devices = [
            DeviceDescriptor(
                serial: staleSerial,
                availability: .offline,
                model: "RMX3370"
            ),
        ]
        let refreshed = DeviceDescriptor(
            serial: refreshedSerial,
            availability: .device,
            model: "RMX3370"
        )

        #expect(
            model.unlockTransport(
                forHostDeviceID: hostID,
                liveDevices: [refreshed]
            )?.serial == refreshedSerial
        )
    }

    @Test("安装版首次启动会迁移旧 Debug 版的设备设置且不覆盖新值")
    @MainActor
    func migratesLegacyExecutablePreferences() {
        let targetSuite = "RemotePhoneLink.preference-migration-target.\(UUID().uuidString)"
        let target = UserDefaults(suiteName: targetSuite)!
        defer { target.removePersistentDomain(forName: targetSuite) }

        LegacyPreferencesMigration.migrateIfNeeded(
            target: target,
            source: [
                PreferenceKeys.lastWiFiAddress: "192.168.88.215:5555",
                PreferenceKeys.lastSelectedDeviceID: "PQY5T21331003729",
            ],
            bundleIdentifier: LegacyPreferencesMigration.installedBundleIdentifier
        )

        #expect(target.string(forKey: PreferenceKeys.lastWiFiAddress) == "192.168.88.215:5555")
        #expect(target.string(forKey: PreferenceKeys.lastSelectedDeviceID) == "PQY5T21331003729")
        #expect(target.bool(forKey: LegacyPreferencesMigration.completionKey))

        target.set("10.0.0.2:5555", forKey: PreferenceKeys.lastWiFiAddress)
        target.removeObject(forKey: LegacyPreferencesMigration.completionKey)
        LegacyPreferencesMigration.migrateIfNeeded(
            target: target,
            source: [PreferenceKeys.lastWiFiAddress: "192.168.88.215:5555"],
            bundleIdentifier: LegacyPreferencesMigration.installedBundleIdentifier
        )
        #expect(target.string(forKey: PreferenceKeys.lastWiFiAddress) == "10.0.0.2:5555")
    }

    @Test("所有快捷入口都遵守锁屏与手势能力限制")
    @MainActor
    func hostShortcutsRespectLiveSafetyCapabilities() {
        let suiteName = "RemotePhoneLink.host-action-policy-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let hostID = "aced28b0d8d1"
        let model = AppModel(defaults: defaults)
        model.authenticatedHostDevices = [
            AuthenticatedHostDevice(
                id: hostID,
                serviceName: "RemotePhoneHost",
                host: "phone.local",
                port: 45_000,
                accessibilityEnabled: true,
                commandsEnabled: true,
                gesturesEnabled: true,
                screenSharingEnabled: true,
                screenLocked: false,
                authenticatedAt: .now
            ),
        ]

        model.updateAuthenticatedHostCapabilities(
            for: hostID,
            commandsEnabled: nil,
            gesturesEnabled: nil,
            screenLocked: true
        )
        #expect(model.canPerformHostAction(.wake, on: hostID))
        #expect(!model.canPerformHostAction(.home, on: hostID))
        #expect(!model.canPerformHostAction(.swipeLeft, on: hostID))

        model.updateAuthenticatedHostCapabilities(
            for: hostID,
            commandsEnabled: nil,
            gesturesEnabled: false,
            screenLocked: false
        )

        #expect(model.canPerformHostAction(.home, on: hostID))
        #expect(!model.canPerformHostAction(.swipeRight, on: hostID))
    }
}
