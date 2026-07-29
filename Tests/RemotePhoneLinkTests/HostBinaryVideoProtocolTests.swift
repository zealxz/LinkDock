import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("Host 二进制视频协议")
struct HostBinaryVideoProtocolTests {
    /// 与 Android 端 BinaryVideoProtocol.encodePlaintext 的输出逐字节对应：
    /// flags=key(0x01)、state=commands|screenLocked(0x05)、PTS 大端、原始数据。
    @Test("解析标志、时间戳与原始视频数据")
    func decodesFrame() {
        var plaintext = Data([0x01, 0x05])
        plaintext.append(contentsOf: [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08])
        plaintext.append(contentsOf: [0x11, 0x22, 0x33])

        let decoded = HostBinaryVideoProtocol.decodeFrame(plaintext)
        #expect(decoded?.key == true)
        #expect(decoded?.config == false)
        #expect(decoded?.commands == true)
        #expect(decoded?.gestures == false)
        #expect(decoded?.screenLocked == true)
        #expect(decoded?.ptsUs == 0x0102030405060708)
        #expect(decoded?.videoData == Data([0x11, 0x22, 0x33]))
    }

    @Test("过短负载返回 nil")
    func rejectsShortPayload() {
        #expect(HostBinaryVideoProtocol.decodeFrame(Data()) == nil)
        #expect(HostBinaryVideoProtocol.decodeFrame(Data([0x01])) == nil)
        // 恰好只有头部、没有视频数据的负载同样无效。
        #expect(HostBinaryVideoProtocol.decodeFrame(Data(count: 10)) == nil)
    }

    @Test("经会话加密层往返后仍可解析")
    func roundTripsThroughSessionCrypto() throws {
        var plaintext = Data([0x03, 0x02])
        plaintext.append(contentsOf: [0, 0, 0, 0, 0, 0, 0x30, 0x39])
        plaintext.append(contentsOf: [0xAA, 0xBB])
        let key = Data(repeating: 7, count: 32)

        let encrypted = try HostSessionCrypto.encrypt(
            plaintext,
            key: key,
            direction: .phoneToClient,
            counter: 7
        )
        let decrypted = try HostSessionCrypto.decrypt(
            encrypted,
            key: key,
            direction: .phoneToClient,
            counter: 7
        )
        let decoded = HostBinaryVideoProtocol.decodeFrame(decrypted)
        #expect(decoded?.key == true)
        #expect(decoded?.config == true)
        #expect(decoded?.gestures == true)
        #expect(decoded?.ptsUs == 12345)
        #expect(decoded?.videoData == Data([0xAA, 0xBB]))
    }
}
