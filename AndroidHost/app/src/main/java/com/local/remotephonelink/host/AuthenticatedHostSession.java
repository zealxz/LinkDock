package com.local.remotephonelink.host;

import org.json.JSONException;
import org.json.JSONObject;

import android.app.KeyguardManager;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.SecureRandom;
import java.util.Locale;
import java.util.UUID;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

final class AuthenticatedHostSession implements HostProtocolServer.SessionHandler {
    // Generous bound for an authenticated, encrypted session line. It must
    // comfortably hold the largest legal frame (a clipboard push after JSON
    // escaping, AES-GCM and base64 expansion); the Mac truncates clipboard
    // text against this same wire budget. Oversized text is then rejected by
    // setClipboardText with ack ok=false instead of killing the session here.
    private static final int MAX_LINE_CHARACTERS = 65_536;

    private final Context applicationContext;
    private final String phoneId;
    private final MacPairingStore pairingStore;

    AuthenticatedHostSession(
            Context context,
            String phoneId,
            MacPairingStore pairingStore
    ) {
        applicationContext = context.getApplicationContext();
        this.phoneId = phoneId;
        this.pairingStore = pairingStore;
    }

    @Override
    public void handle(
            String firstLine,
            BufferedReader reader,
            BufferedWriter writer,
            OutputStream rawOutput
    ) throws IOException {
        VideoStreamer videoStreamer = null;
        AudioStreamer audioStreamer = null;
        try {
            JSONObject hello = new JSONObject(firstLine);
            if (hello.getInt("version") != PairingProtocol.VERSION
                    || !"hello".equals(hello.getString("type"))) {
                return;
            }
            // Optional capability flag: a Mac 0.9.15+ requests raw binary
            // video frames. Older Macs omit it and keep the JSON path.
            boolean binaryVideo = hello.optBoolean("binaryVideo", false);
            // System-audio forwarding rides on the binary path and needs
            // AudioPlaybackCapture (Android 10+). Whether frames actually
            // flow additionally depends on the RECORD_AUDIO grant at capture
            // time; the capability only promises protocol support.
            boolean audioEnabled = binaryVideo
                    && hello.optBoolean("audio", false)
                    && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q;

            String macId = normalizedUuid(hello.getString("macID"));
            String clientNonce = hello.getString("clientNonce");
            byte[] nonceBytes = PairingProtocol.base64UrlDecode(clientNonce);
            byte[] suppliedProof = PairingProtocol.base64UrlDecode(
                    hello.getString("proof")
            );
            byte[] secret = pairingStore.secret(macId);
            if (secret == null
                    || nonceBytes.length != PairingProtocol.NONCE_BYTES
                    || suppliedProof.length != 32
                    || !PairingProtocol.hasValidAuthenticationCode(
                            suppliedProof,
                            HostSessionProtocol.helloCanonicalData(
                                    phoneId,
                                    macId,
                                    clientNonce
                            ),
                            secret
                    )) {
                return;
            }

            byte[] serverNonceBytes = new byte[PairingProtocol.NONCE_BYTES];
            new SecureRandom().nextBytes(serverNonceBytes);
            String serverNonce = PairingProtocol.base64UrlEncode(serverNonceBytes);
            byte[] welcomeProof = PairingProtocol.authenticationCode(
                    HostSessionProtocol.welcomeCanonicalData(
                            phoneId,
                            macId,
                            clientNonce,
                            serverNonce
                    ),
                    secret
            );
            JSONObject welcome = new JSONObject();
            welcome.put("type", "welcome");
            welcome.put("version", PairingProtocol.VERSION);
            welcome.put("phoneID", phoneId);
            welcome.put("serverNonce", serverNonce);
            welcome.put("proof", PairingProtocol.base64UrlEncode(welcomeProof));
            if (binaryVideo) {
                // Confirm the negotiated capability so the Mac knows video
                // frames will arrive as binary envelopes instead of JSON.
                welcome.put("binaryVideo", true);
            }
            if (audioEnabled) {
                welcome.put("audio", true);
            }
            writeLine(writer, welcome.toString());

            byte[] sessionKey = HostSessionProtocol.sessionKey(
                    secret,
                    phoneId,
                    macId,
                    clientNonce,
                    serverNonce
            );
            byte[] receiveKey = HostSessionProtocol.directionKey(
                    sessionKey,
                    HostSessionProtocol.CLIENT_TO_PHONE
            );
            byte[] sendKey = HostSessionProtocol.directionKey(
                    sessionKey,
                    HostSessionProtocol.PHONE_TO_CLIENT
            );

            String frameLine = readBoundedLine(reader);
            if (frameLine == null) {
                return;
            }
            JSONObject frame = new JSONObject(frameLine);
            if (!"frame".equals(frame.getString("type"))
                    || frame.getLong("counter") != 0) {
                return;
            }
            byte[] encrypted = PairingProtocol.base64UrlDecode(
                    frame.getString("ciphertext")
            );
            byte[] plaintext = HostSessionProtocol.decrypt(
                    encrypted,
                    receiveKey,
                    HostSessionProtocol.CLIENT_TO_PHONE,
                    0
            );
            JSONObject request = new JSONObject(new String(plaintext, StandardCharsets.UTF_8));
            if (!"ping".equals(request.getString("type"))) {
                return;
            }

            boolean commandsAvailable = RemoteControlAccessibilityService.isConnected();
            boolean gesturesAvailable = RemoteControlAccessibilityService.canPerformGestures();
            boolean screenSharingAvailable = ScreenCaptureService.isRunning();
            boolean screenLocked = isScreenLocked();
            JSONObject pong = new JSONObject();
            pong.put("type", "pong");
            pong.put("commands", commandsAvailable);
            pong.put("accessibility", commandsAvailable);
            pong.put("gestures", gesturesAvailable);
            pong.put("screenSharing", screenSharingAvailable);
            pong.put("screenLocked", screenLocked);
            byte[] response = HostSessionProtocol.encrypt(
                    pong.toString().getBytes(StandardCharsets.UTF_8),
                    sendKey,
                    HostSessionProtocol.PHONE_TO_CLIENT,
                    0
            );
            JSONObject responseFrame = new JSONObject();
            responseFrame.put("type", "frame");
            responseFrame.put("counter", 0);
            responseFrame.put("ciphertext", PairingProtocol.base64UrlEncode(response));
            writeLine(writer, responseFrame.toString());

            long receiveCounter = 1;
            SecureSender sender = new SecureSender(writer, rawOutput, sendKey, 1);
            // A paired Mac may need to guide first-run control setup before
            // either screen sharing or the accessibility service is active.
            // Permit exactly one authenticated setup request in that state;
            // normal interactive sessions keep their existing long-lived loop.
            boolean acceptsSingleSetupRequest = !commandsAvailable && !screenSharingAvailable;
            while (commandsAvailable || screenSharingAvailable || acceptsSingleSetupRequest) {
                String commandFrameLine = readBoundedLine(reader);
                if (commandFrameLine == null) {
                    return;
                }
                JSONObject commandFrame = new JSONObject(commandFrameLine);
                if (!"frame".equals(commandFrame.getString("type"))
                        || commandFrame.getLong("counter") != receiveCounter) {
                    return;
                }
                byte[] commandCiphertext = PairingProtocol.base64UrlDecode(
                        commandFrame.getString("ciphertext")
                );
                byte[] commandPlaintext = HostSessionProtocol.decrypt(
                        commandCiphertext,
                        receiveKey,
                        HostSessionProtocol.CLIENT_TO_PHONE,
                        receiveCounter
                );
                JSONObject command = new JSONObject(new String(
                        commandPlaintext,
                        StandardCharsets.UTF_8
                ));
                String commandType = command.getString("type");
                // Mac sends periodic keepalive frames to prove it is still
                // connected. These reset the socket read timeout but require
                // no response or acknowledgement.
                if ("keepalive".equals(commandType)) {
                    receiveCounter++;
                    continue;
                }
                if (!"command".equals(commandType)) {
                    return;
                }
                String commandId = normalizedUuid(command.getString("id"));
                String action = command.getString("action");
                boolean startVideoAfterAcknowledgement = false;
                boolean succeeded;
                if ("requestControlSettings".equals(action)) {
                    // This only creates a user-tappable system notification.
                    // Android still owns the actual accessibility confirmation.
                    succeeded = HostService.requestControlSettings(applicationContext);
                } else if ("requestScreenShare".equals(action)) {
                    // MediaProjection is never granted by the LAN request.
                    // The notification takes the phone owner to Android's
                    // system-owned capture confirmation instead.
                    succeeded = HostService.requestScreenShare(applicationContext);
                } else if ("startVideo".equals(action)) {
                    // Re-read the live capture state: the owner may have
                    // granted screen sharing after this session's handshake.
                    succeeded = ScreenCaptureService.isRunning();
                    startVideoAfterAcknowledgement = succeeded;
                } else if ("stopVideo".equals(action)) {
                    succeeded = true;
                } else if ("requestKeyFrame".equals(action)) {
                    ScreenCaptureService.requestKeyFrame();
                    succeeded = true;
                } else if ("setVideoBitrate".equals(action)) {
                    // The Mac's AIMD controller tunes the encoder bitrate to
                    // measured congestion. Bounds are enforced by the capture
                    // service; an out-of-range value is acknowledged as false.
                    succeeded = ScreenCaptureService.setVideoBitrate(
                            command.optInt("bps", 0)
                    );
                } else if ("setClipboard".equals(action)) {
                    // Explicit Mac-to-phone clipboard push over the already
                    // authenticated channel. Background clipboard *writes*
                    // are allowed; reads are not (Android 10+ restricts them
                    // to the default IME), so the reverse direction stays on
                    // the scrcpy/ADB compatibility path by design.
                    succeeded = setClipboardText(command.optString("text", ""));
                } else if ("launchApp".equals(action)) {
                    // Only resolve the package's ordinary exported launcher
                    // activity. Never accept an arbitrary component, URI,
                    // action or shell fragment from the remote peer.
                    succeeded = launchInstalledApp(command.optString("packageName", ""));
                } else {
                    // Evaluate accessibility live rather than using the
                    // handshake snapshot: the owner may enable the service
                    // mid-session, and video frames already advertise the
                    // fresh capability to the Mac on every frame.
                    succeeded = RemoteControlAccessibilityService.isConnected()
                            && performCommand(command);
                }

                JSONObject acknowledgement = new JSONObject();
                acknowledgement.put("type", "ack");
                acknowledgement.put("id", commandId);
                acknowledgement.put("ok", succeeded);
                sender.send(acknowledgement);

                if ("stopVideo".equals(action) && videoStreamer != null) {
                    videoStreamer.close();
                    videoStreamer = null;
                    if (audioStreamer != null) {
                        audioStreamer.close();
                        audioStreamer = null;
                    }
                } else if (startVideoAfterAcknowledgement) {
                    // A streamer that shut itself down (heartbeat/send
                    // failure) must not block a later startVideo: drop the
                    // dead reference so the stream can be rebuilt.
                    if (videoStreamer != null && videoStreamer.isClosed()) {
                        videoStreamer = null;
                    }
                    if (audioStreamer != null && audioStreamer.isClosed()) {
                        audioStreamer = null;
                    }
                    if (videoStreamer == null) {
                        videoStreamer = new VideoStreamer(sender, applicationContext, binaryVideo);
                        ScreenFrameHub.shared().addListener(videoStreamer);
                    }
                    if (audioEnabled && audioStreamer == null) {
                        audioStreamer = new AudioStreamer(sender);
                        AudioFrameHub.shared().addListener(audioStreamer);
                    }
                }
                receiveCounter++;

                if (acceptsSingleSetupRequest) {
                    return;
                }
            }
        } catch (GeneralSecurityException | JSONException | RuntimeException error) {
            // Authentication failures are intentionally silent so an
            // untrusted LAN client cannot enumerate paired Mac identities.
            // RuntimeException is included so a malformed frame can never
            // escape the pool thread and kill the whole process.
        } finally {
            if (videoStreamer != null) {
                videoStreamer.close();
            }
            if (audioStreamer != null) {
                audioStreamer.close();
            }
        }
    }

