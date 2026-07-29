import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("手机 Host 安全配对协议")
struct HostPairingCryptoTests {
    private let invitationID = "11111111-2222-3333-4444-555555555555"
    private let phoneID = "a1b2c3d4e5f6"
    private let nonce = "AAECAwQFBgcICQoLDA0ODw"
    private let macID = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    private let secret = Data((0...31).map(UInt8.init))

    @Test("Base64URL 可无损往返且不含填充")
    func base64URLRoundTrip() {
        let data = Data((0...63).map(UInt8.init))
        let encoded = data.base64URLString

        #expect(!encoded.contains("+"))
        #expect(!encoded.contains("/"))
        #expect(!encoded.contains("="))
        #expect(Data(base64URLString: encoded) == data)
    }

    @Test("请求 HMAC 与 Android 固定向量一致")
    func requestVector() {
        let canonical = HostPairingCrypto.requestCanonicalData(
            invitationID: invitationID,
            phoneID: phoneID,
            nonce: nonce
        )
        let proof = HostPairingCrypto.authenticationCode(
            for: canonical,
            secret: secret
        )

        #expect(proof.base64URLString == "R93oRaas3pq76yirnmatYe4EjlfSfWetV0XNs-ZwifY")
        #expect(HostPairingCrypto.isValid(code: proof, for: canonical, secret: secret))
    }

    @Test("响应 HMAC 与 Android 固定向量一致")
    func responseVector() {
        let canonical = HostPairingCrypto.responseCanonicalData(
            invitationID: invitationID,
            phoneID: phoneID,
            nonce: nonce,
            macID: macID
        )
        let proof = HostPairingCrypto.authenticationCode(
            for: canonical,
            secret: secret
        )

        #expect(proof.base64URLString == "x-IF0lGOPRD_g0sq-34x8Z53zyoC5SxzVEJc_CzahEk")
    }

    @Test("二维码 URL 保留完整 Unicode 设备名与协议字段")
    func invitationURL() throws {
        let invitation = HostPairingInvitation(
            id: UUID(uuidString: invitationID)!,
            macID: UUID(uuidString: macID)!,
            macName: "书房的 Mac",
            host: "192.168.1.8",
            port: 45123,
            secret: secret,
            expiresAt: Date(timeIntervalSince1970: 1_900_000_000)
        )

        let url = try #require(invitation.url)
        let components = try #require(
            URLComponents(url: url, resolvingAgainstBaseURL: false)
        )
        let values = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap {
            item in item.value.map { (item.name, $0) }
        })

        #expect(components.scheme == "remotephonelink")
        #expect(components.host == "pair")
        #expect(values["name"] == "书房的 Mac")
        #expect(values["host"] == "192.168.1.8")
        #expect(values["port"] == "45123")
        #expect(values["secret"] == secret.base64URLString)
    }
}
