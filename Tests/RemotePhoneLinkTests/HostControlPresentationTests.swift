import Testing
@testable import RemotePhoneLink

@Suite("Host 控制工作台状态呈现")
struct HostControlPresentationTests {
    @Test("锁屏状态不会被呈现为正常控制")
    func showsSecureUnlockState() {
        #expect(
            HostControlPresentation.statusText(
                isConnecting: false,
                hasFirstFrame: true,
                screenSharingEnabled: true,
                commandsEnabled: true,
                screenLocked: true,
                isRecoveringUnlockChannel: false,
                hasFailure: false
            ) == "等待安全解锁"
        )
        #expect(
            HostControlPresentation.connectionHint(
                screenSharingEnabled: true,
                commandsEnabled: true,
                screenLocked: true,
                isRecoveringUnlockChannel: false
            ).contains("输入 PIN")
        )
    }

    @Test("锁屏只保留硬件式动作")
    func restrictsSecureLockActions() {
        #expect(
            HostControlPresentation.allows(
                .wake,
                hasActiveSession: true,
                commandsEnabled: true,
                screenLocked: true
            )
        )
        #expect(
            HostControlPresentation.allows(
                .volumeUp,
                hasActiveSession: true,
                commandsEnabled: true,
                screenLocked: true
            )
        )
        #expect(
            !HostControlPresentation.allows(
                .home,
                hasActiveSession: true,
                commandsEnabled: true,
                screenLocked: true
            )
        )
        #expect(
            !HostControlPresentation.allowsDirectManipulation(
                hasActiveSession: true,
                commandsEnabled: true,
                screenLocked: true
            )
        )
    }

    @Test("正常在线状态仍允许完整控制")
    func preservesInteractiveStateAfterUnlock() {
        #expect(
            HostControlPresentation.statusText(
                isConnecting: false,
                hasFirstFrame: true,
                screenSharingEnabled: true,
                commandsEnabled: true,
                screenLocked: false,
                isRecoveringUnlockChannel: false,
                hasFailure: false
            ) == "正在控制"
        )
        #expect(
            HostControlPresentation.allows(
                .swipeLeft,
                hasActiveSession: true,
                commandsEnabled: true,
                screenLocked: false
            )
        )
        #expect(
            HostControlPresentation.allowsDirectManipulation(
                hasActiveSession: true,
                commandsEnabled: true,
                screenLocked: false
            )
        )
    }

    @Test("手势能力未就绪时不暴露无效的画面点击")
    func restrictsDirectManipulationWithoutGestureCapability() {
        #expect(
            HostControlPresentation.statusText(
                isConnecting: false,
                hasFirstFrame: true,
                screenSharingEnabled: true,
                commandsEnabled: true,
                gesturesEnabled: false,
                screenLocked: false,
                isRecoveringUnlockChannel: false,
                hasFailure: false
            ) == "快捷控制"
        )
        #expect(
            !HostControlPresentation.allowsDirectManipulation(
                hasActiveSession: true,
                commandsEnabled: true,
                gesturesEnabled: false,
                screenLocked: false
            )
        )
        #expect(
            !HostControlPresentation.allows(
                .swipeLeft,
                hasActiveSession: true,
                commandsEnabled: true,
                gesturesEnabled: false,
                screenLocked: false
            )
        )
        #expect(
            HostControlPresentation.allows(
                .home,
                hasActiveSession: true,
                commandsEnabled: true,
                gesturesEnabled: false,
                screenLocked: false
            )
        )
        #expect(
            HostControlPresentation.connectionHint(
                screenSharingEnabled: true,
                commandsEnabled: true,
                gesturesEnabled: false,
                screenLocked: false,
                isRecoveringUnlockChannel: false
            ).contains("快捷控制")
        )
    }

    @Test("锁屏在首帧尚未抵达时仍优先显示安全解锁路线")
    func prioritizesSecureUnlockBeforeFirstFrame() {
        #expect(
            HostControlPresentation.phase(
                isConnecting: false,
                hasFirstFrame: false,
                screenSharingEnabled: true,
                commandsEnabled: true,
                screenLocked: true,
                isRecoveringUnlockChannel: false,
                hasFailure: false
            ) == .secureUnlock(isRecoveringChannel: false)
        )
    }

    @Test("锁屏解锁路线不会被重连或画面错误覆盖")
    func prioritizesSecureUnlockOverVideoFailures() {
        #expect(
            HostControlPresentation.phase(
                isConnecting: true,
                hasFirstFrame: true,
                screenSharingEnabled: true,
                commandsEnabled: true,
                screenLocked: true,
                isRecoveringUnlockChannel: true,
                hasFailure: true
            ) == .secureUnlock(isRecoveringChannel: true)
        )
    }

    @Test("旧画面重连期间不会继续呈现为可直接控制")
    func prioritizesConnectingOverRetainedFrame() {
        #expect(
            HostControlPresentation.phase(
                isConnecting: true,
                hasFirstFrame: true,
                screenSharingEnabled: true,
                commandsEnabled: true,
                screenLocked: false,
                isRecoveringUnlockChannel: false,
                hasFailure: false
            ) == .connecting
        )
    }

    @Test("输入拒绝被视为控制权限恢复，而非画面连接失败")
    func recognizesRecoverableControlErrors() {
        #expect(HostControlPresentation.isRecoverableControlError(
            HostDiscoveryError.commandRejected
        ))
        #expect(HostControlPresentation.isRecoverableControlError(
            HostDiscoveryError.commandsUnavailable
        ))
        #expect(!HostControlPresentation.isRecoverableControlError(
            HostDiscoveryError.connectionFailed("同一局域网暂不可达")
        ))
    }
}