    private static boolean performCommand(JSONObject command) throws JSONException {
        String action = command.getString("action");
        switch (action) {
            case "back":
                return RemoteControlAccessibilityService.performBack();
            case "home":
                return RemoteControlAccessibilityService.performHome();
            case "recents":
                return RemoteControlAccessibilityService.performRecents();
            case "volumeDown":
                return RemoteControlAccessibilityService.adjustVolume(false);
            case "volumeUp":
                return RemoteControlAccessibilityService.adjustVolume(true);
            case "wake":
                return RemoteControlAccessibilityService.performWake();
            case "lock":
                return RemoteControlAccessibilityService.performLock();
            case "notifications":
                return RemoteControlAccessibilityService.performNotifications();
            case "tap":
                return RemoteControlAccessibilityService.tapNormalized(
                        command.getDouble("x"),
                        command.getDouble("y")
                );
            case "swipe":
                return RemoteControlAccessibilityService.swipeNormalized(
                        command.getDouble("x"),
                        command.getDouble("y"),
                        command.getDouble("endX"),
                        command.getDouble("endY"),
                        Math.max(1, Math.min(command.optLong("durationMs", 300), 10_000))
                );
            default:
                return false;
        }
    }

    private boolean isScreenLocked() {
        KeyguardManager keyguard = (KeyguardManager) applicationContext.getSystemService(
                Context.KEYGUARD_SERVICE
        );
        return keyguard != null && keyguard.isKeyguardLocked();
    }

