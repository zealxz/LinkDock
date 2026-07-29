import Testing
@testable import RemotePhoneLink

@Suite("锁屏凭据按键编码")
struct PINInputEncoderTests {
    @Test("Host 数字 PIN 转为 Android keycode")
    func encodesHostDigits() {
        #expect(PINInputEncoder.keyCodes(for: "0129") == ["7", "8", "9", "16"])
    }

    @Test("Host 固定数字键盘路线仍拒绝字母")
    func hostRouteRemainsDigitsOnly() {
        #expect(PINInputEncoder.keyCodes(for: "123") == nil)
        #expect(PINInputEncoder.keyCodes(for: "12a4") == nil)
        #expect(PINInputEncoder.keyCodes(for: String(repeating: "1", count: 17)) == nil)
    }

    @Test("ADB 路线编码小写字母和数字")
    func encodesLowercaseCredential() throws {
        let strokes = try #require(PINInputEncoder.keyStrokes(for: "a9z0"))
        #expect(strokes == [
            AndroidCredentialKeyStroke(keyCode: "29"),
            AndroidCredentialKeyStroke(keyCode: "16"),
            AndroidCredentialKeyStroke(keyCode: "54"),
            AndroidCredentialKeyStroke(keyCode: "7"),
        ])
    }

    @Test("ADB 路线使用 Shift 组合输入大写字母")
    func encodesUppercaseCredential() throws {
        let strokes = try #require(PINInputEncoder.keyStrokes(for: "A1Z9"))
        #expect(strokes == [
            AndroidCredentialKeyStroke(keyCode: "29", modifiers: ["59"]),
            AndroidCredentialKeyStroke(keyCode: "8"),
            AndroidCredentialKeyStroke(keyCode: "54", modifiers: ["59"]),
            AndroidCredentialKeyStroke(keyCode: "16"),
        ])
    }

    @Test("ADB 路线拒绝空值、非 ASCII 和符号")
    func rejectsUnsupportedCredentials() {
        #expect(PINInputEncoder.keyStrokes(for: "") == nil)
        #expect(PINInputEncoder.keyStrokes(for: "ab c1") == nil)
        #expect(PINInputEncoder.keyStrokes(for: "ab-c1") == nil)
        #expect(PINInputEncoder.keyStrokes(for: "密码12ab") == nil)
    }

    @Test("ADB 路线不设置人为长度上限")
    func acceptsLongCredential() throws {
        let credential = String(repeating: "aB9", count: 40)
        let strokes = try #require(PINInputEncoder.keyStrokes(for: credential))
        #expect(strokes.count == credential.count)
        #expect(strokes.first == AndroidCredentialKeyStroke(keyCode: "29"))
        #expect(strokes.last == AndroidCredentialKeyStroke(keyCode: "16"))
    }

    @Test("安全输入只移除不支持字符且不截断")
    func sanitizesCredentialInput() {
        let suffix = String(repeating: "z", count: 40)
        let input = " A1-密码b2_" + suffix
        #expect(
            PINInputEncoder.sanitizedCredentialInput(input)
                == "A1b2" + suffix
        )
    }
}
