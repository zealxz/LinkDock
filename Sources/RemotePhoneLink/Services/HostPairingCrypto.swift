import CryptoKit
import Foundation
import Security

enum HostPairingCrypto {
    static let protocolVersion = 1
    static let invitationLifetime: TimeInterval = 120

    static func randomSecret() -> Data {
        randomBytes(count: 32)
    }

    static func randomBytes(count: Int) -> Data {
        precondition(count > 0)
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, count, buffer.baseAddress!)
        }
        precondition(status == errSecSuccess, "Secure random generation failed")
        return bytes
    }

    static func requestCanonicalData(
        invitationID: String,
        phoneID: String,
        nonce: String
    ) -> Data {
        Data(
            "RPL-PAIR-REQUEST-V1\n\(invitationID)\n\(phoneID)\n\(nonce)"
                .utf8
        )
    }

    static func responseCanonicalData(
        invitationID: String,
        phoneID: String,
        nonce: String,
        macID: String
    ) -> Data {
        Data(
            "RPL-PAIR-RESPONSE-V1\n\(invitationID)\n\(phoneID)\n\(nonce)\n\(macID)"
                .utf8
        )
    }

    static func authenticationCode(for data: Data, secret: Data) -> Data {
        let code = HMAC<SHA256>.authenticationCode(
            for: data,
            using: SymmetricKey(data: secret)
        )
        return Data(code)
    }

    static func isValid(code: Data, for data: Data, secret: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(
            code,
            authenticating: data,
            using: SymmetricKey(data: secret)
        )
    }
}

extension Data {
    var base64URLString: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLString: String) {
        var value = base64URLString
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = value.count % 4
        if remainder != 0 {
            value += String(repeating: "=", count: 4 - remainder)
        }
        self.init(base64Encoded: value)
    }
}
