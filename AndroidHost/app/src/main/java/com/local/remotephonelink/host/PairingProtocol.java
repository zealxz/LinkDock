package com.local.remotephonelink.host;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

final class PairingProtocol {
    static final int VERSION = 1;
    static final int SECRET_BYTES = 32;
    static final int NONCE_BYTES = 16;

    private static final char[] BASE64_URL =
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
                    .toCharArray();

    private PairingProtocol() {}

    static byte[] requestCanonicalData(
            String invitationId,
            String phoneId,
            String nonce
    ) {
        return ("RPL-PAIR-REQUEST-V1\n"
                + invitationId + "\n"
                + phoneId + "\n"
                + nonce).getBytes(StandardCharsets.UTF_8);
    }

    static byte[] responseCanonicalData(
            String invitationId,
            String phoneId,
            String nonce,
            String macId
    ) {
        return ("RPL-PAIR-RESPONSE-V1\n"
                + invitationId + "\n"
                + phoneId + "\n"
                + nonce + "\n"
                + macId).getBytes(StandardCharsets.UTF_8);
    }

    static byte[] authenticationCode(byte[] data, byte[] secret)
            throws GeneralSecurityException {
        Mac hmac = Mac.getInstance("HmacSHA256");
        hmac.init(new SecretKeySpec(secret, "HmacSHA256"));
        return hmac.doFinal(data);
    }

    static boolean hasValidAuthenticationCode(
            byte[] suppliedCode,
            byte[] data,
            byte[] secret
    ) throws GeneralSecurityException {
        return MessageDigest.isEqual(
                suppliedCode,
                authenticationCode(data, secret)
        );
    }

    static String base64UrlEncode(byte[] data) {
        StringBuilder output = new StringBuilder((data.length * 4 + 2) / 3);
        for (int index = 0; index < data.length; index += 3) {
            int remaining = data.length - index;
            int value = (data[index] & 0xff) << 16;
            if (remaining > 1) {
                value |= (data[index + 1] & 0xff) << 8;
            }
            if (remaining > 2) {
                value |= data[index + 2] & 0xff;
            }
            output.append(BASE64_URL[(value >>> 18) & 0x3f]);
            output.append(BASE64_URL[(value >>> 12) & 0x3f]);
            if (remaining > 1) {
                output.append(BASE64_URL[(value >>> 6) & 0x3f]);
            }
            if (remaining > 2) {
                output.append(BASE64_URL[value & 0x3f]);
            }
        }
        return output.toString();
    }

    static byte[] base64UrlDecode(String encoded) {
        if (encoded == null || encoded.length() % 4 == 1) {
            throw new IllegalArgumentException("invalid base64url length");
        }
        ByteArrayOutputStream output = new ByteArrayOutputStream(encoded.length() * 3 / 4);
        int buffer = 0;
        int bits = 0;
        for (int index = 0; index < encoded.length(); index++) {
            int value = base64UrlValue(encoded.charAt(index));
            if (value < 0) {
                throw new IllegalArgumentException("invalid base64url character");
            }
            buffer = (buffer << 6) | value;
            bits += 6;
            if (bits >= 8) {
                bits -= 8;
                output.write((buffer >>> bits) & 0xff);
                buffer &= bits == 0 ? 0 : (1 << bits) - 1;
            }
        }
        if (bits > 0 && buffer != 0) {
            throw new IllegalArgumentException("non-zero base64url padding bits");
        }
        return output.toByteArray();
    }

    private static int base64UrlValue(char character) {
        if (character >= 'A' && character <= 'Z') {
            return character - 'A';
        }
        if (character >= 'a' && character <= 'z') {
            return character - 'a' + 26;
        }
        if (character >= '0' && character <= '9') {
            return character - '0' + 52;
        }
        if (character == '-') {
            return 62;
        }
        return character == '_' ? 63 : -1;
    }
}
