import CoreGraphics
import Testing
@testable import RemotePhoneLink

@Suite("手机画面点击坐标")
struct HostVideoGeometryTests {
    @Test("竖屏视频在宽舞台中保持与渲染层一致的可点击区域")
    func fitsPortraitVideoInsidePaddedStage() throws {
        let rect = try #require(HostVideoGeometry.fittedVideoRect(
            source: CGSize(width: 576, height: 1_280),
            in: CGSize(width: 728, height: 590)
        ))
        #expect(rect.minY == HostVideoGeometry.stageInset)
        #expect(rect.maxY == 568)
        #expect(rect.width < 684)

        let center = try #require(HostVideoGeometry.normalized(
            CGPoint(x: rect.midX, y: rect.midY),
            in: rect
        ))
        #expect(abs(center.x - 0.5) < 0.000_001)
        #expect(abs(center.y - 0.5) < 0.000_001)
    }

    @Test("黑边区域不会被误注入到手机")
    func rejectsLetterboxArea() throws {
        let rect = try #require(HostVideoGeometry.fittedVideoRect(
            source: CGSize(width: 576, height: 1_280),
            in: CGSize(width: 728, height: 590)
        ))
        #expect(HostVideoGeometry.normalized(CGPoint(x: 23, y: 300), in: rect) == nil)
    }
}
