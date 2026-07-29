package com.local.remotephonelink.host;

import java.nio.ByteBuffer;

/**
 * Wire helpers for the negotiated binary video frame path.
 *
 * The legacy JSON path base64-encodes the H.264 payload twice (once inside
 * the JSON frame, once for the AES-GCM ciphertext), inflating every frame to
 * roughly 1.78x its raw size and burning CPU on two text codecs per frame.
 * When both ends negotiate {@code binaryVideo} during the hello/welcome
 * handshake, video frames are sent as:
 *
 * <pre>
 * 0x01 | uint32 payloadLength | uint64 counter | ciphertext
 * </pre>
 *
 * where {@code payloadLength} covers counter + ciphertext bytes. The marker
 * byte can never collide with a JSON line (which starts with '{'). The
 * decrypted plaintext layout is:
 *
 * <pre>
 * byte 0    frame flags   (bit0 keyFrame, bit1 codecConfig)
 * byte 1    state flags   (bit0 commands, bit1 gestures, bit2 screenLocked)
 * bytes 2-9 int64 big-endian presentation time (microseconds)
 * bytes 10+ raw H.264 access unit
 * </pre>
 *
 * Encryption reuses HostSessionProtocol with the same monotonically
 * increasing counter sequence shared with JSON frames, so replay protection
 * and framing order are identical to the legacy path.
 */
final class BinaryVideoProtocol {
    static final byte FRAME_MARKER = 0x01;
    static final int FLAG_KEY_FRAME = 1;
    static final int FLAG_CODEC_CONFIG = 1 << 1;
    static final int STATE_COMMANDS = 1;
    static final int STATE_GESTURES = 1 << 1;
    static final int STATE_SCREEN_LOCKED = 1 << 2;
    static final int PLAINTEXT_HEADER_BYTES = 10;

    private BinaryVideoProtocol() {}

    static byte[] encodePlaintext(
            boolean keyFrame,
            boolean codecConfig,
            boolean commands,
            boolean gestures,
            boolean screenLocked,
            long presentationTimeUs,
            byte[] videoData
    ) {
        int frameFlags = (keyFrame ? FLAG_KEY_FRAME : 0)
                | (codecConfig ? FLAG_CODEC_CONFIG : 0);
        int stateFlags = (commands ? STATE_COMMANDS : 0)
                | (gestures ? STATE_GESTURES : 0)
                | (screenLocked ? STATE_SCREEN_LOCKED : 0);
        return ByteBuffer.allocate(PLAINTEXT_HEADER_BYTES + videoData.length)
                .put((byte) frameFlags)
                .put((byte) stateFlags)
                .putLong(presentationTimeUs)
                .put(videoData)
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
