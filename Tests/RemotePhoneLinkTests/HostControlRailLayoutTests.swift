import Testing
@testable import RemotePhoneLink

@Suite("Host 控制栏布局")
struct HostControlRailLayoutTests {
    @Test("主控制栏保留返回、主页、任务和四向滑动")
    func keepsRequestedPrimaryActionsVisible() {
        #expect(HostControlRailLayout.primaryActions.contains(.back))
        #expect(HostControlRailLayout.primaryActions.contains(.home))
        #expect(HostControlRailLayout.primaryActions.contains(.recents))
        #expect(HostControlRailLayout.primaryActions.contains(.swipeLeft))
        #expect(HostControlRailLayout.primaryActions.contains(.swipeRight))
        #expect(HostControlRailLayout.primaryActions.contains(.swipeUp))
        #expect(HostControlRailLayout.primaryActions.contains(.swipeDown))
    }

    @Test("设备菜单覆盖全部其余硬件式操作且不遗漏任何指令")
    func keepsEveryActionReachable() {
        #expect(Set(HostControlRailLayout.allActions) == Set(HostRemoteAction.allCases))
        #expect(Set(HostControlRailLayout.primaryActions).isDisjoint(
            with: Set(HostControlRailLayout.deviceActions)
        ))
    }
}
