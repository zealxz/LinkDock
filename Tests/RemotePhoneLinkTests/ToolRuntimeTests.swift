import Testing
@testable import RemotePhoneLink

@Suite("工具运行时")
struct ToolRuntimeTests {
    @Test("工具存在时明确选择 Platform-Tools 的 ADB")
    func selectsPlatformToolsADBWhenBootstrapped() throws {
        guard let runtime = try? ToolRuntime.discover() else {
            // 公开仓库不提交第三方二进制；bootstrap 后再覆盖此集成路径。
            return
        }
        #expect(runtime.adbURL.deletingLastPathComponent().lastPathComponent == "platform-tools")
        #expect(runtime.scrcpyURL.deletingLastPathComponent().lastPathComponent == "scrcpy")
        #expect(runtime.environment["ADB"] == runtime.adbURL.path)
        #expect(runtime.environment["ANDROID_ADB_SERVER_PORT"] == "5038")
    }
}