    private boolean setClipboardText(String text) {
        if (text == null || text.isEmpty() || text.length() > 16_384) {
            return false;
        }
        ClipboardManager manager = (ClipboardManager) applicationContext.getSystemService(
                Context.CLIPBOARD_SERVICE
        );
        if (manager == null) {
            return false;
        }
        try {
            manager.setPrimaryClip(ClipData.newPlainText("LinkDock剪贴板", text));
            return true;
        } catch (RuntimeException error) {
            // Some vendor ROMs restrict background clipboard writes; report
            // an honest failure so the Mac can tell the owner.
            return false;
        }
    }

    private boolean launchInstalledApp(String packageName) {
        if (!isValidPackageName(packageName) || isScreenLocked()) {
            return false;
        }
        PackageManager manager = applicationContext.getPackageManager();
        if (manager == null) {
            return false;
        }
        try {
            Intent launchIntent = manager.getLaunchIntentForPackage(packageName);
            if (launchIntent == null) {
                return false;
            }
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            applicationContext.startActivity(launchIntent);
            return true;
        } catch (RuntimeException error) {
            return false;
        }
    }

    static boolean isValidPackageName(String value) {
        return value != null
                && value.length() <= 255
                && value.matches("^[A-Za-z][A-Za-z0-9_]*(?:\\.[A-Za-z][A-Za-z0-9_]*)+$");
    }

