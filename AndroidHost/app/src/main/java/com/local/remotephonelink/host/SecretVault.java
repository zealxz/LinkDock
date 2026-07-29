package com.local.remotephonelink.host;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;

import java.nio.ByteBuffer;
import java.io.IOException;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.security.cert.CertificateException;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

final class SecretVault {
    private static final String KEYSTORE = "AndroidKeyStore";
    private static final String KEY_ALIAS = "remote_phone_link_local_secrets_v1";
    private static final int GCM_TAG_BITS = 128;

    private final KeyStore keyStore;

    SecretVault() throws GeneralSecurityException {
        try {
            keyStore = KeyStore.getInstance(KEYSTORE);
            keyStore.load(null);
        } catch (IOException | CertificateException error) {
            throw new GeneralSecurityException("unable to load Android Keystore", error);
        }
    }

    String encrypt(byte[] plaintext) throws GeneralSecurityException {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key());
        byte[] iv = cipher.getIV();
        byte[] ciphertext = cipher.doFinal(plaintext);
        ByteBuffer envelope = ByteBuffer.allocate(1 + iv.length + ciphertext.length);
        envelope.put((byte) iv.length);
        envelope.put(iv);
        envelope.put(ciphertext);
        return PairingProtocol.base64UrlEncode(envelope.array());
    }

    byte[] decrypt(String encodedEnvelope) throws GeneralSecurityException {
        final byte[] envelope;
        try {
            envelope = PairingProtocol.base64UrlDecode(encodedEnvelope);
        } catch (IllegalArgumentException error) {
            throw new GeneralSecurityException("invalid encrypted secret", error);
        }
        if (envelope.length < 1 + 12 + 16) {
            throw new GeneralSecurityException("encrypted secret is too short");
        }
        ByteBuffer input = ByteBuffer.wrap(envelope);
        int ivLength = input.get() & 0xff;
        if (ivLength < 12 || ivLength > 16 || input.remaining() <= ivLength + 15) {
            throw new GeneralSecurityException("invalid encrypted secret IV");
        }
        byte[] iv = new byte[ivLength];
        input.get(iv);
        byte[] ciphertext = new byte[input.remaining()];
        input.get(ciphertext);

        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key(), new GCMParameterSpec(GCM_TAG_BITS, iv));
        return cipher.doFinal(ciphertext);
    }

    static void reset() throws GeneralSecurityException {
        try {
            KeyStore store = KeyStore.getInstance(KEYSTORE);
            store.load(null);
            store.deleteEntry(KEY_ALIAS);
        } catch (IOException | CertificateException error) {
            throw new GeneralSecurityException("unable to reset Android Keystore", error);
        }
    }

    private synchronized SecretKey key() throws GeneralSecurityException {
        java.security.Key existing = keyStore.getKey(KEY_ALIAS, null);
        if (existing instanceof SecretKey) {
            return (SecretKey) existing;
        }

        KeyGenerator generator = KeyGenerator.getInstance(
                KeyProperties.KEY_ALGORITHM_AES,
                KEYSTORE
        );
        generator.init(new KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT
        ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true)
                .setKeySize(256)
                .build());
        return generator.generateKey();
    }
}
