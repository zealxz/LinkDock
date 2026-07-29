package com.local.remotephonelink.host;

import android.content.Context;
import android.content.SharedPreferences;
import android.util.Base64;

import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.util.Locale;
import java.util.UUID;

final class DeviceIdentity {
    static final String PREFERENCES = "remote_phone_host";
    static final String KEY_AUTO_START = "auto_start";
    static final String KEY_HOST_RUNNING = "host_running";
    static final String KEY_THEME_MODE = "theme_mode";

    static final String THEME_SYSTEM = "system";
    static final String THEME_LIGHT = "light";
    static final String THEME_DARK = "dark";

    private static final String KEY_DEVICE_ID = "device_id";
    private static final String KEY_DEVICE_SECRET_ENCRYPTED = "device_secret_encrypted_v1";
    // 0.1 development builds stored this value directly. It is read once for
    // migration, encrypted with Android Keystore, and then removed.
    private static final String KEY_DEVICE_SECRET = "device_secret";

    private final SharedPreferences preferences;
    private final String deviceId;
    private final byte[] deviceSecret;

    private DeviceIdentity(
            SharedPreferences preferences,
            String deviceId,
            byte[] deviceSecret
    ) {
        this.preferences = preferences;
        this.deviceId = deviceId;
        this.deviceSecret = deviceSecret;
    }

    static DeviceIdentity load(Context context) {
        SharedPreferences preferences = context.getSharedPreferences(
                PREFERENCES,
                Context.MODE_PRIVATE
        );

        String storedDeviceId = preferences.getString(KEY_DEVICE_ID, null);
        String deviceId = storedDeviceId != null
                ? storedDeviceId
                : UUID.randomUUID().toString();

        try {
            SecretVault vault = new SecretVault();
            String encrypted = preferences.getString(KEY_DEVICE_SECRET_ENCRYPTED, null);
            if (storedDeviceId != null && encrypted != null) {
                // Steady state: nothing needs rewriting. Skipping the write
                // keeps a transient storage failure from ever reaching the
                // identity-rotation path below.
                byte[] secret = vault.decrypt(encrypted);
                if (secret.length != 32) {
                    throw new GeneralSecurityException("invalid device identity secret");
                }
                return new DeviceIdentity(preferences, storedDeviceId, secret);
            }
            byte[] secret = loadOrCreateSecret(preferences, vault);
            persistEncryptedIdentity(preferences, vault, deviceId, secret);
            return new DeviceIdentity(preferences, deviceId, secret);
        } catch (GeneralSecurityException | IllegalArgumentException error) {
            // Only a genuine Keystore invalidation (lock-screen reset or
            // device restore) or a corrupt encrypted blob reaches here: the
            // stored secret can no longer be decrypted, so old pairings
            // cannot be authenticated anyway.
            // Rotate identity and remove only the unusable records. A failed
            // SharedPreferences commit deliberately does NOT take this path
            // (see StorageWriteException) because wiping the Keystore master
            // key over a recoverable write error would destroy every Mac
            // pairing for no reason.
            try {
                SecretVault.reset();
                MacPairingStore.clearAll(preferences);
                SecretVault vault = new SecretVault();
                byte[] secret = randomSecret();
                String replacementId = UUID.randomUUID().toString();
                persistEncryptedIdentity(preferences, vault, replacementId, secret);
                return new DeviceIdentity(preferences, replacementId, secret);
            } catch (GeneralSecurityException recoveryError) {
                throw new IllegalStateException(
                        "Android Keystore 无法保存设备身份",
                        recoveryError
                );
            }
        }
    }

    private static byte[] loadOrCreateSecret(
            SharedPreferences preferences,
            SecretVault vault
    ) throws GeneralSecurityException {
        String encrypted = preferences.getString(KEY_DEVICE_SECRET_ENCRYPTED, null);
        if (encrypted != null) {
            byte[] decrypted = vault.decrypt(encrypted);
            if (decrypted.length != 32) {
                throw new GeneralSecurityException("invalid device identity secret");
            }
            return decrypted;
        }

        String legacy = preferences.getString(KEY_DEVICE_SECRET, null);
        if (legacy != null) {
            try {
                byte[] decoded = Base64.decode(legacy, Base64.NO_WRAP);
                if (decoded.length == 32) {
                    return decoded;
                }
            } catch (IllegalArgumentException ignored) {
                // A corrupt 0.1-era plaintext value is unrecoverable; mint a
                // fresh secret instead of treating it as Keystore loss.
            }
        }
        return randomSecret();
    }

    private static byte[] randomSecret() {
        byte[] secret = new byte[32];
        new SecureRandom().nextBytes(secret);
        return secret;
    }

    private static void persistEncryptedIdentity(
            SharedPreferences preferences,
            SecretVault vault,
            String deviceId,
            byte[] secret
    ) throws GeneralSecurityException {
        boolean saved = preferences.edit()
                .putString(KEY_DEVICE_ID, deviceId)
                .putString(KEY_DEVICE_SECRET_ENCRYPTED, vault.encrypt(secret))
                .remove(KEY_DEVICE_SECRET)
                .commit();
        if (!saved) {
            // Deliberately NOT a GeneralSecurityException: a failed commit is
            // a recoverable storage problem and must never trigger the
            // identity-rotation path that clears all Mac pairings.
            throw new StorageWriteException("无法写入设备身份存储，请重试");
        }
    }

    /** A recoverable SharedPreferences write failure; never rotates identity. */
    static final class StorageWriteException extends IllegalStateException {
        private static final long serialVersionUID = 1L;

        StorageWriteException(String message) {
            super(message);
        }
    }

    String publicId() {
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            digest.update(deviceSecret);
            byte[] result = digest.digest(deviceId.getBytes(StandardCharsets.UTF_8));
            StringBuilder value = new StringBuilder();
            for (int index = 0; index < 6; index++) {
                value.append(String.format(Locale.ROOT, "%02x", result[index]));
            }
            return value.toString();
        } catch (NoSuchAlgorithmException error) {
            throw new IllegalStateException("SHA-256 unavailable", error);
        }
    }

    boolean isAutoStartEnabled() {
        return preferences.getBoolean(KEY_AUTO_START, false);
    }

    void setAutoStartEnabled(boolean enabled) {
        preferences.edit().putBoolean(KEY_AUTO_START, enabled).apply();
    }

    boolean isHostRunning() {
        return preferences.getBoolean(KEY_HOST_RUNNING, false);
    }

    void setHostRunning(boolean running) {
        preferences.edit().putBoolean(KEY_HOST_RUNNING, running).apply();
    }

    /** Reads the persisted theme mode without constructing a full identity. */
    static String themeMode(android.content.Context context) {
        return context.getSharedPreferences(PREFERENCES, android.content.Context.MODE_PRIVATE)
                .getString(KEY_THEME_MODE, THEME_SYSTEM);
    }

    static void setThemeMode(android.content.Context context, String mode) {
        context.getSharedPreferences(PREFERENCES, android.content.Context.MODE_PRIVATE)
                .edit().putString(KEY_THEME_MODE, mode).apply();
    }
}
