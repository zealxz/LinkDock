import Testing
@testable import RemotePhoneLink

@Suite("点击兼容策略")
struct ControlInputModeTests {
    @Test("自动模式先保留 Realme 的直接点击体验")
    func automaticStartsWithDirectTouchForRealme() {
        let device = DeviceDescriptor(
            serial: "Android.local.:39093",
            availability: .device,
            model: "RMX3370"
        )

        #expect(device.prefersCompatibilityMouse)
        #expect(ControlInputMode.automatic.resolved(for: device) == .directTouch)
        #expect(
            ControlInputMode.automatic.resolved(for: device).scrcpyMouseArgument
                == "--mouse=sdk"
        )
    }

    @Test("普通设备保留标准坐标点击")
    func automaticPreservesDirectTouchForGenericDevices() {
        let device = DeviceDescriptor(
            serial: "R58M123456A",
            availability: .device,
            model: "Pixel_8"
        )

        #expect(!device.prefersCompatibilityMouse)
        #expect(ControlInputMode.automatic.resolved(for: device) == .directTouch)
    }

    @Test("仅在自动普通直点收到明确注入错误时回退兼容鼠标")
    func fallsBackOnlyForProvenInjectionFailure() {
        #expect(
            ControlInputRecoveryPolicy.shouldFallbackToCompatibilityMouse(
                userPreference: .automatic,
                activeMode: .directTouch,
                processOutput: "ERROR: Injecting input events requires the INJECT_EVENTS permission"
            )
        )
        #expect(
            !ControlInputRecoveryPolicy.shouldFallbackToCompatibilityMouse(
                userPreference: .directTouch,
                activeMode: .directTouch,
                processOutput: "ERROR: Injecting input events requires the INJECT_EVENTS permission"
            )
        )
        #expect(
            !ControlInputRecoveryPolicy.shouldFallbackToCompatibilityMouse(
                userPreference: .automatic,
                activeMode: .compatibilityMouse,
                processOutput: "could not inject input"
            )
        )
    }
}
