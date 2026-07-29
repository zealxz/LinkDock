package com.local.remotephonelink.host;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.BufferedWriter;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStreamWriter;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.SecureRandom;
import java.util.Locale;

final class PairingClient {
    private static final int TIMEOUT_MILLISECONDS = 5_000;
    private static final int MAX_RESPONSE_BYTES = 16_384;

    void pair(
            PairingInvitation invitation,
            String phoneId,
            String phoneName
    ) throws IOException, GeneralSecurityException {
        byte[] nonceBytes = new byte[PairingProtocol.NONCE_BYTES];
        new SecureRandom().nextBytes(nonceBytes);
        String nonce = PairingProtocol.base64UrlEncode(nonceBytes);
        byte[] requestCode = PairingProtocol.authenticationCode(
                PairingProtocol.requestCanonicalData(
                        invitation.invitationId,
                        phoneId,
                        nonce
                ),
                invitation.secret
        );

        JSONObject request = new JSONObject();
        try {
            request.put("version", PairingProtocol.VERSION);
            request.put("invitationID", invitation.invitationId);
            request.put("phoneID", phoneId.toLowerCase(Locale.ROOT));
            request.put("phoneName", safePhoneName(phoneName));
            request.put("nonce", nonce);
            request.put("proof", PairingProtocol.base64UrlEncode(requestCode));
        } catch (JSONException error) {
            throw new IOException("无法创建配对请求", error);
        }

        String responseLine;
        try (Socket socket = new Socket()) {
            socket.connect(
                    new InetSocketAddress(invitation.host, invitation.port),
                    TIMEOUT_MILLISECONDS
            );
            socket.setSoTimeout(TIMEOUT_MILLISECONDS);
            BufferedWriter writer = new BufferedWriter(new OutputStreamWriter(
                    socket.getOutputStream(),
                    StandardCharsets.UTF_8
            ));
            writer.write(request.toString());
            writer.write('\n');
            writer.flush();
            responseLine = readBoundedLine(socket.getInputStream());
        }

        try {
            JSONObject response = new JSONObject(responseLine);
            int version = response.getInt("version");
            String status = response.getString("status");
            String responseMacId = response.getString("macID").toLowerCase(Locale.ROOT);
            byte[] suppliedCode = PairingProtocol.base64UrlDecode(
                    response.getString("proof")
            );
            byte[] canonical = PairingProtocol.responseCanonicalData(
                    invitation.invitationId,
                    phoneId.toLowerCase(Locale.ROOT),
                    nonce,
                    invitation.macId
            );
            if (version != PairingProtocol.VERSION
                    || !"paired".equals(status)
                    || !invitation.macId.equals(responseMacId)
                    || suppliedCode.length != 32
                    || !PairingProtocol.hasValidAuthenticationCode(
                            suppliedCode,
                            canonical,
                            invitation.secret
                    )) {
                throw new GeneralSecurityException("Mac 的配对确认无法通过认证");
            }
        } catch (JSONException | IllegalArgumentException error) {
            throw new GeneralSecurityException("Mac 返回了无效的配对确认", error);
        }
    }

    private static String readBoundedLine(InputStream input) throws IOException {
        byte[] buffer = new byte[MAX_RESPONSE_BYTES];
        int count = 0;
        while (count < buffer.length) {
            int value = input.read();
            if (value < 0) {
                throw new IOException("Mac 提前关闭了配对连接");
            }
            if (value == '\n') {
                return new String(buffer, 0, count, StandardCharsets.UTF_8);
            }
            buffer[count++] = (byte) value;
        }
        throw new IOException("Mac 返回的配对确认过长");
    }

    private static String safePhoneName(String value) {
        String name = value == null ? "Android 手机" : value.trim();
        if (name.isEmpty()) {
            name = "Android 手机";
        }
        return name.substring(0, Math.min(name.length(), 64));
    }
}
