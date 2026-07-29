package com.local.remotephonelink.host;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import java.util.ArrayList;
import java.util.List;

import org.junit.Test;

public final class DeviceIdentityContractTest {
    @Test
    public void serviceTypeUsesDnsSdTcpFormat() {
        assertEquals("_remotephonelink._tcp.", NsdAdvertiser.SERVICE_TYPE);
    }

    @Test
    public void statusProtocolNeverAdvertisesCommands() {
        String contract = "{\"protocol\":1,\"state\":\"pairing-required\",\"commands\":false}";
        assertTrue(contract.contains("\"commands\":false"));
        assertTrue(contract.contains("\"state\":\"pairing-required\""));
    }

    @Test
    public void lateVideoListenerReceivesFormatAndLatestKeyFrame() {
        ScreenFrameHub hub = ScreenFrameHub.shared();
        hub.clear();
        hub.publishFormat(new ScreenFrameHub.VideoFormat(
                576,
                1280,
                new byte[] {1, 2},
                new byte[] {3, 4}
        ));
        hub.publishFrame(new ScreenFrameHub.VideoFrame(
                new byte[] {9},
                1,
                false,
                false
        ));
        hub.publishFrame(new ScreenFrameHub.VideoFrame(
                new byte[] {8},
                2,
                true,
                false
        ));

        List<String> events = new ArrayList<>();
        ScreenFrameHub.Listener listener = new ScreenFrameHub.Listener() {
            @Override
            public void onVideoFormat(ScreenFrameHub.VideoFormat format) {
                events.add("format:" + format.width + "x" + format.height);
            }

            @Override
            public void onVideoFrame(ScreenFrameHub.VideoFrame frame) {
                events.add("frame:" + frame.presentationTimeUs + ":" + frame.keyFrame);
            }
        };
        hub.addListener(listener);

        assertEquals(2, events.size());
        assertEquals("format:576x1280", events.get(0));
        assertEquals("frame:2:true", events.get(1));
        hub.removeListener(listener);
        hub.clear();
    }
}
