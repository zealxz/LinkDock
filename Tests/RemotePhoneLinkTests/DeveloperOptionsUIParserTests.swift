import Testing
@testable import RemotePhoneLink

@Suite("开发者选项界面解析")
struct DeveloperOptionsUIParserTests {
    @Test("找到 ADB 授权超时开关中心")
    func findsAuthorizationTimeoutSwitch() {
        let hierarchy = """
        <node text="停用 adb 授权超时功能" resource-id="android:id/title" />
        <node text="关闭" resource-id="android:id/switch_widget" class="android.widget.Switch" checkable="true" checked="false" bounds="[876,469][984,535]" />
        """
        let point = DeveloperOptionsUIParser.authorizationTimeoutSwitchCenter(from: hierarchy)
        #expect(point?.x == 930)
        #expect(point?.y == 502)
    }

    @Test("已开启时不重复点击")
    func doesNotTapEnabledSwitch() {
        let hierarchy = """
        <node text="Disable adb authorization timeout" />
        <node resource-id="android:id/switch_widget" checked="true" bounds="[10,20][30,40]" />
        """
        #expect(DeveloperOptionsUIParser.authorizationTimeoutSwitchCenter(from: hierarchy) == nil)
    }

    @Test("解析屏幕尺寸")
    func parsesScreenSize() {
        let size = DeveloperOptionsUIParser.screenSize(from: "Physical size: 1080x2400")
        #expect(size?.width == 1080)
        #expect(size?.height == 2400)
    }
}
