package com.local.remotephonelink.host;

import android.content.Context;
import android.content.SharedPreferences;

import java.security.GeneralSecurityException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

final class MacPairingStore {
    private static final String KEY_MAC_IDS = "paired_mac_ids_v1";
    private static final String PREFIX_NAME = "paired_mac_name.";
    private static final String PREFIX_SECRET = "paired_mac_secret.";
    private static final String PREFIX_DATE = "paired_mac_date.";

    static final class Record {
        final String id;
        final String name;
        final long pairedAt;

        Record(String id, String name, long pairedAt) {
            this.id = id;
            this.name = name;
            this.pairedAt = pairedAt;
        }
    }

    private final SharedPreferences preferences;
    private final SecretVault vault;

    MacPairingStore(Context context) throws GeneralSecurityException {
        preferences = context.getSharedPreferences(
                DeviceIdentity.PREFERENCES,
                Context.MODE_PRIVATE
        );
        vault = new SecretVault();
    }

    void save(PairingInvitation invitation, long nowMillis)
            throws GeneralSecurityException {
        String id = invitation.macId.toLowerCase(Locale.ROOT);
        Set<String> ids = new HashSet<>(
                preferences.getStringSet(KEY_MAC_IDS, Collections.emptySet())
        );
        ids.add(id);
        boolean saved = preferences.edit()
                .putStringSet(KEY_MAC_IDS, ids)
                .putString(PREFIX_NAME + id, invitation.macName)
                .putString(PREFIX_SECRET + id, vault.encrypt(invitation.secret))
                .putLong(PREFIX_DATE + id, nowMillis)
                .commit();
        if (!saved) {
            throw new GeneralSecurityException("无法保存手机端配对凭据");
        }
    }

    byte[] secret(String macId) throws GeneralSecurityException {
        String encrypted = preferences.getString(
                PREFIX_SECRET + macId.toLowerCase(Locale.ROOT),
                null
        );
        return encrypted == null ? null : vault.decrypt(encrypted);
    }

    List<Record> records() {
        Set<String> ids = preferences.getStringSet(KEY_MAC_IDS, Collections.emptySet());
        List<Record> records = new ArrayList<>();
        for (String id : ids) {
            records.add(new Record(
                    id,
                    preferences.getString(PREFIX_NAME + id, "Mac"),
                    preferences.getLong(PREFIX_DATE + id, 0)
            ));
        }
        records.sort((left, right) -> Long.compare(right.pairedAt, left.pairedAt));
        return records;
    }

    int count() {
        return preferences.getStringSet(KEY_MAC_IDS, Collections.emptySet()).size();
    }

    void remove(String macId) {
        String normalized = macId.toLowerCase(Locale.ROOT);
        Set<String> ids = new HashSet<>(
                preferences.getStringSet(KEY_MAC_IDS, Collections.emptySet())
        );
        ids.remove(normalized);
        preferences.edit()
                .putStringSet(KEY_MAC_IDS, ids)
                .remove(PREFIX_NAME + normalized)
                .remove(PREFIX_SECRET + normalized)
                .remove(PREFIX_DATE + normalized)
                .apply();
    }

    static void clearAll(SharedPreferences preferences) {
        Set<String> ids = new HashSet<>(
                preferences.getStringSet(KEY_MAC_IDS, Collections.emptySet())
        );
        SharedPreferences.Editor editor = preferences.edit().remove(KEY_MAC_IDS);
        for (String id : ids) {
            editor.remove(PREFIX_NAME + id)
                    .remove(PREFIX_SECRET + id)
                    .remove(PREFIX_DATE + id);
        }
        editor.commit();
    }
}
