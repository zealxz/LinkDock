package com.local.remotephonelink.host;

import android.net.Uri;

import java.util.Locale;
import java.util.UUID;

final class PairingInvitation {
    final String invitationId;
    final String macId;
    final String macName;
    final String host;
    final int port;
    final byte[] secret;
    final long expiresAtSeconds;

    private PairingInvitation(
            String invitationId,
            String macId,
            String macName,
            String host,
            int port,
            byte[] secret,
            long expiresAtSeconds
    ) {
        this.invitationId = invitationId;
        this.macId = macId;
        this.macName = macName;
        this.host = host;
        this.port = port;
        this.secret = secret.clone();
        this.expiresAtSeconds = expiresAtSeconds;
    }

    static PairingInvitation parse(Uri uri, long nowSeconds) {
        if (uri == null
                || !"remotephonelink".equalsIgnoreCase(uri.getScheme())
                || !"pair".equalsIgnoreCase(uri.getHost())
                || !"1".equals(uri.getQueryParameter("v"))) {
            throw new IllegalArgumentException("这不是有效的LinkDock二维码");
        }

        String invitationId = normalizedUuid(uri.getQueryParameter("invite"));
        String macId = normalizedUuid(uri.getQueryParameter("mac"));
        String macName = trimmed(uri.getQueryParameter("name"));
        String host = trimmed(uri.getQueryParameter("host"));
        String portValue = uri.getQueryParameter("port");
        String secretValue = uri.getQueryParameter("secret");
        String expiresValue = uri.getQueryParameter("expires");

        if (macName.isEmpty() || macName.length() > 64 || !isPrivateIpv4(host)) {
            throw new IllegalArgumentException("二维码中的 Mac 或局域网地址无效");
        }

        final int port;
        final long expiresAt;
        final byte[] secret;
        try {
            port = Integer.parseInt(portValue);
            expiresAt = Long.parseLong(expiresValue);
            secret = PairingProtocol.base64UrlDecode(secretValue);
        } catch (RuntimeException error) {
            throw new IllegalArgumentException("二维码内容不完整", error);
        }
        if (port < 1 || port > 65_535 || secret.length != PairingProtocol.SECRET_BYTES) {
            throw new IllegalArgumentException("二维码中的安全参数无效");
        }
        if (expiresAt <= nowSeconds || expiresAt > nowSeconds + 10 * 60) {
            throw new IllegalArgumentException("二维码已过期，请在 Mac 上重新生成");
        }

        return new PairingInvitation(
                invitationId,
                macId,
                macName,
                host,
                port,
                secret,
                expiresAt
        );
    }

    private static String normalizedUuid(String value) {
        try {
            return UUID.fromString(value).toString().toLowerCase(Locale.ROOT);
        } catch (RuntimeException error) {
            throw new IllegalArgumentException("二维码中的设备身份无效", error);
        }
    }

    private static String trimmed(String value) {
        return value == null ? "" : value.trim();
    }

    private static boolean isPrivateIpv4(String value) {
        String[] pieces = value.split("\\.", -1);
        if (pieces.length != 4) {
            return false;
        }
        int[] octets = new int[4];
        for (int index = 0; index < pieces.length; index++) {
            if (pieces[index].isEmpty() || pieces[index].length() > 3) {
                return false;
            }
            try {
                octets[index] = Integer.parseInt(pieces[index]);
            } catch (NumberFormatException error) {
                return false;
            }
            if (octets[index] < 0 || octets[index] > 255) {
                return false;
            }
        }
        return octets[0] == 10
                || (octets[0] == 192 && octets[1] == 168)
                || (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31);
    }
}
