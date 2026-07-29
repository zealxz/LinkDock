import Testing
@testable import RemotePhoneLink

@Suite("局域网 PIN 解锁规划")
struct HostPINUnlockPlannerTests {
    @Test("只有完整的加密手势会话可用于锁屏解锁")
    func requiresLiveGestureChannel() {
        #expect(HostPINUnlockPlanner.canUnlock(
            hasActiveSession: true,
            commandsEnabled: true,
            gesturesEnabled: true,
            screenLocked: true
        ))
        #expect(!HostPINUnlockPlanner.canUnlock(
            hasActiveSession: false,
            commandsEnabled: true,
            gesturesEnabled: true,
            screenLocked: true
        ))
        #expect(!HostPINUnlockPlanner.canUnlock(
            hasActiveSession: true,
            commandsEnabled: true,
            gesturesEnabled: false,
            screenLocked: true
        ))
        #expect(!HostPINUnlockPlanner.canUnlock(
            hasActiveSession: true,
            commandsEnabled: true,
            gesturesEnabled: true,
            screenLocked: false
        ))
    }

    @Test("数字 PIN 会映射为标准纵向锁屏键盘点击")
    func mapsDigitsToNormalizedKeypad() throws {
        let points = try #require(HostPINUnlockPlanner.tapPoints(for: "0129"))
        #expect(points.count == 4)
        #expect(points[0] == HostNormalizedTouchPoint(x: 0.500, y: 0.835))
        #expect(points[1] == HostNormalizedTouchPoint(x: 0.255, y: 0.565))
        #expect(points[2] == HostNormalizedTouchPoint(x: 0.500, y: 0.565))
        #expect(points[3] == HostNormalizedTouchPoint(x: 0.745, y: 0.745))
    }

    @Test("无效 PIN 不产生任何触摸计划")
    func rejectsInvalidPIN() {
        #expect(HostPINUnlockPlanner.tapPoints(for: "123") == nil)
        #expect(HostPINUnlockPlanner.tapPoints(for: "12a4") == nil)
        #expect(
            HostPINUnlockPlanner.tapPoints(
                for: String(repeating: "1", count: PINInputEncoder.maximumLength + 1)
            ) == nil
        )
    }
}
