import Testing
@testable import RemotePhoneLink

@Suite("ADB 输出解析")
struct ADBOutputParserTests {
    @Test("解析 USB、未授权和 Wi-Fi 设备")
    func parsesAuthorizedUnauthorizedAndWiFiDevices() {
        let output = """
        List of devices attached
        R58M123456A device product:a52 model:SM_A525F device:a52q transport_id:1
        ABCDEF012345 unauthorized usb:1-1 transport_id:2
        192.168.1.44:5555 device product:foo model:Pixel_4 device:flame transport_id:3
        """

        let devices = ADBOutputParser.devices(from: output)

        #expect(devices.count == 3)
        #expect(devices[0].model == "SM_A525F")
        #expect(devices[0].availability == .device)
        #expect(devices[1].availability == .unauthorized)
        #expect(devices[2].connectionMode == .wifi)
    }

    @Test("从路由输出读取局域网地址")
    func parsesWifiAddressFromRoute() {
        let route = "192.168.1.0/24 dev wlan0 proto kernel scope link src 192.168.1.44"
        #expect(ADBOutputParser.wifiAddress(from: route) == "192.168.1.44")
    }

    @Test("拒绝无效局域网地址")
    func rejectsInvalidWifiAddress() {
        #expect(ADBOutputParser.wifiAddress(from: "src 999.168.1.44") == nil)
        #expect(ADBOutputParser.wifiAddress(from: "default via wlan0") == nil)
    }
}