    private static void writeLine(BufferedWriter writer, String value) throws IOException {
        writer.write(value);
        writer.write('\n');
        writer.flush();
    }

    private static final class SecureSender {
        private final BufferedWriter writer;
        private final OutputStream rawOutput;
        private final byte[] sendKey;
        private long counter;

        SecureSender(
                BufferedWriter writer,
                OutputStream rawOutput,
                byte[] sendKey,
                long initialCounter
        ) {
            this.writer = writer;
            this.rawOutput = rawOutput;
            this.sendKey = sendKey.clone();
            counter = initialCounter;
        }

        synchronized void send(JSONObject payload)
                throws GeneralSecurityException, IOException, JSONException {
            byte[] encrypted = HostSessionProtocol.encrypt(
                    payload.toString().getBytes(StandardCharsets.UTF_8),
                    sendKey,
                    HostSessionProtocol.PHONE_TO_CLIENT,
                    counter
            );
            // Consume the counter before writing: a failed write followed by
            // a retry (heartbeat) must never encrypt different plaintext
            // under the same AES-GCM nonce. A skipped number just ends the
            // session on the Mac's strict continuity check, which is the
            // correct outcome for a broken connection.
            long usedCounter = counter;
            counter++;
            JSONObject frame = new JSONObject();
            frame.put("type", "frame");
            frame.put("counter", usedCounter);
            frame.put("ciphertext", PairingProtocol.base64UrlEncode(encrypted));
            writeLine(writer, frame.toString());
        }

