import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("H.264 码流兼容")
struct H264BitstreamTests {
    @Test("从 Android Annex-B CSD 提取 SPS 与 PPS")
    func extractsParameterSets() throws {
        let csd0 = Data([0, 0, 0, 1, 0x67, 0x64, 0x00, 0x1F])
        let csd1 = Data([0, 0, 0, 1, 0x68, 0xEE, 0x3C, 0x80])
        let sets = try #require(H264Bitstream.parameterSets(first: csd0, second: csd1))
        #expect(sets.sps == Data([0x67, 0x64, 0x00, 0x1F]))
        #expect(sets.pps == Data([0x68, 0xEE, 0x3C, 0x80]))
    }

    @Test("Annex-B 帧转为 VideoToolbox 长度前缀格式")
    func convertsAccessUnit() throws {
        let annexB = Data([
            0, 0, 0, 1, 0x65, 0x01, 0x02,
            0, 0, 1, 0x41, 0x03,
        ])
        let converted = try H264Bitstream.lengthPrefixedAccessUnit(annexB)
        #expect(converted == Data([
            0, 0, 0, 3, 0x65, 0x01, 0x02,
            0, 0, 0, 2, 0x41, 0x03,
        ]))
    }

    @Test("已是长度前缀的帧保持不变")
    func preservesAVCCAccessUnit() throws {
        let avcc = Data([0, 0, 0, 2, 0x65, 0x01])
        #expect(try H264Bitstream.lengthPrefixedAccessUnit(avcc) == avcc)
    }
}
