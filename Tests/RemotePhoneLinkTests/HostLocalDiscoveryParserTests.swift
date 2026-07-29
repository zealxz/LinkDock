import Testing
@testable import RemotePhoneLink

@Suite("手机 Host Bonjour 发现")
struct HostLocalDiscoveryParserTests {
    @Test("解析并去重服务名称")
    func parsesServiceNames() {
        let output = """
        13:10:00.100  Add  2  12 local. _remotephonelink._tcp. RemotePhone-RMX3370-a1b2c3
        13:10:00.200  Add  2  12 local. _remotephonelink._tcp. RemotePhone-RMX3370-a1b2c3
        """
        #expect(HostLocalDiscoveryParser.serviceNames(from: output) == [
            "RemotePhone-RMX3370-a1b2c3",
        ])
    }

    @Test("解析动态主机名和端口")
    func parsesResolvedEndpoint() {
        let name = "RemotePhone-RMX3370-a1b2c3"
        let output = """
        \(name)._remotephonelink._tcp.local. can be reached at Android.local.:45123 (interface 12)
        """
        let endpoint = HostLocalDiscoveryParser.endpoint(from: output, serviceName: name)
        #expect(endpoint?.host == "Android.local.")
        #expect(endpoint?.port == 45_123)
        #expect(endpoint?.serviceName == name)
    }

    @Test("拒绝无效端口")
    func rejectsInvalidPort() {
        let name = "RemotePhone-RMX3370-a1b2c3"
        let output = "\(name)._remotephonelink._tcp.local. can be reached at Android.local.:99999"
        #expect(HostLocalDiscoveryParser.endpoint(from: output, serviceName: name) == nil)
    }
}
