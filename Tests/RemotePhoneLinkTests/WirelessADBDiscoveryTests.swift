import Testing
@testable import RemotePhoneLink

@Suite("无线调试 Bonjour 解析")
struct WirelessADBDiscoveryTests {
    @Test("从浏览输出提取并去重服务名")
    func parsesServiceNames() {
        let output = """
        Browsing for _adb-tls-connect._tcp.local.
        20:12:30.651  Add        2  12 local. _adb-tls-connect._tcp. adb-25630a21-eR6wZt
        20:12:30.652  Add        2  12 local. _adb-tls-connect._tcp. adb-25630a21-eR6wZt
        """

        #expect(WirelessADBDiscoveryParser.serviceNames(from: output) == [
            "adb-25630a21-eR6wZt",
        ])
    }

    @Test("解析动态 TLS 主机和端口")
    func parsesResolvedEndpoint() {
        let serviceName = "adb-25630a21-eR6wZt"
        let output = """
        Lookup adb-25630a21-eR6wZt._adb-tls-connect._tcp.local.
        adb-25630a21-eR6wZt._adb-tls-connect._tcp.local. can be reached at Android.local.:37225 (interface 12)
        """

        let endpoint = WirelessADBDiscoveryParser.endpoint(
            from: output,
            serviceName: serviceName
        )
        #expect(endpoint == WirelessADBEndpoint(
            serviceName: serviceName,
            host: "Android.local.",
            port: 37225
        ))
    }
}
