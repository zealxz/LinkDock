package com.local.remotephonelink.host;

import android.content.Context;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;

import java.util.Locale;

final class NsdAdvertiser {
    static final String SERVICE_TYPE = "_remotephonelink._tcp.";
    private static final int MAX_REGISTRATION_RETRIES = 5;
    private static final long RETRY_DELAY_MS = 3_000;

    private final NsdManager nsdManager;
    private final WifiManager.MulticastLock multicastLock;
    private final Handler retryHandler = new Handler(Looper.getMainLooper());
    private NsdManager.RegistrationListener registrationListener;
    private int pendingPort;
    private String pendingPublicId;
    private boolean pendingPaired;
    private int retryCount;

    NsdAdvertiser(Context context) {
        nsdManager = (NsdManager) context.getSystemService(Context.NSD_SERVICE);
        WifiManager wifiManager = (WifiManager) context.getApplicationContext()
                .getSystemService(Context.WIFI_SERVICE);
        multicastLock = wifiManager.createMulticastLock("remote-phone-host-mdns");
        multicastLock.setReferenceCounted(false);
    }

    synchronized void start(int port, String publicId, boolean paired) {
        stop();
        multicastLock.acquire();
        pendingPort = port;
        pendingPublicId = publicId;
        pendingPaired = paired;
        retryCount = 0;
        registerService();
    }

    private void registerService() {
        NsdServiceInfo serviceInfo = new NsdServiceInfo();
        serviceInfo.setServiceName(serviceName(pendingPublicId));
        serviceInfo.setServiceType(SERVICE_TYPE);
        serviceInfo.setPort(pendingPort);
        serviceInfo.setAttribute("proto", "1");
        serviceInfo.setAttribute("id", pendingPublicId);
        serviceInfo.setAttribute("state", pendingPaired ? "paired-ready" : "pairing-required");
        serviceInfo.setAttribute("commands", "false");

        registrationListener = new NsdManager.RegistrationListener() {
            @Override
            public void onRegistrationFailed(NsdServiceInfo serviceInfo, int errorCode) {
                registrationListener = null;
                retryCount++;
                if (retryCount <= MAX_REGISTRATION_RETRIES) {
                    // WiFi may not be fully ready yet; retry after a brief delay.
                    retryHandler.postDelayed(() -> {
                        if (multicastLock.isHeld()) {
                            registerService();
                        }
                    }, RETRY_DELAY_MS);
                } else {
                    releaseMulticastLock();
                }
            }

            @Override
            public void onUnregistrationFailed(NsdServiceInfo serviceInfo, int errorCode) {}

            @Override
            public void onServiceRegistered(NsdServiceInfo serviceInfo) {
                retryCount = 0;
            }

            @Override
            public void onServiceUnregistered(NsdServiceInfo serviceInfo) {
                releaseMulticastLock();
            }
        };
        nsdManager.registerService(
                serviceInfo,
                NsdManager.PROTOCOL_DNS_SD,
                registrationListener
        );
    }

    synchronized void stop() {
        retryHandler.removeCallbacksAndMessages(null);
        if (registrationListener != null) {
            try {
                nsdManager.unregisterService(registrationListener);
            } catch (IllegalArgumentException ignored) {
                releaseMulticastLock();
            }
            registrationListener = null;
        } else {
            releaseMulticastLock();
        }
    }

    private String serviceName(String publicId) {
        return advertisedServiceName(publicId);
    }

    /** Shared with the UDP fallback responder so both paths advertise the
     *  same service name and quick mDNS re-resolution keeps working. */
    static String advertisedServiceName(String publicId) {
        String model = Build.MODEL == null ? "Android" : Build.MODEL;
        String safeModel = model.replaceAll("[^\\p{L}\\p{N}_-]", "-");
        return String.format(
                Locale.ROOT,
                "RemotePhone-%s-%s",
                safeModel,
                publicId.substring(Math.max(0, publicId.length() - 6))
        );
    }

    private void releaseMulticastLock() {
        if (multicastLock.isHeld()) {
            multicastLock.release();
        }
    }
}
