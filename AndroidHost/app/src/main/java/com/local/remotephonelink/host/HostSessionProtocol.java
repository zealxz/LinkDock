package com.local.remotephonelink.host;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;

import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

final class HostSessionProtocol {
    static final String CLIENT_TO_PHONE = "c2p";
    static final String PHONE_TO_CLIENT = "p2c";
    private static final int GCM_TAG_BITS = 128;

    private HostSessionProtocol() {}

    static byte[] helloCanonicalData(
            String phoneId,
            String macId,
            String clientNonce
    ) {
        return ("RPL-HELLO-V1\n"
                + phoneId + "\n"
                + macId + "\n"
                + clientNonce).getBytes(StandardCharsets.UTF_8);
    }

    static byte[] welcomeCanonicalData(
            String phoneId,
            String macId,
            String clientNonce,
            String serverNonce
    ) {
        return ("RPL-WELCOME-V1\n"
                + phoneId + "\n"
                + macId + "\n"
                + clientNonce + "\n"
                + serverNonce).getBytes(StandardCharsets.UTF_8);
    }

    static byte[] sessionKey(
            byte[] pairingSecret,
            String phoneId,
            String macId,
            String clientNonce,
            String serverNonce
    ) throws GeneralSecurityException {
        byte[] context = ("RPL-SESSION-V1\n"
                + phoneId + "\n"
                + macId + "\n"
                + clientNonce + "\n"
                + serverNonce).getBytes(StandardCharsets.UTF_8);
        return PairingProtocol.authenticationCode(context, pairingSecret);
    }

    static byte[] directionKey(byte[] sessionKey, String direction)
            throws GeneralSecurityException {
        validateDirection(direction);
        return PairingProtocol.authenticationCode(
                ("RPL-DIRECTION-V1\n" + direction).getBytes(StandardCharsets.UTF_8),
                sessionKey
        );
    }

    static byte[] encrypt(
            byte[] plaintext,
            byte[] directionKey,
            String direction,
            long counter
    ) throws GeneralSecurityException {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(
                Cipher.ENCRYPT_MODE,
                new SecretKeySpec(directionKey, "AES"),
                new GCMParameterSpec(GCM_TAG_BITS, nonce(direction, counter))
        );
        cipher.updateAAD(additionalData(direction, counter));
        return cipher.doFinal(plaintext);
    }

    static byte[] decrypt(
            byte[] ciphertextAndTag,
            byte[] directionKey,
            String direction,
            long counter
    ) throws GeneralSecurityException {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(
                Cipher.DECRYPT_MODE,
                new SecretKeySpec(directionKey, "AES"),
                new GCMParameterSpec(GCM_TAG_BITS, nonce(direction, counter))
        );
        cipher.updateAAD(additionalData(direction, counter));
        return cipher.doFinal(ciphertextAndTag);
    }

    private static byte[] nonce(String direction, long counter) {
        validateCounter(counter);
        byte[] prefix = CLIENT_TO_PHONE.equals(direction)
                ? new byte[]{'C', '2', 'P', 1}
                : new byte[]{'P', '2', 'C', 1};
        return ByteBuffer.allocate(12)
                .put(prefix)
                .putLong(counter)
                .array();
    }

    private static byte[] additionalData(String direction, long counter) {
        validateCounter(counter);
        return ("RPL-FRAME-V1\n" + direction + "\n" + counter)
                .getBytes(StandardCharsets.UTF_8);
    }

    private static void validateDirection(String direction) {
        if (!CLIENT_TO_PHONE.equals(direction) && !PHONE_TO_CLIENT.equals(direction)) {
            throw new IllegalArgumentException("invalid frame direction");
        }
    }

    private static void validateCounter(long counter) {
        if (counter < 0) {
            throw new IllegalArgumentException("invalid frame counter");
        }
    }
}
