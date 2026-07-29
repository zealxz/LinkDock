import Testing
@testable import RemotePhoneLink

@Suite("H.264 格式去重")
struct H264FormatSignatureTests {
    @Test("同一套 Android SPS/PPS 不应触发渲染重置")
    func identifiesRepeatedFormat() {
        let format = HostVideoFormat(
            type: "videoFormat",
            width: 576,
            height: 1_280,
            csd0: "AAAAAWdkAB8=",
            csd1: "AAAAAWjuPIA="
        )
        #expect(H264FormatSignature(format: format) == H264FormatSignature(format: format))
    }

    @Test("分辨率或参数集变化必须保留为真正的格式切换")
    func separatesActualFormatChanges() {
        let portrait = HostVideoFormat(
            type: "videoFormat",
            width: 576,
            height: 1_280,
            csd0: "AAAAAWdkAB8=",
            csd1: "AAAAAWjuPIA="
        )
        let landscape = HostVideoFormat(
            type: "videoFormat",
            width: 1_280,
            height: 576,
            csd0: "AAAAAWdkACg=",
            csd1: "AAAAAWjuPIA="
        )
        #expect(H264FormatSignature(format: portrait) != H264FormatSignature(format: landscape))
    }
}
