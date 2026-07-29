import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("Host 剪贴板推送命令")
struct HostRemoteCommandClipboardTests {
    @Test("剪贴板命令携带动作与文本")
    func encodesClipboardCommand() throws {
        let command = HostRemoteCommand(clipboardText: "你好，LinkDock")
        #expect(command.action == "setClipboard")
        let json = String(
            data: try JSONEncoder().encode(command),
            encoding: .utf8
        ) ?? ""
        #expect(json.contains(#""action":"setClipboard""#))
        #expect(json.contains("你好，LinkDock"))
    }

    @Test("超长文本截断后加密封装仍在手机行上限内")
    func truncatesToWireBound() throws {
        let oversized = String(repeating: "剪", count: 20_000)
        let command = HostRemoteCommand(clipboardText: oversized)
        let text = try #require(command.text)
        #expect(!text.isEmpty)
        #expect(text.count < oversized.count)
        // 模拟线路封装：内层 JSON + 16 字节 GCM 标签 → base64 → 外层 frame。
        let inner = try JSONEncoder().encode(command)
        let lineLength = ((inner.count + 16 + 2) / 3) * 4 + 96
        #expect(lineLength <= 16_384)
    }

    @Test("控制字符按转义后字节计算预算")
    func controlCharactersUseEscapedWidth() throws {
        let hostile = String(repeating: "\u{01}", count: 20_000)
        let command = HostRemoteCommand(clipboardText: hostile)
        let inner = try JSONEncoder().encode(command)
        let lineLength = ((inner.count + 16 + 2) / 3) * 4 + 96
        #expect(lineLength <= 16_384)
    }

    @Test("短文本不被截断")
    func shortTextIsUntouched() {
        let text = String(repeating: "a", count: 11_500)
        #expect(HostRemoteCommand.truncatedClipboardText(text) == text)
    }

    @Test("应用启动命令只接受规范包名")
    func validatesLaunchPackageName() throws {
        let command = try #require(HostRemoteCommand(packageName: "com.example.notes"))
        #expect(command.action == "launchApp")
        #expect(command.packageName == "com.example.notes")
        #expect(HostRemoteCommand(packageName: "com.example.notes;rm -rf /") == nil)
        #expect(HostRemoteCommand(packageName: "https://example.com") == nil)
        #expect(HostRemoteCommand(packageName: "single") == nil)
    }

    @Test("普通输入命令不携带文本或包名字段")
    func otherCommandsOmitSensitiveFields() throws {
        let json = String(
            data: try JSONEncoder().encode(HostRemoteCommand(tapX: 0.5, y: 0.5)),
            encoding: .utf8
        ) ?? ""
        #expect(!json.contains(#""text""#))
        #expect(!json.contains(#""packageName""#))
    }
}
