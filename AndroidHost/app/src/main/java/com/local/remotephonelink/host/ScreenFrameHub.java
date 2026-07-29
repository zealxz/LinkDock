package com.local.remotephonelink.host;

import java.util.concurrent.CopyOnWriteArraySet;

final class ScreenFrameHub {
    interface Listener {
        void onVideoFormat(VideoFormat format);
        void onVideoFrame(VideoFrame frame);
    }

    static final class VideoFormat {
        final int width;
        final int height;
        final byte[] codecSpecificData0;
        final byte[] codecSpecificData1;

        VideoFormat(int width, int height, byte[] csd0, byte[] csd1) {
            this.width = width;
            this.height = height;
            codecSpecificData0 = csd0.clone();
            codecSpecificData1 = csd1.clone();
        }
    }

    static final class VideoFrame {
        final byte[] data;
        final long presentationTimeUs;
        final boolean keyFrame;
        final boolean codecConfig;

        VideoFrame(byte[] data, long presentationTimeUs, boolean keyFrame, boolean codecConfig) {
            this.data = data.clone();
            this.presentationTimeUs = presentationTimeUs;
            this.keyFrame = keyFrame;
            this.codecConfig = codecConfig;
        }
    }

    private static final ScreenFrameHub INSTANCE = new ScreenFrameHub();

    static ScreenFrameHub shared() {
        return INSTANCE;
    }

    private final CopyOnWriteArraySet<Listener> listeners = new CopyOnWriteArraySet<>();
    private VideoFormat currentFormat;
    private VideoFrame latestKeyFrame;

    private ScreenFrameHub() {}

    synchronized void addListener(Listener listener) {
        listeners.add(listener);
        if (currentFormat != null) {
            listener.onVideoFormat(currentFormat);
        }
        // A client can subscribe while the phone image is static. Replay a
        // complete decodable frame so it does not wait up to the next IDR
        // interval merely to paint its first frame.
        if (latestKeyFrame != null) {
            listener.onVideoFrame(latestKeyFrame);
        }
    }

    void removeListener(Listener listener) {
        listeners.remove(listener);
    }

    synchronized void publishFormat(VideoFormat format) {
        currentFormat = format;
        latestKeyFrame = null;
        for (Listener listener : listeners) {
            listener.onVideoFormat(format);
        }
    }

    synchronized void publishFrame(VideoFrame frame) {
        if (frame.keyFrame && !frame.codecConfig) {
            latestKeyFrame = frame;
        }
        for (Listener listener : listeners) {
            listener.onVideoFrame(frame);
        }
    }

    synchronized void clear() {
        currentFormat = null;
        latestKeyFrame = null;
    }
}
