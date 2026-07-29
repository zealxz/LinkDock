import Foundation

/// An audio frame delivered on the negotiated binary path: one AAC-LC frame
/// (or the AudioSpecificConfig when `config` is set).
struct HostBinaryAudioFrame: Sendable {
    let ptsUs: Int64
    let config: Bool
    let audioData: Data
}

/// Parser for the binary audio frame plaintext (envelope marker `0x02`,
/// negotiated via the `audio` hello/welcome capability on top of
/// `binaryVideo`). Layout mirrors the Android `BinaryAudioProtocol`:
/// - byte 0: flags (bit0 codecConfig)
/// - bytes 1-8: int64 big-endian presentation time in microseconds
/// - bytes 9+: AAC-LC frame or AudioSpecificConfig
enum HostBinaryAudioProtocol {
    static let frameMarker: UInt8 = 0x02
    static let plaintextHeaderBytes = 9
    static let sampleRate = 48_000
    static let channelCount = 2

    static func decodeFrame(_ plaintext: Data) -> HostBinaryAudioFrame? {
        guard plaintext.count > plaintextHeaderBytes else { return nil }
        let start = plaintext.startIndex
        let flags = plaintext[start]
        let ptsRange = plaintext.index(start, offsetBy: 1)..<plaintext.index(start, offsetBy: 9)
        let pts = plaintext[ptsRange].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return HostBinaryAudioFrame(
            ptsUs: Int64(bitPattern: pts),
            config: flags & 0x01 != 0,
            audioData: Data(plaintext[plaintext.index(start, offsetBy: plaintextHeaderBytes)...])
        )
    }
}
