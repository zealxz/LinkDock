import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("Host 二进制音频协议")
struct HostBinaryAudioProtocolTests {
    @Test("解析配置标志、时间戳与 AAC 数据")
    func decodesFrame() {
        var plaintext = Data([0x01])
        plaintext.append(contentsOf: [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08])
        plaintext.append(contentsOf: [0x44, 0x55])

        let decoded = HostBinaryAudioProtocol.decodeFrame(plaintext)
        #expect(decoded?.config == true)
        #expect(decoded?.ptsUs == 0x0102030405060708)
        #expect(decoded?.audioData == Data([0x44, 0x55]))
    }

    @Test("音频与视频信封标记互不冲突")
    func markersAreDistinct() {
        #expect(HostBinaryAudioProtocol.frameMarker != HostBinaryVideoProtocol.frameMarker)
        // Neither marker may collide with a JSON line start ('{').
        #expect(HostBinaryAudioProtocol.frameMarker != UInt8(ascii: "{"))
        #expect(HostBinaryVideoProtocol.frameMarker != UInt8(ascii: "{"))
    }

    @Test("过短负载返回 nil")
    func rejectsShortPayload() {
        #expect(HostBinaryAudioProtocol.decodeFrame(Data()) == nil)
        #expect(HostBinaryAudioProtocol.decodeFrame(Data(count: 9)) == nil)
    }
}
