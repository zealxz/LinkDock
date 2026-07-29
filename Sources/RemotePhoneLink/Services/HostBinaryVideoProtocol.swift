import Foundation

/// A video frame delivered on the negotiated binary path. Carries the raw
/// H.264 access unit without any base64 round-trip.
struct HostBinaryVideoFrame: Sendable {
    let ptsUs: Int64
    let key: Bool
    let config: Bool
    let commands: Bool
    let gestures: Bool
    let screenLocked: Bool
    let videoData: Data
}

/// Parser for the binary video frame plaintext negotiated via the
/// `binaryVideo` hello/welcome capability flag.
///
/// Wire envelope (written by the Android Host after the JSON writer flush):
/// `0x01 | uint32 payloadLength | uint64 counter | ciphertext`, where
/// `payloadLength` covers counter + ciphertext. The AES-GCM keys, direction
/// and shared counter sequence are identical to the JSON frame path, so
/// replay protection is unchanged. Decrypted plaintext layout:
/// - byte 0: frame flags (bit0 keyFrame, bit1 codecConfig)
/// - byte 1: state flags (bit0 commands, bit1 gestures, bit2 screenLocked)
/// - bytes 2-9: int64 big-endian presentation time in microseconds
/// - bytes 10+: raw H.264 access unit
enum HostBinaryVideoProtocol {
    static let frameMarker: UInt8 = 0x01
    static let plaintextHeaderBytes = 10

    static func decodeFrame(_ plaintext: Data) -> HostBinaryVideoFrame? {
        guard plaintext.count > plaintextHeaderBytes else { return nil }
        let start = plaintext.startIndex
        let frameFlags = plaintext[start]
        let stateFlags = plaintext[plaintext.index(start, offsetBy: 1)]
        let ptsRange = plaintext.index(start, offsetBy: 2)..<plaintext.index(start, offsetBy: 10)
        let pts = plaintext[ptsRange].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return HostBinaryVideoFrame(
            ptsUs: Int64(bitPattern: pts),
            key: frameFlags & 0x01 != 0,
            config: frameFlags & 0x02 != 0,
            commands: stateFlags & 0x01 != 0,
            gestures: stateFlags & 0x02 != 0,
            screenLocked: stateFlags & 0x04 != 0,
            videoData: Data(plaintext[plaintext.index(start, offsetBy: plaintextHeaderBytes)...])
        )
    }
}
