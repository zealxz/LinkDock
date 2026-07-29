import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("长期连接加密会话")
struct HostSessionCryptoTests {
    private let secret = Data((0...31).map(UInt8.init))
    private let phoneID = "a1b2c3d4e5f6"
    private let macID = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    private let clientNonce = "AAECAwQFBgcICQoLDA0ODw"
    private let serverNonce = "EBESExQVFhcYGRobHB0eHw"

    @Test("方向密钥隔离且帧可往返")
    func frameRoundTrip() throws {
        let sessionKey = HostSessionCrypto.sessionKey(
            pairingSecret: secret,
            phoneID: phoneID,
            macID: macID,
            clientNonce: clientNonce,
            serverNonce: serverNonce
        )
        let c2p = HostSessionCrypto.directionKey(
            sessionKey: sessionKey,
            direction: .clientToPhone
        )
        let p2c = HostSessionCrypto.directionKey(
            sessionKey: sessionKey,
            direction: .phoneToClient
        )
        #expect(c2p != p2c)
        #expect(sessionKey.base64URLString == "vHbHeiu80ygVyBHCa4lYxJY0beohTzBVfFRujonSirs")
        #expect(c2p.base64URLString == "DJeKfOJiVTFioUqOU4t78RkB0QyaMKvojho6jFL5OvQ")
        #expect(p2c.base64URLString == "r-RQzO93LFgTuivT1LEScKFR20C3Y_o20V5nBYd9qm8")

        let plaintext = Data(#"{"type":"ping"}"#.utf8)
        let encrypted = try HostSessionCrypto.encrypt(
            plaintext,
            key: c2p,
            direction: .clientToPhone,
            counter: 0
        )
        #expect(encrypted.base64URLString == "0-g8qIjAlZvr27ANNLcB5PkYs6w9wXAe4Cop-dX7_w")
        let decrypted = try HostSessionCrypto.decrypt(
            encrypted,
            key: c2p,
            direction: .clientToPhone,
            counter: 0
        )
        #expect(decrypted == plaintext)
        #expect(throws: (any Error).self) {
            try HostSessionCrypto.decrypt(
                encrypted,
                key: p2c,
                direction: .phoneToClient,
                counter: 0
            )
        }
    }

    @Test("计数器改变密文并阻止重放")
    func counterPreventsReplay() throws {
        let sessionKey = HostSessionCrypto.sessionKey(
            pairingSecret: secret,
            phoneID: phoneID,
            macID: macID,
            clientNonce: clientNonce,
            serverNonce: serverNonce
        )
        let key = HostSessionCrypto.directionKey(
            sessionKey: sessionKey,
            direction: .clientToPhone
        )
        let plaintext = Data("same".utf8)
        let first = try HostSessionCrypto.encrypt(
            plaintext,
            key: key,
            direction: .clientToPhone,
            counter: 0
        )
        let second = try HostSessionCrypto.encrypt(
            plaintext,
            key: key,
            direction: .clientToPhone,
            counter: 1
        )
        #expect(first != second)
        #expect(throws: (any Error).self) {
            try HostSessionCrypto.decrypt(
                first,
                key: key,
                direction: .clientToPhone,
                counter: 1
            )
        }
    }
}