        /**
         * Sends one video frame on the negotiated binary path: no base64,
         * no JSON, same AES-GCM keys and the same shared counter sequence.
         */
        synchronized void sendBinaryVideoFrame(
                boolean keyFrame,
                boolean codecConfig,
                boolean commands,
                boolean gestures,
                boolean screenLocked,
                long presentationTimeUs,
                byte[] videoData
        ) throws GeneralSecurityException, IOException {
            byte[] plaintext = BinaryVideoProtocol.encodePlaintext(
                    keyFrame,
                    codecConfig,
                    commands,
                    gestures,
                    screenLocked,
                    presentationTimeUs,
                    videoData
            );
            byte[] encrypted = HostSessionProtocol.encrypt(
                    plaintext,
                    sendKey,
                    HostSessionProtocol.PHONE_TO_CLIENT,
                    counter
            );
            // Consume the counter before writing (GCM nonce must never be
            // reused, even across a failed write).
            long usedCounter = counter;
            counter++;
            // Push any buffered JSON characters first so envelope bytes can
            // never interleave inside a partially written text line.
            writer.flush();
            rawOutput.write(BinaryVideoProtocol.envelope(usedCounter, encrypted));
            rawOutput.flush();
        }

        /**
         * Sends one audio frame on the binary path. Same keys, same shared
         * counter sequence — only the envelope marker differs from video.
         */
        synchronized void sendBinaryAudioFrame(
                boolean codecConfig,
                long presentationTimeUs,
                byte[] audioData
        ) throws GeneralSecurityException, IOException {
            byte[] plaintext = BinaryAudioProtocol.encodePlaintext(
                    codecConfig,
                    presentationTimeUs,
                    audioData
            );
            byte[] encrypted = HostSessionProtocol.encrypt(
                    plaintext,
                    sendKey,
                    HostSessionProtocol.PHONE_TO_CLIENT,
                    counter
            );
            // Consume the counter before writing (GCM nonce must never be
            // reused, even across a failed write).
            long usedCounter = counter;
            counter++;
            writer.flush();
            rawOutput.write(BinaryAudioProtocol.envelope(usedCounter, encrypted));
            rawOutput.flush();
        }
    }

