import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("scrcpy 启动参数组装")
struct MirrorServiceArgumentsTests {
    private var device: DeviceDescriptor {
        DeviceDescriptor(serial: "R58M123456A", availability: .device, model: "SM_A525F")
    }

    @Test("默认配置：sdk 键盘、无虚拟屏、关闭音频与剪贴板")
    func defaultConfiguration() {
        let arguments = MirrorService.launchArguments(
            device: device,
            configuration: MirrorConfiguration(
                profile: .balanced,
                controlInputMode: .directTouch,
                audioEnabled: false,
                clipboardSyncEnabled: false
            )
        )
        #expect(arguments.contains("--serial=R58M123456A"))
        #expect(arguments.contains("--keyboard=sdk"))
        #expect(arguments.contains("--no-audio"))
        #expect(arguments.contains("--no-clipboard-autosync"))
        #expect(!arguments.contains("--new-display"))
        #expect(!arguments.contains("--keyboard=uhid"))
    }

    @Test("虚拟屏与 UHID 键盘开关映射为对应参数")
    func virtualDisplayAndUHID() {
        let arguments = MirrorService.launchArguments(
            device: device,
            configuration: MirrorConfiguration(
                profile: .balanced,
                controlInputMode: .directTouch,
                audioEnabled: true,
                clipboardSyncEnabled: true,
                virtualDisplayEnabled: true,
                uhidKeyboardEnabled: true
            )
        )
        #expect(arguments.contains("--new-display"))
        #expect(arguments.contains("--keyboard=uhid"))
        #expect(!arguments.contains("--keyboard=sdk"))
        #expect(!arguments.contains("--no-audio"))
        #expect(!arguments.contains("--no-clipboard-autosync"))
    }
}
