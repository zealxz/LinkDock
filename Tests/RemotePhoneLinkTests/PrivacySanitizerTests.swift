import Testing
@testable import RemotePhoneLink

@Suite("隐私脱敏")
struct PrivacySanitizerTests {
    @Test("隐藏 IP 和长设备标识")
    func redactsIPAddressAndLongIdentifier() {
        let value = PrivacySanitizer.log("device ABCDEF012345 at 192.168.1.44")
        #expect(!value.contains("192.168.1.44"))
        #expect(!value.contains("ABCDEF012345"))
    }

    @Test("界面仅显示设备标识首尾")
    func masksSerialForDisplay() {
        #expect(PrivacySanitizer.serial("ABCDEF012345") == "AB••••45")
    }
}
