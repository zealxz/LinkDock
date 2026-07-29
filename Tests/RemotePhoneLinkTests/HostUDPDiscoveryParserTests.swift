import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("Host UDP 发现回退")
struct HostUDPDiscoveryParserTests {
    private let validResponse = Data(
        #"{"proto":1,"id":"a1b2c3d4e5f6","name":"RemotePhone-Pixel-d4e5f6","port":38473,"state":"paired-ready"}"#
            .utf8
    )

    @Test("解析合法应答为可连接端点")
    func parsesValidResponse() {
        let endpoint = HostUDPDiscoveryParser.endpoint(
            fromResponse: validResponse,
            host: "192.168.1.23"
        )
        #expect(endpoint?.serviceName == "RemotePhone-Pixel-d4e5f6")
        #expect(endpoint?.host == "192.168.1.23")
        #expect(endpoint?.port == 38473)
    }

    @Test("缺失服务名时按公开 ID 合成")
    func synthesizesServiceName() {
        let response = Data(
            #"{"proto":1,"id":"a1b2c3d4e5f6","port":38473,"state":"paired-ready"}"#.utf8
        )
        let endpoint = HostUDPDiscoveryParser.endpoint(
            fromResponse: response,
            host: "192.168.1.23"
        )
        #expect(endpoint?.serviceName == "RemotePhone-Android-d4e5f6")
    }

    @Test("拒绝无效应答")
    func rejectsInvalidResponses() {
        // 协议版本不符。
        #expect(HostUDPDiscoveryParser.endpoint(
            fromResponse: Data(#"{"proto":2,"id":"a1b2c3d4e5f6","port":1}"#.utf8),
            host: "192.168.1.23"
        ) == nil)
        // ID 不是 12 位小写十六进制。
        #expect(HostUDPDiscoveryParser.endpoint(
            fromResponse: Data(#"{"proto":1,"id":"NOT-AN-ID","port":38473}"#.utf8),
            host: "192.168.1.23"
        ) == nil)
        // 端口越界。
        #expect(HostUDPDiscoveryParser.endpoint(
            fromResponse: Data(#"{"proto":1,"id":"a1b2c3d4e5f6","port":70000}"#.utf8),
            host: "192.168.1.23"
        ) == nil)
        // 非 JSON 负载与空主机名。
        #expect(HostUDPDiscoveryParser.endpoint(
            fromResponse: Data("RPLDISC1".utf8),
            host: "192.168.1.23"
        ) == nil)
        #expect(HostUDPDiscoveryParser.endpoint(
            fromResponse: validResponse,
            host: ""
        ) == nil)
    }
}
