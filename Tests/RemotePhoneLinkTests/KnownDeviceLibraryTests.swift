import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("可信设备库")
struct KnownDeviceLibraryTests {
    @Test("同一手机的 USB 与 Wi-Fi 合并成一个设备")
    func mergesTransportsByHardwareIdentity() {
        let usb = DeviceDescriptor(
            serial: "PHONE123",
            availability: .device,
            model: "RMX3370",
            hardwareSerial: "PHONE123"
        )
        let wifi = DeviceDescriptor(
            serial: "Android.local.:37225",
            availability: .device,
            model: "RMX3370",
            hardwareSerial: "PHONE123"
        )

        let known = KnownDeviceLibrary.merging(knownDevices: [], liveDevices: [usb, wifi])
        let managed = KnownDeviceLibrary.managedDevices(knownDevices: known, liveDevices: [usb, wifi])

        #expect(known.count == 1)
        #expect(managed.count == 1)
        #expect(managed[0].hasAuthorizedUSB)
        #expect(managed[0].hasAuthorizedWiFi)
        #expect(managed[0].preferredTransport?.connectionMode == .wifi)
    }

    @Test("设备离线后仍保留在设备库")
    func keepsOfflineDevice() {
        let now = Date(timeIntervalSince1970: 100)
        let usb = DeviceDescriptor(
            serial: "PHONE123",
            availability: .device,
            model: "RMX3370",
            hardwareSerial: "PHONE123"
        )
        let known = KnownDeviceLibrary.merging(
            knownDevices: [],
            liveDevices: [usb],
            now: now
        )
        let managed = KnownDeviceLibrary.managedDevices(knownDevices: known, liveDevices: [])

        #expect(managed.count == 1)
        #expect(!managed[0].isOnline)
        #expect(managed[0].known.lastSeenAt == now)
    }

    @Test("端点临时身份在硬件序列号可用后自动迁移")
    func migratesTemporaryEndpointIdentity() {
        let now = Date(timeIntervalSince1970: 200)
        let alias = KnownDevice(
            id: "Android.local.:40375",
            model: "RMX3370",
            firstSeenAt: now.addingTimeInterval(-10),
            lastSeenAt: now.addingTimeInterval(-5),
            lastWiFiAddress: "Android.local.:40375",
            permanentlyTrustsThisMac: false,
            connectionPreference: .wifi,
            automaticallyStartsControl: false
        )
        let stable = KnownDevice(
            id: "PHONE123",
            model: "RMX3370",
            firstSeenAt: now,
            lastSeenAt: now,
            permanentlyTrustsThisMac: true
        )
        let wifi = DeviceDescriptor(
            serial: "Android.local.:40375",
            availability: .device,
            model: "RMX3370",
            hardwareSerial: "PHONE123"
        )

        let merged = KnownDeviceLibrary.merging(
            knownDevices: [stable, alias],
            liveDevices: [wifi],
            now: now
        )

        #expect(merged.count == 1)
        #expect(merged[0].id == "PHONE123")
        #expect(merged[0].lastWiFiAddress == "Android.local.:40375")
        #expect(merged[0].permanentlyTrustsThisMac)
        #expect(merged[0].effectiveConnectionPreference == .wifi)
        #expect(!merged[0].effectiveAutomaticallyStartsControl)
    }

    @Test("USB 优先策略选择 USB 通道")
    func respectsUSBPreference() {
        let now = Date(timeIntervalSince1970: 300)
        let known = KnownDevice(
            id: "PHONE123",
            model: "RMX3370",
            firstSeenAt: now,
            lastSeenAt: now,
            permanentlyTrustsThisMac: true,
            connectionPreference: .usb
        )
        let usb = DeviceDescriptor(
            serial: "PHONE123",
            availability: .device,
            hardwareSerial: "PHONE123"
        )
        let wifi = DeviceDescriptor(
            serial: "Android.local.:40375",
            availability: .device,
            hardwareSerial: "PHONE123"
        )
        let managed = KnownDeviceLibrary.managedDevices(
            knownDevices: [known],
            liveDevices: [usb, wifi]
        )

        #expect(managed[0].preferredTransport?.connectionMode == .usb)
    }
}
