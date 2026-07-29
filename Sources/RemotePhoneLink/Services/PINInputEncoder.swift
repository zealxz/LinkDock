import Foundation

struct AndroidCredentialKeyStroke: Equatable, Sendable {
    let keyCode: String
    let modifiers: [String]

    init(keyCode: String, modifiers: [String] = []) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

enum PINInputEncoder {
    /// The legacy Host route taps a fixed Android numeric keypad and retains
    /// its original bounds. These limits do not apply to the ADB/Wi-Fi route.
    static let minimumLength = 4
    static let maximumLength = 16

    /// Encodes a numeric PIN for the Host keypad-tap compatibility route.
    /// That route has no text keyboard and therefore intentionally remains
    /// digits-only.
    static func keyCodes(for pin: String) -> [String]? {
        guard (minimumLength...maximumLength).contains(pin.count) else { return nil }

        var codes: [String] = []
        codes.reserveCapacity(pin.count)
        for character in pin {
            guard let digit = character.wholeNumberValue, (0...9).contains(digit) else {
                return nil
            }
            // Android KEYCODE_0 is 7 and KEYCODE_9 is 16.
            codes.append(String(digit + 7))
        }
        return codes
    }

    /// Encodes an owner-entered ADB lock credential without placing its
    /// plaintext value in a shell command. Android keycodes 29...54 represent
    /// A...Z; uppercase letters are emitted with KEYCODE_SHIFT_LEFT (59).
    static func keyStrokes(for credential: String) -> [AndroidCredentialKeyStroke]? {
        guard !credential.isEmpty else { return nil }

        var strokes: [AndroidCredentialKeyStroke] = []
        strokes.reserveCapacity(credential.count)

        for character in credential {
            guard character.unicodeScalars.count == 1,
                  let scalar = character.unicodeScalars.first,
                  scalar.isASCII
            else { return nil }

            switch scalar.value {
            case 48...57:
                strokes.append(AndroidCredentialKeyStroke(
                    keyCode: String(scalar.value - 48 + 7)
                ))
            case 65...90:
                strokes.append(AndroidCredentialKeyStroke(
                    keyCode: String(scalar.value - 65 + 29),
                    modifiers: ["59"]
                ))
            case 97...122:
                strokes.append(AndroidCredentialKeyStroke(
                    keyCode: String(scalar.value - 97 + 29)
                ))
            default:
                return nil
            }
        }

        return strokes
    }

    static func sanitizedCredentialInput(_ value: String) -> String {
        String(value.filter { character in
            guard character.unicodeScalars.count == 1,
                  let scalar = character.unicodeScalars.first,
                  scalar.isASCII
            else { return false }
            return (48...57).contains(scalar.value)
                || (65...90).contains(scalar.value)
                || (97...122).contains(scalar.value)
        })
    }
}
