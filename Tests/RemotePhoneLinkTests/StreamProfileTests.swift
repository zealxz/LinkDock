import Testing
@testable import RemotePhoneLink

@Suite("画质档位")
struct StreamProfileTests {
    @Test("档位参数符合兼容计划")
    func profilesMatchCompatibilityPlan() {
        #expect(StreamProfile.smooth.maxSize == 1024)
        #expect(StreamProfile.smooth.maxFPS == 30)
        #expect(StreamProfile.smooth.bitRate == "2M")

        #expect(StreamProfile.balanced.maxSize == 1280)
        #expect(StreamProfile.balanced.maxFPS == 30)
        #expect(StreamProfile.balanced.bitRate == "4M")

        #expect(StreamProfile.clear.maxSize == 1920)
        #expect(StreamProfile.clear.maxFPS == 60)
        #expect(StreamProfile.clear.bitRate == "8M")
    }

    @Test("失败时按清晰、均衡、流畅降级")
    func fallbackOrder() {
        #expect(StreamProfile.clear.fallback == .balanced)
        #expect(StreamProfile.balanced.fallback == .smooth)
        #expect(StreamProfile.smooth.fallback == nil)
    }
}
