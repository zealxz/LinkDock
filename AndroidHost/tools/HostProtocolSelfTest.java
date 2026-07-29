package com.local.remotephonelink.host;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

public final class HostProtocolSelfTest {
    public static void main(String[] arguments) throws Exception {
        HostProtocolServer server = new HostProtocolServer("12ab34cd56ef");
        int port = server.start();
        String response;
        try (Socket socket = new Socket(InetAddress.getLoopbackAddress(), port);
             BufferedReader reader = new BufferedReader(new InputStreamReader(
                     socket.getInputStream(),
                     StandardCharsets.UTF_8
             ))) {
            response = reader.readLine();
        } finally {
            server.close();
        }

        require(response != null, "status response missing");
        require(response.contains("\"protocol\":1"), "protocol version missing");
        require(response.contains("\"state\":\"pairing-required\""), "unsafe state");
        require(response.contains("\"commands\":false"), "commands must remain disabled");
        require(!response.toLowerCase().contains("secret"), "response leaked a secret");
        require(
                HostNotificationIdentifiers.areDistinct(),
                "Host notifications must not replace one another"
        );

        HostProtocolServer pairedServer = new HostProtocolServer("12ab34cd56ef", true, null);
        int pairedPort = pairedServer.start();
        String pairedResponse;
        try (Socket socket = new Socket(InetAddress.getLoopbackAddress(), pairedPort);
             BufferedReader reader = new BufferedReader(new InputStreamReader(
                     socket.getInputStream(),
                     StandardCharsets.UTF_8
             ))) {
            pairedResponse = reader.readLine();
        } finally {
            pairedServer.close();
        }
        require(
                pairedResponse != null && pairedResponse.contains("\"state\":\"paired-ready\""),
                "paired status missing"
        );

        byte[] secret = new byte[32];
        for (int index = 0; index < secret.length; index++) {
            secret[index] = (byte) index;
        }
        String invitationId = "11111111-2222-3333-4444-555555555555";
        String phoneId = "a1b2c3d4e5f6";
        String nonce = "AAECAwQFBgcICQoLDA0ODw";
        String macId = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee";
        String requestCode = PairingProtocol.base64UrlEncode(
                PairingProtocol.authenticationCode(
                        PairingProtocol.requestCanonicalData(
                                invitationId,
                                phoneId,
                                nonce
                        ),
                        secret
                )
        );
        require(
                "R93oRaas3pq76yirnmatYe4EjlfSfWetV0XNs-ZwifY".equals(requestCode),
                "request HMAC differs from macOS"
        );
        String responseCode = PairingProtocol.base64UrlEncode(
                PairingProtocol.authenticationCode(
                        PairingProtocol.responseCanonicalData(
                                invitationId,
                                phoneId,
                                nonce,
                                macId
                        ),
                        secret
                )
        );
        require(
                "x-IF0lGOPRD_g0sq-34x8Z53zyoC5SxzVEJc_CzahEk".equals(responseCode),
                "response HMAC differs from macOS"
        );
        byte[] sample = new byte[64];
        for (int index = 0; index < sample.length; index++) {
            sample[index] = (byte) index;
        }
        require(
                Arrays.equals(
                        sample,
                        PairingProtocol.base64UrlDecode(
                                PairingProtocol.base64UrlEncode(sample)
                        )
                ),
                "base64url round trip"
        );
        boolean rejectedInvalidBase64 = false;
        try {
            PairingProtocol.base64UrlDecode("a=");
        } catch (IllegalArgumentException expected) {
            rejectedInvalidBase64 = true;
        }
        require(rejectedInvalidBase64, "invalid base64url accepted");

        String serverNonce = "EBESExQVFhcYGRobHB0eHw";
        byte[] sessionKey = HostSessionProtocol.sessionKey(
                secret,
                phoneId,
                macId,
                nonce,
                serverNonce
        );
        require(
                "vHbHeiu80ygVyBHCa4lYxJY0beohTzBVfFRujonSirs".equals(
                        PairingProtocol.base64UrlEncode(sessionKey)
                ),
                "session key differs from macOS"
        );
        byte[] c2pKey = HostSessionProtocol.directionKey(
                sessionKey,
                HostSessionProtocol.CLIENT_TO_PHONE
        );
        require(
                "DJeKfOJiVTFioUqOU4t78RkB0QyaMKvojho6jFL5OvQ".equals(
                        PairingProtocol.base64UrlEncode(c2pKey)
                ),
                "c2p key differs from macOS"
        );
        byte[] p2cKey = HostSessionProtocol.directionKey(
                sessionKey,
                HostSessionProtocol.PHONE_TO_CLIENT
        );
        require(
                "r-RQzO93LFgTuivT1LEScKFR20C3Y_o20V5nBYd9qm8".equals(
                        PairingProtocol.base64UrlEncode(p2cKey)
                ),
                "p2c key differs from macOS"
        );
        byte[] ping = "{\"type\":\"ping\"}".getBytes(StandardCharsets.UTF_8);
        byte[] encryptedPing = HostSessionProtocol.encrypt(
                ping,
                c2pKey,
                HostSessionProtocol.CLIENT_TO_PHONE,
                0
        );
        require(
                "0-g8qIjAlZvr27ANNLcB5PkYs6w9wXAe4Cop-dX7_w".equals(
                        PairingProtocol.base64UrlEncode(encryptedPing)
                ),
                "AES-GCM frame differs from macOS"
        );
        require(
                Arrays.equals(
                        ping,
                        HostSessionProtocol.decrypt(
                                encryptedPing,
                                c2pKey,
                                HostSessionProtocol.CLIENT_TO_PHONE,
                                0
                        )
                ),
                "AES-GCM frame decryption"
        );

        int[] formatCallbacks = {0};
        int[] frameCallbacks = {0};
        ScreenFrameHub.Listener listener = new ScreenFrameHub.Listener() {
            @Override
            public void onVideoFormat(ScreenFrameHub.VideoFormat format) {
                formatCallbacks[0]++;
            }

            @Override
            public void onVideoFrame(ScreenFrameHub.VideoFrame frame) {
                frameCallbacks[0]++;
            }
        };
        ScreenFrameHub.VideoFormat videoFormat = new ScreenFrameHub.VideoFormat(
                720,
                1280,
                new byte[]{1, 2},
                new byte[]{3, 4}
        );
        ScreenFrameHub.shared().publishFormat(videoFormat);
        ScreenFrameHub.shared().addListener(listener);
        require(formatCallbacks[0] == 1, "current video format not replayed to listener");
        ScreenFrameHub.shared().publishFrame(new ScreenFrameHub.VideoFrame(
                new byte[]{5, 6},
                100,
                true,
                false
        ));
        require(frameCallbacks[0] == 1, "video frame not delivered");
        ScreenFrameHub.shared().removeListener(listener);
        ScreenFrameHub.shared().publishFrame(new ScreenFrameHub.VideoFrame(
                new byte[]{7},
                200,
                false,
                false
        ));
        require(frameCallbacks[0] == 1, "removed video listener still active");
        ScreenFrameHub.shared().clear();

        // Binary video path: plaintext layout, envelope framing, and an
        // AES-GCM round trip with the shared counter sequence.
        byte[] videoPayload = {0x11, 0x22, 0x33};
        byte[] binaryPlaintext = BinaryVideoProtocol.encodePlaintext(
                true,
                false,
                true,
                false,
                true,
                0x0102030405060708L,
                videoPayload
        );
        require(binaryPlaintext.length == 13, "binary plaintext length");
        require(
                binaryPlaintext[0] == 0x01 && binaryPlaintext[1] == 0x05,
                "binary plaintext flags"
        );
        require(
                binaryPlaintext[2] == 0x01 && binaryPlaintext[9] == 0x08
                        && binaryPlaintext[10] == 0x11 && binaryPlaintext[12] == 0x33,
                "binary plaintext layout"
        );
        byte[] binaryCiphertext = HostSessionProtocol.encrypt(
                binaryPlaintext,
                p2cKey,
                HostSessionProtocol.PHONE_TO_CLIENT,
                7
        );
        byte[] envelope = BinaryVideoProtocol.envelope(7, binaryCiphertext);
        require(envelope[0] == BinaryVideoProtocol.FRAME_MARKER, "envelope marker");
        int declaredLength = ((envelope[1] & 0xff) << 24)
                | ((envelope[2] & 0xff) << 16)
                | ((envelope[3] & 0xff) << 8)
                | (envelope[4] & 0xff);
        require(
                declaredLength == 8 + binaryCiphertext.length
                        && envelope.length == 5 + declaredLength
                        && envelope[12] == 7,
                "envelope length and counter"
        );
        require(
                Arrays.equals(
                        binaryPlaintext,
                        HostSessionProtocol.decrypt(
                                Arrays.copyOfRange(envelope, 13, envelope.length),
                                p2cKey,
                                HostSessionProtocol.PHONE_TO_CLIENT,
                                7
                        )
                ),
                "binary frame round trip"
        );

        // UDP discovery fallback: probe matching, response payload, and a
        // real loopback round trip on an ephemeral port.
        require(
                UdpDiscoveryResponder.isProbe(
                        UdpDiscoveryResponder.PROBE,
                        0,
                        UdpDiscoveryResponder.PROBE.length
                ),
                "udp probe accepted"
        );
        byte[] probeWithNewline = "RPLDISC1\n".getBytes(StandardCharsets.UTF_8);
        require(
                UdpDiscoveryResponder.isProbe(probeWithNewline, 0, probeWithNewline.length),
                "udp probe with trailing newline accepted"
        );
        byte[] wrongProbe = "RPLDISC2".getBytes(StandardCharsets.UTF_8);
        require(
                !UdpDiscoveryResponder.isProbe(wrongProbe, 0, wrongProbe.length),
                "wrong udp probe rejected"
        );
        String udpResponse = new String(
                UdpDiscoveryResponder.buildResponse(
                        "a1b2c3d4e5f6",
                        "RemotePhone-Test-e5f6",
                        38_473,
                        true
                ),
                StandardCharsets.UTF_8
        );
        require(
                udpResponse.contains("\"proto\":1")
                        && udpResponse.contains("\"id\":\"a1b2c3d4e5f6\"")
                        && udpResponse.contains("\"port\":38473")
                        && udpResponse.contains("\"state\":\"paired-ready\"")
                        && !udpResponse.toLowerCase().contains("secret"),
                "udp response payload"
        );
        try (UdpDiscoveryResponder responder = new UdpDiscoveryResponder(
                "a1b2c3d4e5f6",
                "RemotePhone-Test-e5f6"
        )) {
            require(responder.start(38_473, false, 0), "udp responder bind");
            try (DatagramSocket client = new DatagramSocket()) {
                client.setSoTimeout(2_000);
                client.send(new DatagramPacket(
                        UdpDiscoveryResponder.PROBE,
                        UdpDiscoveryResponder.PROBE.length,
                        InetAddress.getLoopbackAddress(),
                        responder.localPort()
                ));
                byte[] responseBuffer = new byte[512];
                DatagramPacket reply = new DatagramPacket(
                        responseBuffer,
                        responseBuffer.length
                );
                client.receive(reply);
                String received = new String(
                        reply.getData(),
                        reply.getOffset(),
                        reply.getLength(),
                        StandardCharsets.UTF_8
                );
                require(
                        received.contains("\"state\":\"pairing-required\""),
                        "udp loopback round trip"
                );
            }
        }

        // Binary audio path: header layout, marker separation from video,
        // and an AES-GCM round trip on the shared counter sequence.
        byte[] audioPayload = {0x44, 0x55};
        byte[] audioPlaintext = BinaryAudioProtocol.encodePlaintext(
                true,
                0x0102030405060708L,
                audioPayload
        );
        require(
                audioPlaintext.length == 11
                        && audioPlaintext[0] == 0x01
                        && audioPlaintext[8] == 0x08
                        && audioPlaintext[9] == 0x44,
                "audio plaintext layout"
        );
        byte[] audioCiphertext = HostSessionProtocol.encrypt(
                audioPlaintext,
                p2cKey,
                HostSessionProtocol.PHONE_TO_CLIENT,
                9
        );
        byte[] audioEnvelope = BinaryAudioProtocol.envelope(9, audioCiphertext);
        require(
                audioEnvelope[0] == BinaryAudioProtocol.FRAME_MARKER
                        && audioEnvelope[0] != BinaryVideoProtocol.FRAME_MARKER
                        && audioEnvelope[12] == 9,
                "audio envelope marker and counter"
        );
        require(
                Arrays.equals(
                        audioPlaintext,
                        HostSessionProtocol.decrypt(
                                Arrays.copyOfRange(audioEnvelope, 13, audioEnvelope.length),
                                p2cKey,
                                HostSessionProtocol.PHONE_TO_CLIENT,
                                9
                        )
                ),
                "audio frame round trip"
        );

        System.out.println("Android Host 协议自检通过：34 项");
    }

    private static void require(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
