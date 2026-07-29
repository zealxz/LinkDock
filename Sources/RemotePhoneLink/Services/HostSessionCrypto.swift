import CryptoKit
import Foundation

enum HostSessionDirection: String, Sendable {
    case clientToPhone = "c2p"
    case phoneToClient = "p2c"
}

enum HostSessionCrypto {
    static func helloCanonicalData(
        phoneID: String,
        macID: String,
        clientNonce: String
    ) -> Data {
        Data("RPL-HELLO-V1\n\(phoneID)\n\(macID)\n\(clientNonce)".utf8)
    }

    static func welcomeCanonicalData(
        phoneID: String,
        macID: String,
        clientNonce: String,
        serverNonce: String
    ) -> Data {
        Data(
            "RPL-WELCOME-V1\n\(phoneID)\n\(macID)\n\(clientNonce)\n\(serverNonce)".utf8
        )
    }

    static func sessionKey(
        pairingSecret: Data,
        phoneID: String,
        macID: String,
        clientNonce: String,
        serverNonce: String
    ) -> Data {
        let context = Data(
            "RPL-SESSION-V1\n\(phoneID)\n\(macID)\n\(clientNonce)\n\(serverNonce)".utf8
        )
        return HostPairingCrypto.authenticationCode(
            for: context,
            secret: pairingSecret
        )
    }

    static func directionKey(
        sessionKey: Data,
        direction: HostSessionDirection
    ) -> Data {
        HostPairingCrypto.authenticationCode(
            for: Data("RPL-DIRECTION-V1\n\(direction.rawValue)".utf8),
            secret: sessionKey
        )
    }

    static func encrypt(
        _ plaintext: Data,
        key: Data,
        direction: HostSessionDirection,
        counter: UInt64
    ) throws -> Data {
        let sealed = try AES.GCM.seal(
            plaintext,
            using: SymmetricKey(data: key),
            nonce: try AES.GCM.Nonce(data: nonce(direction: direction, counter: counter)),
            authenticating: additionalData(direction: direction, counter: counter)
        )
        return sealed.ciphertext + sealed.tag
    }

    static func decrypt(
        _ ciphertextAndTag: Data,
        key: Data,
        direction: HostSessionDirection,
        counter: UInt64
    ) throws -> Data {
        guard ciphertextAndTag.count >= 16 else {
            throw HostPairingError.authenticationFailed
        }
        let split = ciphertextAndTag.index(ciphertextAndTag.endIndex, offsetBy: -16)
        let box = try AES.GCM.SealedBox(
            nonce: AES.GCM.Nonce(data: nonce(direction: direction, counter: counter)),
            ciphertext: ciphertextAndTag[..<split],
            tag: ciphertextAndTag[split...]
        )
        return try AES.GCM.open(
            box,
            using: SymmetricKey(data: key),
            authenticating: additionalData(direction: direction, counter: counter)
        )
    }

    private static func nonce(
        direction: HostSessionDirection,
        counter: UInt64
    ) -> Data {
        var data = Data(
            direction == .clientToPhone
                ? [0x43, 0x32, 0x50, 0x01]
                : [0x50, 0x32, 0x43, 0x01]
        )
        var bigEndianCounter = counter.bigEndian
        withUnsafeBytes(of: &bigEndianCounter) { data.append(contentsOf: $0) }
        return data
    }

    private static func additionalData(
        direction: HostSessionDirection,
        counter: UInt64
    ) -> Data {
        Data("RPL-FRAME-V1\n\(direction.rawValue)\n\(counter)".utf8)
    }
}