    /**
     * Forwards encoded AAC frames from the capture pipeline to the Mac.
     * A small bounded queue drops frames under pressure — an AAC frame is
     * independently decodable, so a drop is a brief silence, never garbage.
     */
    private static final class AudioStreamer
            implements AudioFrameHub.Listener, AutoCloseable {
        private final SecureSender sender;
        private final ThreadPoolExecutor executor = new ThreadPoolExecutor(
                1,
                1,
                0,
                TimeUnit.MILLISECONDS,
                new ArrayBlockingQueue<>(8),
                new ThreadPoolExecutor.AbortPolicy()
        );
        private volatile boolean closed;

        AudioStreamer(SecureSender sender) {
            this.sender = sender;
        }

        @Override
        public void onAudioConfig(byte[] audioSpecificConfig) {
            submit(() -> sender.sendBinaryAudioFrame(true, 0, audioSpecificConfig));
        }

        @Override
        public void onAudioFrame(AudioFrameHub.AudioFrame frame) {
            submit(() -> sender.sendBinaryAudioFrame(
                    false,
                    frame.presentationTimeUs,
                    frame.data
            ));
        }

        private interface AudioSendOperation {
            void run() throws GeneralSecurityException, IOException;
        }

        boolean isClosed() {
            return closed;
        }

        private void submit(AudioSendOperation operation) {
            if (closed) {
                return;
            }
            try {
                executor.execute(() -> {
                    if (closed) {
                        return;
                    }
                    try {
                        operation.run();
                    } catch (GeneralSecurityException | IOException
                            | RuntimeException error) {
                        close();
                    }
                });
            } catch (RejectedExecutionException ignored) {
                // Queue full or closing: dropping one AAC frame is a brief
                // moment of silence, preferable to building latency.
            }
        }

        @Override
        public void close() {
            if (closed) {
                return;
            }
            closed = true;
            AudioFrameHub.shared().removeListener(this);
            executor.shutdownNow();
        }
    }

