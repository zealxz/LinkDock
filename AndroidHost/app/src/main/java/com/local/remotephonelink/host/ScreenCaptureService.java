package com.local.remotephonelink.host;

import android.Manifest;
import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.graphics.PixelFormat;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioPlaybackCaptureConfiguration;
import android.media.AudioRecord;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaFormat;
import android.media.projection.MediaProjection;
import android.media.projection.MediaProjectionManager;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.DisplayMetrics;
import android.view.Display;
import android.view.Surface;
import android.view.WindowManager;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import android.os.Bundle;

public final class ScreenCaptureService extends Service {
    static final String ACTION_START = "com.local.remotephonelink.host.CAPTURE_START";
    static final String ACTION_STOP = "com.local.remotephonelink.host.CAPTURE_STOP";
    static final String ACTION_STATUS_CHANGED =
            "com.local.remotephonelink.host.CAPTURE_STATUS_CHANGED";
    static final String ACTION_PROJECTION_LOST =
            "com.local.remotephonelink.host.PROJECTION_LOST";
    static final String EXTRA_RESULT_CODE = "projection_result_code";
    static final String EXTRA_RESULT_DATA = "projection_result_data";

    private static final String NOTIFICATION_CHANNEL = "screen_capture";
    private static final int MAX_EDGE = 1280;
    private static final int BIT_RATE = 4_000_000;
    private static final int FRAME_RATE = 30;
    private static volatile boolean serviceRunning;
    private static volatile ScreenCaptureService instance;

    private final ExecutorService drainExecutor = Executors.newSingleThreadExecutor();
    private final ExecutorService audioExecutor = Executors.newSingleThreadExecutor();
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private MediaProjection projection;
    private MediaCodec encoder;
    private VirtualDisplay virtualDisplay;
    private Surface inputSurface;
    private AudioRecord audioRecord;
    private MediaCodec audioEncoder;
    private volatile boolean audioCapturing;
    private DisplayManager.DisplayListener displayListener;
    private volatile boolean resizeRequested;
    private volatile int captureWidth;
    private volatile int captureHeight;
    private volatile boolean draining;
    private boolean stopping;

    static boolean isRunning() {
        return serviceRunning;
    }

