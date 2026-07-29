package com.local.remotephonelink.host;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.os.Handler;
import android.os.Looper;

import java.util.HashSet;
import java.util.Set;

/**
 * Monitors default network availability and notifies the Host service when
 * connectivity changes. This allows the service to re-bind its TCP listener
 * and re-register NSD after a WiFi switch, DHCP renewal, or network loss.
 */
final class NetworkStateMonitor {
    interface Callback {
        void onNetworkAvailable();
        void onNetworkLost();
    }

    private final ConnectivityManager connectivityManager;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final Callback callback;
    private ConnectivityManager.NetworkCallback networkCallback;
    private volatile boolean networkAvailable;
    // The IP address set of the current default network. Rebinding is only
    // needed when these actually change; signal-strength or validation
    // capability churn (frequent on vendor ROMs) must not cut live sessions.
    private Set<String> lastKnownAddresses;

    // Dedicated tokens so cancelling one pending notification cannot swallow
    // an unrelated onAvailable/onLost delivery.
    private final Runnable availableRunnable;
    private final Runnable addressChangedRunnable;

    NetworkStateMonitor(Context context, Callback callback) {
        this.connectivityManager = (ConnectivityManager) context.getSystemService(
                Context.CONNECTIVITY_SERVICE
        );
        this.callback = callback;
        availableRunnable = () -> {
            if (!networkAvailable) {
                networkAvailable = true;
                callback.onNetworkAvailable();
            }
        };
        addressChangedRunnable = () -> {
            if (networkAvailable) {
                callback.onNetworkAvailable();
            }
        };
    }

    void start() {
        if (connectivityManager == null || networkCallback != null) {
            return;
        }

        // Assume network is available at start; the callback will correct if not.
        networkAvailable = true;
        lastKnownAddresses = null;

        networkCallback = new ConnectivityManager.NetworkCallback() {
            @Override
            public void onAvailable(Network network) {
                // Delay slightly to let the network settle (DHCP completion, etc.)
                mainHandler.removeCallbacks(availableRunnable);
                mainHandler.postDelayed(availableRunnable, 1_500);
            }

            @Override
            public void onLost(Network network) {
                mainHandler.post(() -> {
                    networkAvailable = false;
                    lastKnownAddresses = null;
                    callback.onNetworkLost();
                });
            }

            @Override
            public void onLinkPropertiesChanged(
                    Network network,
                    LinkProperties linkProperties
            ) {
                Set<String> addresses = addressesOf(linkProperties);
                mainHandler.post(() -> {
                    if (lastKnownAddresses == null) {
                        // First delivery after registration establishes the
                        // baseline; the service is already bound to it.
                        lastKnownAddresses = addresses;
                        return;
                    }
                    if (lastKnownAddresses.equals(addresses)) {
                        return;
                    }
                    lastKnownAddresses = addresses;
                    // The IP really changed (WiFi roam, DHCP renewal). Debounce
                    // briefly so a burst of link updates rebinds only once.
                    mainHandler.removeCallbacks(addressChangedRunnable);
                    mainHandler.postDelayed(addressChangedRunnable, 2_000);
                });
            }
        };

        connectivityManager.registerDefaultNetworkCallback(networkCallback);
    }

    private static Set<String> addressesOf(LinkProperties linkProperties) {
        Set<String> addresses = new HashSet<>();
        for (LinkAddress linkAddress : linkProperties.getLinkAddresses()) {
            addresses.add(linkAddress.getAddress().getHostAddress());
        }
        return addresses;
    }

    void stop() {
        mainHandler.removeCallbacksAndMessages(null);
        if (connectivityManager != null && networkCallback != null) {
            try {
                connectivityManager.unregisterNetworkCallback(networkCallback);
            } catch (IllegalArgumentException ignored) {
                // Already unregistered.
            }
            networkCallback = null;
        }
        lastKnownAddresses = null;
    }

    boolean isNetworkAvailable() {
        return networkAvailable;
    }
}
