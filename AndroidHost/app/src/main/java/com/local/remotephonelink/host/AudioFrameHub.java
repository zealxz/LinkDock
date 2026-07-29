package com.local.remotephonelink.host;

import java.util.concurrent.CopyOnWriteArraySet;

/**
 * In-process bus between the audio capture pipeline and authenticated
 * sessions, mirroring {@link ScreenFrameHub} for video. The AAC codec
 * configuration (AudioSpecificConfig) is replayed to late subscribers so a
 * Mac joining mid-stream can initialise its decoder immediately.
 */
final class AudioFrameHub {
    interface Listener {
        void onAudioConfig(byte[] audioSpecificConfig);

        void onAudioFrame(AudioFrame frame);
    }

    static final class AudioFrame {
        final byte[] data;
        final long presentationTimeUs;

        AudioFrame(byte[] data, long presentationTimeUs) {
            this.data = data;
            this.presentationTimeUs = presentationTimeUs;
        }
    }

    private static final AudioFrameHub INSTANCE = new AudioFrameHub();

    static AudioFrameHub shared() {
        return INSTANCE;
    }

    private final CopyOnWriteArraySet<Listener> listeners = new CopyOnWriteArraySet<>();
    private byte[] currentConfig;

    private AudioFrameHub() {}

    synchronized void addListener(Listener listener) {
        listeners.add(listener);
        if (currentConfig != null) {
            listener.onAudioConfig(currentConfig);
        }
    }

    void removeListener(Listener listener) {
        listeners.remove(listener);
    }

    synchronized void publishConfig(byte[] audioSpecificConfig) {
        currentConfig = audioSpecificConfig;
        for (Listener listener : listeners) {
            listener.onAudioConfig(audioSpecificConfig);
        }
    }

    synchronized void publishFrame(AudioFrame frame) {
        for (Listener listener : listeners) {
            listener.onAudioFrame(frame);
        }
    }

    synchronized void clear() {
        currentConfig = null;
    }
}