    /**
     * Requests the running encoder to produce an immediate IDR (sync) frame.
     * Called from the authenticated session when the Mac needs to resync after
     * packet loss or a display layer decode failure.
     */
    static void requestKeyFrame() {
        ScreenCaptureService running = instance;
        if (running == null) {
            return;
        }
        MediaCodec encoder = running.encoder;
        if (encoder == null) {
            return;
        }
        Bundle params = new Bundle();
        params.putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0);
        try {
            encoder.setParameters(params);
        } catch (IllegalStateException ignored) {
            // Encoder may have been stopped concurrently.
        }
    }

    /**
     * Adjusts the running encoder's target bitrate without a rebuild. Driven
     * by the Mac's congestion feedback (AIMD): it lowers the rate when frame
     * transit latency grows and slowly raises it again once the link is
     * healthy. Bounds keep a malformed command from producing an unusable
     * stream.
     */
    static boolean setVideoBitrate(int bitsPerSecond) {
        ScreenCaptureService running = instance;
        if (running == null) {
            return false;
        }
        MediaCodec encoder = running.encoder;
        if (encoder == null) {
            return false;
        }
        if (bitsPerSecond < 200_000 || bitsPerSecond > 20_000_000) {
            return false;
        }
        Bundle params = new Bundle();
        params.putInt(MediaCodec.PARAMETER_KEY_VIDEO_BITRATE, bitsPerSecond);
        try {
            encoder.setParameters(params);
            return true;
        } catch (IllegalStateException ignored) {
            return false;
        }
    }

    static void stop(Context context) {
        context.startService(new Intent(context, ScreenCaptureService.class)
                .setAction(ACTION_STOP));
    }

    @Override
    public void onCreate() {
        super.onCreate();
        createNotificationChannel();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent == null ? null : intent.getAction();
        if (ACTION_STOP.equals(action)) {
            stopSelf();
            return START_NOT_STICKY;
        }
        if (!ACTION_START.equals(action) || serviceRunning) {
            return serviceRunning ? START_STICKY : START_NOT_STICKY;
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                    HostNotificationIdentifiers.ACTIVE_SCREEN_SHARE,
                    buildNotification(),
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            );
        } else {
            startForeground(HostNotificationIdentifiers.ACTIVE_SCREEN_SHARE, buildNotification());
        }

        int resultCode = intent.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED);
        Intent resultData = projectionResultData(intent);
        if (resultCode != Activity.RESULT_OK || resultData == null) {
            stopSelf();
            return START_NOT_STICKY;
        }

        try {
            startCapture(resultCode, resultData);
            serviceRunning = true;
            instance = this;
            sendStatusChanged();
            return START_STICKY;
        } catch (IOException | RuntimeException error) {
            stopSelf();
            return START_NOT_STICKY;
        }
    }

    @Override
    public void onDestroy() {
        stopCapture();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @SuppressWarnings("deprecation")
    private Intent projectionResultData(Intent intent) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return intent.getParcelableExtra(EXTRA_RESULT_DATA, Intent.class);
        }
        return intent.getParcelableExtra(EXTRA_RESULT_DATA);
    }

    @SuppressWarnings("deprecation")
    private void startCapture(int resultCode, Intent resultData) throws IOException {
        MediaProjectionManager manager = (MediaProjectionManager) getSystemService(
                Context.MEDIA_PROJECTION_SERVICE
        );
        projection = manager.getMediaProjection(resultCode, resultData);
        if (projection == null) {
            throw new IOException("MediaProjection unavailable");
        }
        projection.registerCallback(new MediaProjection.Callback() {
            @Override
            public void onStop() {
                mainHandler.post(() -> {
                    // Notify HostService that MediaProjection was revoked so it
                    // can inform the Mac to prompt re-authorization.
                    sendBroadcast(new Intent(ACTION_PROJECTION_LOST)
                            .setPackage(getPackageName()));
                    stopSelf();
                });
            }
        }, mainHandler);

        DisplayMetrics metrics = currentDisplayMetrics();
        int sourceWidth = metrics.widthPixels;
        int sourceHeight = metrics.heightPixels;
        double scale = Math.min(1.0, (double) MAX_EDGE / Math.max(sourceWidth, sourceHeight));
        int width = even((int) Math.round(sourceWidth * scale));
        int height = even((int) Math.round(sourceHeight * scale));
        captureWidth = width;
        captureHeight = height;

        MediaFormat format = buildEncoderFormat(width, height);

        encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
        encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
        inputSurface = encoder.createInputSurface();
        encoder.start();
        virtualDisplay = projection.createVirtualDisplay(
                "RemotePhoneLinkCapture",
                width,
                height,
                metrics.densityDpi,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                inputSurface,
                null,
                mainHandler
        );
        draining = true;
        registerDisplayListener();
        startAudioCapture();
        drainExecutor.execute(() -> {
            try {
                drainEncoder();
            } catch (RuntimeException error) {
                // An unexpected codec/system failure must never escape the
                // drain thread and kill the process. Stop the capture service
                // so the Mac sees a clean session end instead of a crash.
                mainHandler.post(this::stopSelf);
            }
        });
    }

    /**
     * Watches the physical display for rotation or resolution changes.
     * DisplayListener is reliable inside a Service process, unlike
     * onConfigurationChanged which depends on an Activity lifecycle. The
     * actual rebuild happens on the drain thread; the projection and the
     * VirtualDisplay are kept alive so Android 14+ does not force the owner
     * through a fresh capture-consent dialog.
     */
    private void registerDisplayListener() {
        DisplayManager displayManager = (DisplayManager) getSystemService(
                Context.DISPLAY_SERVICE
        );
        if (displayManager == null) {
            return;
        }
        displayListener = new DisplayManager.DisplayListener() {
            @Override
            public void onDisplayAdded(int displayId) {}

            @Override
            public void onDisplayRemoved(int displayId) {}

            @Override
            public void onDisplayChanged(int displayId) {
                if (displayId != Display.DEFAULT_DISPLAY) {
                    return;
                }
                DisplayMetrics metrics = currentDisplayMetrics();
                double scale = Math.min(
                        1.0,
                        (double) MAX_EDGE / Math.max(metrics.widthPixels, metrics.heightPixels)
                );
                int width = even((int) Math.round(metrics.widthPixels * scale));
                int height = even((int) Math.round(metrics.heightPixels * scale));
                if (width != captureWidth || height != captureHeight) {
                    resizeRequested = true;
                }
            }
        };
        displayManager.registerDisplayListener(displayListener, mainHandler);
    }

    private void unregisterDisplayListener() {
        if (displayListener == null) {
            return;
        }
        DisplayManager displayManager = (DisplayManager) getSystemService(
                Context.DISPLAY_SERVICE
        );
        if (displayManager != null) {
            displayManager.unregisterDisplayListener(displayListener);
        }
        displayListener = null;
    }

    @SuppressWarnings("deprecation")
    private DisplayMetrics currentDisplayMetrics() {
        DisplayMetrics metrics = new DisplayMetrics();
        WindowManager windowManager = (WindowManager) getSystemService(WINDOW_SERVICE);
        windowManager.getDefaultDisplay().getRealMetrics(metrics);
        return metrics;
    }

    private void drainEncoder() {
        MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        int consecutiveEmptyFrames = 0;
        while (draining && !Thread.currentThread().isInterrupted()) {
            if (resizeRequested) {
                // The phone rotated or changed resolution. Rebuild the encoder
                // at the new size on this thread; the first frame after a
                // restart is an IDR with fresh SPS/PPS, so the Mac re-syncs
                // without any manual recovery.
                resizeRequested = false;
                if (!tryRebuildEncoder()) {
                    mainHandler.post(this::stopSelf);
                    return;
                }
                consecutiveEmptyFrames = 0;
                continue;
            }
            MediaCodec localEncoder = encoder;
            if (localEncoder == null) {
                return;
            }
            int index;
            try {
                index = localEncoder.dequeueOutputBuffer(info, 10_000);
            } catch (IllegalStateException error) {
                // Encoder entered an error state. Attempt one rebuild before
                // giving up entirely so a transient MediaCodec hiccup does not
                // permanently kill the capture session.
                if (tryRebuildEncoder()) {
                    consecutiveEmptyFrames = 0;
                    continue;
                }
                mainHandler.post(this::stopSelf);
                return;
            }
            if (index == MediaCodec.INFO_TRY_AGAIN_LATER) {
                continue;
            }
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                publishFormat(localEncoder.getOutputFormat());
                continue;
            }
            if (index < 0) {
                continue;
            }

            ByteBuffer buffer = localEncoder.getOutputBuffer(index);
            if (buffer != null && info.size > 0) {
                consecutiveEmptyFrames = 0;
                buffer.position(info.offset);
                buffer.limit(info.offset + info.size);
                byte[] data = new byte[info.size];
                buffer.get(data);
                ScreenFrameHub.shared().publishFrame(new ScreenFrameHub.VideoFrame(
                        data,
                        info.presentationTimeUs,
                        (info.flags & MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0,
                        (info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                ));
            } else {
                // Count frames with no data. If the encoder keeps producing
                // empty output for ~3 seconds, attempt a rebuild.
                consecutiveEmptyFrames++;
                if (consecutiveEmptyFrames >= 90) {
                    consecutiveEmptyFrames = 0;
                    if (!tryRebuildEncoder()) {
                        mainHandler.post(this::stopSelf);
                        return;
                    }
                    continue;
                }
            }
            localEncoder.releaseOutputBuffer(index, false);
            if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                return;
            }
        }
    }

    private void publishFormat(MediaFormat format) {
        ByteBuffer first = format.getByteBuffer("csd-0");
        ByteBuffer second = format.getByteBuffer("csd-1");
        if (first == null) {
            return;
        }
        ScreenFrameHub.shared().publishFormat(new ScreenFrameHub.VideoFormat(
                format.getInteger(MediaFormat.KEY_WIDTH),
                format.getInteger(MediaFormat.KEY_HEIGHT),
                bytes(first),
                second == null ? new byte[0] : bytes(second)
        ));
    }

    /**
     * Attempts to rebuild the H.264 encoder after an error without losing the
     * VirtualDisplay or MediaProjection. Returns true if the rebuild succeeded
     * and the drain loop should continue.
     */
    private boolean tryRebuildEncoder() {
        if (inputSurface == null || virtualDisplay == null) {
            return false;
        }
        try {
            if (encoder != null) {
                try {
                    encoder.stop();
                } catch (IllegalStateException ignored) {}
                encoder.release();
                encoder = null;
            }
            DisplayMetrics metrics = currentDisplayMetrics();
            int sourceWidth = metrics.widthPixels;
            int sourceHeight = metrics.heightPixels;
            double scale = Math.min(1.0, (double) MAX_EDGE / Math.max(sourceWidth, sourceHeight));
            int width = even((int) Math.round(sourceWidth * scale));
            int height = even((int) Math.round(sourceHeight * scale));

            MediaFormat format = buildEncoderFormat(width, height);

            encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
            encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
            // Reuse the projection and VirtualDisplay (Android 14+ requires a
            // fresh user consent for every new createVirtualDisplay call).
            // Attach the new surface before releasing the old one so the
            // display never briefly renders into a released surface, and
            // resize the display so a rotated screen is no longer squeezed.
            Surface previousSurface = inputSurface;
            inputSurface = encoder.createInputSurface();
            virtualDisplay.resize(width, height, metrics.densityDpi);
            virtualDisplay.setSurface(inputSurface);
            if (previousSurface != null) {
                previousSurface.release();
            }
            encoder.start();
            captureWidth = width;
            captureHeight = height;
            return true;
        } catch (IOException | RuntimeException error) {
            return false;
        }
    }

    /**
     * Single source of truth for the H.264 encoder configuration, shared by
     * initial capture and post-error rebuilds.
     *
     * Low-latency tuning: KEY_PRIORITY 0 tells the codec this is a realtime
     * stream and KEY_LATENCY 1 caps internal buffering at one frame; both
     * are optional hints that unsupporting encoders safely ignore. The
     * 2-second IDR interval is kept intentionally: ScreenFrameHub replays
     * the latest key frame to newly subscribing Macs, so intra-refresh
     * (which nearly eliminates IDRs) would break instant first paint.
     */
    private static MediaFormat buildEncoderFormat(int width, int height) {
        MediaFormat format = MediaFormat.createVideoFormat(
                MediaFormat.MIMETYPE_VIDEO_AVC, width, height
        );
        format.setInteger(
                MediaFormat.KEY_COLOR_FORMAT,
                MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface
        );
        format.setInteger(MediaFormat.KEY_BIT_RATE, BIT_RATE);
        format.setInteger(MediaFormat.KEY_FRAME_RATE, FRAME_RATE);
        format.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            format.setInteger(
                    MediaFormat.KEY_BITRATE_MODE,
                    MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CBR
            );
            format.setInteger(MediaFormat.KEY_PRIORITY, 0);
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            format.setInteger(MediaFormat.KEY_LATENCY, 1);
        }
        return format;
    }

    /**
     * Starts system-audio capture (AudioPlaybackCapture) feeding an AAC-LC
     * encoder. Strictly best-effort: it requires Android 10+ and a granted
     * RECORD_AUDIO permission, and silently stays off otherwise — video
     * capture never depends on it. Apps that opt out of playback capture
     * (DRM, some players) simply produce silence, which Android enforces.
     */
    private void startAudioCapture() {
        startAudioCaptureLocked();
    }

    /**
     * Re-attempts audio capture after a late RECORD_AUDIO grant. The first
     * screen-share session may have started while the permission dialog was
     * still open; this lets sound join the running session without forcing
     * the owner to restart screen sharing.
     */
    static void refreshAudioCapture() {
        ScreenCaptureService running = instance;
        if (running != null) {
            running.mainHandler.post(running::startAudioCaptureIfIdle);
        }
    }

    private synchronized void startAudioCaptureIfIdle() {
        if (!audioCapturing && !stopping) {
            startAudioCaptureLocked();
        }
    }

    private synchronized void startAudioCaptureLocked() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || projection == null) {
            return;
        }
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO)
                != PackageManager.PERMISSION_GRANTED) {
            return;
        }
        try {
            AudioPlaybackCaptureConfiguration configuration =
                    new AudioPlaybackCaptureConfiguration.Builder(projection)
                            .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                            .addMatchingUsage(AudioAttributes.USAGE_GAME)
                            .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                            .build();
            AudioFormat format = new AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(BinaryAudioProtocol.SAMPLE_RATE)
                    .setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
                    .build();
            int minimumBuffer = AudioRecord.getMinBufferSize(
                    BinaryAudioProtocol.SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_STEREO,
                    AudioFormat.ENCODING_PCM_16BIT
            );
            audioRecord = new AudioRecord.Builder()
                    .setAudioPlaybackCaptureConfig(configuration)
                    .setAudioFormat(format)
                    .setBufferSizeInBytes(Math.max(minimumBuffer, 48_000))
                    .build();

            MediaFormat aac = MediaFormat.createAudioFormat(
                    MediaFormat.MIMETYPE_AUDIO_AAC,
                    BinaryAudioProtocol.SAMPLE_RATE,
                    BinaryAudioProtocol.CHANNEL_COUNT
            );
            aac.setInteger(
                    MediaFormat.KEY_AAC_PROFILE,
                    MediaCodecInfo.CodecProfileLevel.AACObjectLC
            );
            aac.setInteger(MediaFormat.KEY_BIT_RATE, BinaryAudioProtocol.BIT_RATE);
            aac.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16_384);
            audioEncoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC);
            audioEncoder.configure(aac, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
            audioEncoder.start();
            audioRecord.startRecording();
            audioCapturing = true;
            audioExecutor.execute(() -> {
                try {
                    audioLoop();
                } catch (RuntimeException error) {
                    // Audio must never take down the capture process; the
                    // stream just falls back to silent video.
                } finally {
                    // Every exit path (dead recorder, dead encoder, normal
                    // shutdown) releases resources exactly once; the method
                    // is synchronized and idempotent.
                    stopAudioCapture();
                }
            });
        } catch (IOException | RuntimeException error) {
            stopAudioCapture();
        }
    }

    private void audioLoop() {
        AudioRecord localRecord = audioRecord;
        MediaCodec localEncoder = audioEncoder;
        if (localRecord == null || localEncoder == null) {
            return;
        }
        byte[] pcm = new byte[4_096];
        MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        long totalPcmFrames = 0;
        int bytesPerFrame = 2 * BinaryAudioProtocol.CHANNEL_COUNT;
        while (audioCapturing && !Thread.currentThread().isInterrupted()) {
            int read = localRecord.read(pcm, 0, pcm.length);
            if (read <= 0) {
                if (read == AudioRecord.ERROR_INVALID_OPERATION
                        || read == AudioRecord.ERROR_DEAD_OBJECT) {
                    return;
                }
                continue;
            }
            // Derive the timestamp from consumed PCM frames so it advances
            // with media time exactly like the video PTS does.
            long ptsUs = totalPcmFrames * 1_000_000L / BinaryAudioProtocol.SAMPLE_RATE;
            totalPcmFrames += read / bytesPerFrame;
            try {
                int inputIndex = localEncoder.dequeueInputBuffer(10_000);
                if (inputIndex >= 0) {
                    ByteBuffer input = localEncoder.getInputBuffer(inputIndex);
                    if (input != null) {
                        input.clear();
                        input.put(pcm, 0, read);
                        localEncoder.queueInputBuffer(inputIndex, 0, read, ptsUs, 0);
                    }
                }
                int outputIndex;
                while ((outputIndex = localEncoder.dequeueOutputBuffer(info, 0)) >= 0) {
                    ByteBuffer output = localEncoder.getOutputBuffer(outputIndex);
                    if (output != null && info.size > 0) {
                        output.position(info.offset);
                        output.limit(info.offset + info.size);
                        byte[] data = new byte[info.size];
                        output.get(data);
                        if ((info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
                            AudioFrameHub.shared().publishConfig(data);
                        } else {
                            AudioFrameHub.shared().publishFrame(
                                    new AudioFrameHub.AudioFrame(data, info.presentationTimeUs)
                            );
                        }
                    }
                    localEncoder.releaseOutputBuffer(outputIndex, false);
                }
            } catch (IllegalStateException error) {
                // Encoder died; audio is best-effort, end quietly.
                return;
            }
        }
    }

    /**
     * Synchronized because it can race between the audio thread (loop exit),
     * the main thread (capture teardown), and a failed start. Idempotent.
     */
    private synchronized void stopAudioCapture() {
        audioCapturing = false;
        if (audioRecord != null) {
            try {
                audioRecord.stop();
            } catch (IllegalStateException ignored) {
                // Recorder may never have started.
            }
            audioRecord.release();
            audioRecord = null;
        }
        if (audioEncoder != null) {
            try {
                audioEncoder.stop();
            } catch (IllegalStateException ignored) {
                // Encoder may already be stopped.
            }
            audioEncoder.release();
            audioEncoder = null;
        }
        AudioFrameHub.shared().clear();
    }

    private void stopCapture() {
        if (stopping) {
            return;
        }
        stopping = true;
        draining = false;
        audioCapturing = false;
        unregisterDisplayListener();
        drainExecutor.shutdownNow();
        audioExecutor.shutdownNow();
        try {
            drainExecutor.awaitTermination(500, TimeUnit.MILLISECONDS);
            audioExecutor.awaitTermination(300, TimeUnit.MILLISECONDS);
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
        }
        stopAudioCapture();
        if (virtualDisplay != null) {
            virtualDisplay.release();
            virtualDisplay = null;
        }
        if (inputSurface != null) {
            inputSurface.release();
            inputSurface = null;
        }
        if (encoder != null) {
            try {
                encoder.stop();
            } catch (IllegalStateException ignored) {
                // Encoder may already have been stopped by MediaProjection.
            }
            encoder.release();
            encoder = null;
        }
        if (projection != null) {
            projection.stop();
            projection = null;
        }
        ScreenFrameHub.shared().clear();
        serviceRunning = false;
        instance = null;
        stopForeground(STOP_FOREGROUND_REMOVE);
        sendStatusChanged();
    }

    private Notification buildNotification() {
        Intent openIntent = new Intent(this, MainActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent openPendingIntent = PendingIntent.getActivity(
                this,
                2,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE
        );
        Intent stopIntent = new Intent(this, ScreenCaptureService.class)
                .setAction(ACTION_STOP);
        PendingIntent stopPendingIntent = PendingIntent.getService(
                this,
                3,
                stopIntent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE
        );
        Notification.Builder builder = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(this, NOTIFICATION_CHANNEL)
                : new Notification.Builder(this);
        return builder
                .setSmallIcon(android.R.drawable.ic_menu_view)
                .setContentTitle(getString(R.string.capture_notification_title))
                .setContentText(getString(R.string.capture_notification_text))
                .setContentIntent(openPendingIntent)
                .setOngoing(true)
                .setCategory(Notification.CATEGORY_SERVICE)
                .addAction(new Notification.Action.Builder(
                        null,
                        getString(R.string.notification_stop),
                        stopPendingIntent
                ).build())
                .build();
    }

    private void createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return;
        }
        NotificationChannel channel = new NotificationChannel(
                NOTIFICATION_CHANNEL,
                getString(R.string.capture_notification_channel_name),
                NotificationManager.IMPORTANCE_LOW
        );
        channel.setDescription(getString(R.string.capture_notification_text));
        getSystemService(NotificationManager.class).createNotificationChannel(channel);
    }

    private void sendStatusChanged() {
        sendBroadcast(new Intent(ACTION_STATUS_CHANGED).setPackage(getPackageName()));
    }

    private static int even(int value) {
        int safe = Math.max(2, value);
        return safe % 2 == 0 ? safe : safe - 1;
    }

    private static byte[] bytes(ByteBuffer source) {
        ByteBuffer copy = source.duplicate();
        byte[] data = new byte[copy.remaining()];
        copy.get(data);
        return data;
    }
}
