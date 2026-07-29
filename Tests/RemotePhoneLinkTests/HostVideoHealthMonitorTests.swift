import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("Host 视频健康恢复")
struct HostVideoHealthMonitorTests {
    @Test("首帧超时按 0.5/1/2/4/8 秒有限恢复，第六次判耗尽")
    func retriesFirstFrameWithBoundedBackoff() {
        let monitor = HostVideoHealthMonitor()
        let start = Date(timeIntervalSinceReferenceDate: 10_000)
        monitor.beginSession(resetRetries: true, now: start)

        #expect(monitor.nextRecovery(now: start.addingTimeInterval(5.9)) == .none)
        #expect(monitor.nextRecovery(now: start.addingTimeInterval(6)) == .retry(attempt: 1, delay: 0.5))

        // 冷却期（10 秒）内不允许再次触发，避免 Wi-Fi 切换期间来回震荡。
        monitor.beginSession(resetRetries: false, now: start.addingTimeInterval(7))
        #expect(monitor.nextRecovery(now: start.addingTimeInterval(13)) == .none)
        #expect(monitor.nextRecovery(now: start.addingTimeInterval(16.5)) == .retry(attempt: 2, delay: 1))

        monitor.beginSession(resetRetries: false, now: start.addingTimeInterval(17))
        #expect(monitor.nextRecovery(now: start.addingTimeInterval(27)) == .retry(attempt: 3, delay: 2))

        monitor.beginSession(resetRetries: false, now: start.addingTimeInterval(28))
        #expect(monitor.nextRecovery(now: start.addingTimeInterval(38)) == .retry(attempt: 4, delay: 4))

        monitor.beginSession(resetRetries: false, now: start.addingTimeInterval(39))
        #expect(monitor.nextRecovery(now: start.addingTimeInterval(49)) == .retry(attempt: 5, delay: 8))

        monitor.beginSession(resetRetries: false, now: start.addingTimeInterval(50))
        #expect(monitor.nextRecovery(now: start.addingTimeInterval(60)) == .exhausted)
    }

    @Test("持续画面恢复后重新获得新的有限重试预算")
    func healthyFrameResetsIndependentStallBudget() {
        let monitor = HostVideoHealthMonitor()
        let start = Date(timeIntervalSinceReferenceDate: 20_000)
        monitor.beginSession(resetRetries: true, now: start)
        #expect(monitor.nextRecovery(now: start.addingTimeInterval(6)) == .retry(attempt: 1, delay: 0.5))

        monitor.beginSession(resetRetries: false, now: start.addingTimeInterval(7))
        monitor.recordFrame(now: start.addingTimeInterval(7.3))
        // 冷却期内即使停帧也不触发。
        #expect(monitor.nextRecovery(now: start.addingTimeInterval(11.3)) == .none)
        // 冷却结束且停帧超过 4 秒：健康画面已重置预算，重新从第 1 次开始。
        #expect(monitor.nextRecovery(now: start.addingTimeInterval(16.1)) == .retry(attempt: 1, delay: 0.5))
    }

    @Test("频繁恢复标记连接不稳定")
    func frequentRecoveriesMarkUnstable() {
        let monitor = HostVideoHealthMonitor()
        let start = Date(timeIntervalSinceReferenceDate: 40_000)
        monitor.beginSession(resetRetries: true, now: start)
        #expect(!monitor.isUnstable)
        _ = monitor.nextRecovery(now: start.addingTimeInterval(6))
        monitor.beginSession(resetRetries: false, now: start.addingTimeInterval(7))
        _ = monitor.nextRecovery(now: start.addingTimeInterval(16.5))
        monitor.beginSession(resetRetries: false, now: start.addingTimeInterval(17))
        _ = monitor.nextRecovery(now: start.addingTimeInterval(27))
        #expect(monitor.isUnstable)
    }

    @Test("停止后不会再触发后台重连")
    func stopDisablesRecovery() {
        let monitor = HostVideoHealthMonitor()
        let start = Date(timeIntervalSinceReferenceDate: 30_000)
        monitor.beginSession(resetRetries: true, now: start)
        monitor.stop()
        #expect(monitor.nextRecovery(now: start.addingTimeInterval(99)) == .none)
    }
}