    private static final class VideoStreamer
            implements ScreenFrameHub.Listener, AutoCloseable {
        private final SecureSender sender;
        private final KeyguardManager keyguardManager;
        private final boolean binaryVideo;
        private final ThreadPoolExecutor executor = new ThreadPoolExecutor(
                1,
                1,
                0,
                TimeUnit.MILLISECONDS,
                new ArrayBlockingQueue<>(4),
                new ThreadPoolExecutor.AbortPolicy()
        );
        private final ScheduledExecutorService heartbeatScheduler =
                Executors.newSingleThreadScheduledExecutor();
        private ScheduledFuture<?> heartbeatFuture;
        private volatile boolean closed;
        private volatile ScreenFrameHub.VideoFormat latestFormat;
        private volatile ScreenFrameHub.VideoFormat lastSentFormat;
        private volatile int consecutiveHeartbeatFailures;
        private static final int MAX_HEARTBEAT_FAILURES = 3;

        boolean isClosed() {
            return closed;
        }

        VideoStreamer(SecureSender sender, Context context, boolean binaryVideo) {
            this.sender = sender;
            this.binaryVideo = binaryVideo;
            keyguardManager = (KeyguardManager) context.getSystemService(
                    Context.KEYGUARD_SERVICE
            );
            startHeartbeat();
        }

        private void startHeartbeat() {
            heartbeatFuture = heartbeatScheduler.scheduleAtFixedRate(() -> {
                if (closed) {
                    return;
                }
                try {
                    JSONObject heartbeat = new JSONObject();
                    heartbeat.put("type", "heartbeat");
                    heartbeat.put("ts", System.currentTimeMillis());
                    // Report live capture state so the Mac can distinguish a
                    // static screen (alive, no frames) from MediaProjection
                    // being revoked by the system (socket alive, video dead).
                    heartbeat.put("screenSharing", ScreenCaptureService.isRunning());
                    sender.send(heartbeat);
                    consecutiveHeartbeatFailures = 0;
                } catch (GeneralSecurityException | IOException | JSONException
                        | RuntimeException error) {
                    consecutiveHeartbeatFailures++;
                    if (consecutiveHeartbeatFailures >= MAX_HEARTBEAT_FAILURES) {
                        close();
                    }
                }
            }, 1500, 1500, TimeUnit.MILLISECONDS);
        }

        @Override
        public void onVideoFormat(ScreenFrameHub.VideoFormat format) {
            latestFormat = format;
            executor.getQueue().clear();
            queueFormatIfNeeded(format);
        }

        @Override
        public void onVideoFrame(ScreenFrameHub.VideoFrame frame) {
            final boolean commandsAvailable = RemoteControlAccessibilityService.isConnected();
            final boolean gesturesAvailable = RemoteControlAccessibilityService.canPerformGestures();
            final boolean screenLocked = keyguardManager != null
                    && keyguardManager.isKeyguardLocked();
            if (frame.keyFrame) {
                executor.getQueue().clear();
                ScreenFrameHub.VideoFormat format = latestFormat;
                queueFormatIfNeeded(format);
            }
            submit(() -> {
                if (binaryVideo) {
                    // Negotiated raw path: skips both base64 passes and the
                    // per-frame JSON round-trip entirely.
                    sender.sendBinaryVideoFrame(
                            frame.keyFrame,
                            frame.codecConfig,
                            commandsAvailable,
                            gesturesAvailable,
                            screenLocked,
                            frame.presentationTimeUs,
                            frame.data
                    );
                    return;
                }
                JSONObject payload = new JSONObject();
                payload.put("type", "videoFrame");
                payload.put("ptsUs", frame.presentationTimeUs);
                payload.put("key", frame.keyFrame);
                payload.put("config", frame.codecConfig);
                // These are state flags, never screen content. Sending them
                // with frames lets the Mac remove a stale lock overlay as soon
                // as the owner finishes an Android unlock, and lets control
                // become available immediately after the accessibility switch
                // is enabled on the phone.
                payload.put("commands", commandsAvailable);
                payload.put("gestures", gesturesAvailable);
                payload.put("screenLocked", screenLocked);
                payload.put("data", PairingProtocol.base64UrlEncode(frame.data));
                sender.send(payload);
            });
        }

        private void sendFormat(ScreenFrameHub.VideoFormat format)
                throws GeneralSecurityException, IOException, JSONException {
            JSONObject payload = new JSONObject();
            payload.put("type", "videoFormat");
            payload.put("width", format.width);
            payload.put("height", format.height);
            payload.put(
                    "csd0",
                    PairingProtocol.base64UrlEncode(format.codecSpecificData0)
            );
            payload.put(
                    "csd1",
                    PairingProtocol.base64UrlEncode(format.codecSpecificData1)
            );
            sender.send(payload);
        }

        private void queueFormatIfNeeded(ScreenFrameHub.VideoFormat format) {
            if (format == null || lastSentFormat == format) {
                return;
            }
            submit(() -> {
                sendFormat(format);
                lastSentFormat = format;
            });
        }

        private void submit(VideoSendOperation operation) {
            if (closed) {
                return;
            }
            try {
                executor.execute(() -> {
                    if (closed) {
                        return;
                    }
                    try {
                        operation.run();
                    } catch (GeneralSecurityException | IOException | JSONException
                            | RuntimeException error) {
                        close();
                    }
                });
            } catch (RejectedExecutionException ignored) {
                // The session is already closing.
            }
        }

        @Override
        public void close() {
            if (closed) {
                return;
            }
            closed = true;
            if (heartbeatFuture != null) {
                heartbeatFuture.cancel(false);
            }
            heartbeatScheduler.shutdownNow();
            ScreenFrameHub.shared().removeListener(this);
            executor.shutdownNow();
        }
    }

    @FunctionalInterface
    private interface VideoSendOperation {
        void run() throws GeneralSecurityException, IOException, JSONException;
    }

    private static String readBoundedLine(BufferedReader reader) throws IOException {
        StringBuilder result = new StringBuilder();
        while (result.length() < MAX_LINE_CHARACTERS) {
            int value = reader.read();
            if (value < 0) {
                return result.length() == 0 ? null : result.toString();
            }
            if (value == '\n') {
                return result.toString();
            }
            result.append((char) value);
        }
        throw new IOException("session frame too long");
    }

    private static String normalizedUuid(String value) {
        return UUID.fromString(value).toString().toLowerCase(Locale.ROOT);
    }
}
