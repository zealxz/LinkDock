import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("Host 视频码率 AIMD 调控")
struct HostVideoBitrateControllerTests {
    private let base = Date(timeIntervalSinceReferenceDate: 100_000)

    @Test("健康链路加性升，拥塞延迟梯度乘性降")
    func additiveIncreaseMultiplicativeDecrease() {
        let controller = HostVideoBitrateController()
        // 首帧只建立参考点；第二帧起产生延迟样本（偏移 0 = 健康）。
        controller.recordFrame(ptsUs: 0, now: base)
        controller.recordFrame(ptsUs: 1_000_000, now: base.addingTimeInterval(1))
        // 第一个评估周期只建立基线，不做决策。
        #expect(controller.evaluate(now: base.addingTimeInterval(2)) == .none)

        controller.recordFrame(ptsUs: 3_000_000, now: base.addingTimeInterval(3))
        #expect(
            controller.evaluate(now: base.addingTimeInterval(4))
                == .adjust(bitsPerSecond: 4_500_000)
        )

        // 到达时间落后媒体时间 0.6 秒：TCP 缓冲堆积的拥塞信号。
        controller.recordFrame(ptsUs: 5_000_000, now: base.addingTimeInterval(5.6))
        #expect(
            controller.evaluate(now: base.addingTimeInterval(10))
                == .adjust(bitsPerSecond: 2_700_000)
        )
    }

    @Test("静态画面（无帧）不产生任何决策")
    func idleScreenProducesNoDecision() {
        let controller = HostVideoBitrateController()
        #expect(controller.evaluate(now: base) == .none)
        controller.recordFrame(ptsUs: 0, now: base)
        // 仅有参考帧、没有延迟样本时同样不决策。
        #expect(controller.evaluate(now: base.addingTimeInterval(2)) == .none)
    }

    @Test("码率钳制在上下限并遵守冷却期")
    func respectsBoundsAndCooldowns() {
        let controller = HostVideoBitrateController()
        controller.recordFrame(ptsUs: 0, now: base)
        controller.recordFrame(ptsUs: 1_000_000, now: base.addingTimeInterval(1))
        #expect(controller.evaluate(now: base.addingTimeInterval(2)) == .none)

        // 持续拥塞：反复乘性降，最终停在 800 kbps 下限。
        var now = base.addingTimeInterval(2)
        var mediaUs: Int64 = 1_000_000
        var lastBitrate = controller.currentBitrate
        for round in 1...12 {
            mediaUs += 1_000_000
            now = now.addingTimeInterval(5)
            controller.recordFrame(
                ptsUs: mediaUs,
                now: base.addingTimeInterval(
                    TimeInterval(mediaUs) / 1_000_000 + Double(round)
                )
            )
            if case let .adjust(bitsPerSecond) = controller.evaluate(now: now) {
                #expect(bitsPerSecond < lastBitrate)
                lastBitrate = bitsPerSecond
            }
        }
        #expect(controller.currentBitrate == 800_000)
    }
}
