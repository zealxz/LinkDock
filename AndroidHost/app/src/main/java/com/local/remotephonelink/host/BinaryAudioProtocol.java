package com.local.remotephonelink.host;

import java.nio.ByteBuffer;

/**
 * Wire helpers for the negotiated binary audio frame path (Host 0.4.1+).
 *
 * Audio reuses the exact envelope discipline of {@link BinaryVideoProtocol}
 * with its own marker byte, so both media kinds share one AES-GCM key and
 * one monotonically increasing counter sequence with JSON control frames:
 *
 * <pre>
 * 0x02 | uint32 payloadLength | uint64 counter | ciphertext
 * </pre>
 *
 * Decrypted plaintext layout:
 *
 * <pre>
 * byte 0    flags (bit0 codecConfig — AAC AudioSpecificConfig)
 * bytes 1-8 int64 big-endian presentation time (microseconds)
 * bytes 9+  AAC-LC frame (or AudioSpecificConfig when bit0 is set)
 * </pre>
 *
 * AAC-LC at 48 kHz stereo was chosen over Opus deliberately: MediaCodec has
 * had a universal AAC encoder since API 16 (Opus encoding starts at 29 and
 * is software-only on many devices), and macOS decodes AAC in hardware.
 */
final class BinaryAudioProtocol {
    static final byte FRAME_MARKER = 0x02;
    static final int FLAG_CODEC_CONFIG = 1;
    static final int PLAINTEXT_HEADER_BYTES = 9;
    static final int SAMPLE_RATE = 48_000;
    static final int CHANNEL_COUNT = 2;
    static final int BIT_RATE = 128_000;

    private BinaryAudioProtocol() {}

    static byte[] encodePlaintext(
            boolean codecConfig,
            long presentationTimeUs,
            byte[] audioData
    ) {
        return ByteBuffer.allocate(PLAINTEXT_HEADER_BYTES + audioData.length)
                .put((byte) (codecConfig ? FLAG_CODEC_CONFIG : 0))
                .putLong(presentationTimeUs)
                .put(audioData)
                .array();
    }

    static byte[] envelope(long counter, byte[] ciphertext) {
        return ByteBuffer.allocate(1 + 4 + 8 + ciphertext.length)
                .put(FRAME_MARKER)
                .putInt(8 + ciphertext.length)
                .putLong(counter)
                .put(ciphertext)
                .array();
    }
}
