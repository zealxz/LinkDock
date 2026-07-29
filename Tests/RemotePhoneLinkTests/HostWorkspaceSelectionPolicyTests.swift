import Testing
@testable import RemotePhoneLink

@Suite("Host 工作台后台发现策略")
struct HostWorkspaceSelectionPolicyTests {
    @Test("Host 无法控制时优先显示已授权的直接控制通道")
    func prefersADBWhenHostControlIsUnavailable() {
        #expect(
            HostWorkspaceSelectionPolicy.shouldPreferADBWhenHostControlUnavailable(
                hasUsableHostControl: false,
                hasAvailableADBTransport: true
            )
        )
        #expect(
            !HostWorkspaceSelectionPolicy.shouldPreferADBWhenHostControlUnavailable(
                hasUsableHostControl: true,
                hasAvailableADBTransport: true
            )
        )
        #expect(
            !HostWorkspaceSelectionPolicy.shouldPreferADBWhenHostControlUnavailable(
                hasUsableHostControl: false,
                hasAvailableADBTransport: false
            )
        )
    }

    @Test("桌面自动启动仅在 Host 尚不能控制时使用 ADB 兼容通道")
    func autoStartPrefersAvailableADBTransportOnlyWhenHostIsUnavailable() {
        #expect(
            HostWorkspaceSelectionPolicy.shouldPreferADBForAutoStart(
                autoStartPending: true,
                hasAvailableADBTransport: true
            )
        )
        #expect(
            !HostWorkspaceSelectionPolicy.shouldPreferADBForAutoStart(
                autoStartPending: false,
                hasAvailableADBTransport: true
            )
        )
        #expect(
            !HostWorkspaceSelectionPolicy.shouldPreferADBForAutoStart(
                autoStartPending: true,
                hasAvailableADBTransport: true,
                hasUsableHostControl: true
            )
        )
    }

    @Test("后台 ADB 恢复不抢走已选 Host 工作台")
    func preservesHostWorkspace() {
        #expect(
            !HostWorkspaceSelectionPolicy.shouldPromoteDiscoveredADBTransport(
                autoStartPending: false,
                isHostWorkspaceSelected: true,
                hasSelectedADBDevice: false
            )
        )
    }

    @Test("初始引导可进入新发现的兼容设备")
    func promotesUnselectedDevice() {
        #expect(
            HostWorkspaceSelectionPolicy.shouldPromoteDiscoveredADBTransport(
                autoStartPending: false,
                isHostWorkspaceSelected: false,
                hasSelectedADBDevice: false
            )
        )
    }

    @Test("用户开启自动开始时允许进入兼容会话")
    func permitsExplicitAutoStart() {
        #expect(
            HostWorkspaceSelectionPolicy.shouldPromoteDiscoveredADBTransport(
                autoStartPending: true,
                isHostWorkspaceSelected: true,
                hasSelectedADBDevice: false
            )
        )
    }
}
