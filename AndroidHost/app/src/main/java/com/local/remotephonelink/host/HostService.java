package com.local.remotephonelink.host;

import android.Manifest;
import android.app.AlarmManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.provider.Settings;

import java.io.IOException;
import java.security.GeneralSecurityException;

public final class HostService extends Service {
    static final String ACTION_START = "com.local.remotephonelink.host.START";
    static final String ACTION_STOP = "com.local.remotephonelink.host.STOP";
    static final String ACTION_RELOAD = "com.local.remotephonelink.host.RELOAD";
    static final String ACTION_STATUS_CHANGED =
            "com.local.remotephonelink.host.STATUS_CHANGED";

    private static final String NOTIFICATION_CHANNEL = "host_connection";
    private static final String CONTROL_SETUP_NOTIFICATION_CHANNEL = "control_setup";
    private static final String SCREEN_SHARE_SETUP_NOTIFICATION_CHANNEL = "screen_share_setup";
    // Backoff sequence for rebinding the LAN listener after an IOException.
    // Without retries the host would stay silently offline while the network
    // itself is healthy (e.g. a transient port conflict).
    private static final long[] BIND_RETRY_DELAYS_MS = {3_000, 6_000, 12_000, 30_000};
    private static volatile boolean serviceRunning;

    private DeviceIdentity identity;
    private HostProtocolServer protocolServer;
    private NsdAdvertiser advertiser;
    private UdpDiscoveryResponder udpResponder;
    private MacPairingStore pairingStore;
    private PowerManager.WakeLock wakeLock;
    private WifiManager.WifiLock wifiLock;
    private NetworkStateMonitor networkMonitor;
    private final Handler retryHandler = new Handler(Looper.getMainLooper());
    private final Runnable bindRetryRunnable = this::retryNetworkServices;
    private int bindRetryCount;
    private BroadcastReceiver projectionLostReceiver;
    private boolean started;

    static void start(Context context) {
        Intent intent = new Intent(context, HostService.class).setAction(ACTION_START);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.startForegroundService(intent);
        } else {
            context.startService(intent);
        }
    }

    static void stop(Context context) {
        Intent intent = new Intent(context, HostService.class).setAction(ACTION_STOP);
        context.startService(intent);
    }

    static void reload(Context context) {
        Intent intent = new Intent(context, HostService.class).setAction(ACTION_RELOAD);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.startForegroundService(intent);
        } else {
            context.startService(intent);
        }
    }

    static boolean isRunning() {
        return serviceRunning;
    }

    /**
     * Makes the next permission step discoverable without trying to start a
     * Settings activity from the background. The notification tap is an
     * explicit on-device action, which Android allows and the user controls.
     */
    static boolean requestControlSettings(Context context) {
        Context appContext = context.getApplicationContext();
        return postUserHandoff(
                appContext,
                HostNotificationIdentifiers.CONTROL_SETUP,
                buildControlSetupNotification(appContext)
        );
    }

    /**
     * A paired Mac can prepare the next display-sharing step, but it cannot
     * grant MediaProjection itself. The phone owner must tap this notification
     * and then approve Android's own capture prompt.
     */
    static boolean requestScreenShare(Context context) {
        if (ScreenCaptureService.isRunning()) {
            return true;
        }
        Context appContext = context.getApplicationContext();
        return postUserHandoff(
                appContext,
                HostNotificationIdentifiers.SCREEN_SHARE_SETUP,
                buildScreenShareSetupNotification(appContext)
        );
    }

    @Override
    public void onCreate() {
        super.onCreate();
        identity = DeviceIdentity.load(this);
        advertiser = new NsdAdvertiser(this);
        try {
            pairingStore = new MacPairingStore(this);
        } catch (GeneralSecurityException error) {
            pairingStore = null;
        }
        createNotificationChannel();
        networkMonitor = new NetworkStateMonitor(this, new NetworkStateMonitor.Callback() {
            @Override
            public void onNetworkAvailable() {
                // Network recovered (WiFi reconnected, IP may have changed).
                // Re-bind the protocol server and re-register NSD so the Mac
                // can discover the phone at its new address/port.
                if (started) {
                    restartNetworkServices();
                }
            }

            @Override
            public void onNetworkLost() {
                // Suspend NSD advertising while offline to avoid stale records.
                if (advertiser != null) {
                    advertiser.stop();
                }
            }
        });
        registerProjectionLostReceiver();
    }

    /**
     * MediaProjection can be revoked outside the app (Android 15+ lock
     * screen, the status bar chip, or another capture taking over). Post the
     * screen-share hand-off notification so the owner can re-grant with one
     * tap and the Mac's frozen picture recovers quickly.
     */
    private void registerProjectionLostReceiver() {
        projectionLostReceiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                // The capture service tears itself down right after this
                // broadcast; wait briefly so requestScreenShare does not see
                // a still-running capture and skip the notification.
                retryHandler.postDelayed(() -> {
                    if (started && !ScreenCaptureService.isRunning()) {
                        requestScreenShare(getApplicationContext());
                        sendStatusChanged();
                    }
                }, 500);
            }
        };
        IntentFilter filter = new IntentFilter(ScreenCaptureService.ACTION_PROJECTION_LOST);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(projectionLostReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            registerReceiver(projectionLostReceiver, filter);
        }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent == null ? ACTION_START : intent.getAction();
        if (ACTION_STOP.equals(action)) {
            stopHost();
            stopSelf();
            return START_NOT_STICKY;
        }

        if (ACTION_RELOAD.equals(action)) {
            stopHost();
        }

        startForeground(HostNotificationIdentifiers.CONNECTION, buildNotification());
        if (!started) {
            acquireWakeLock();
            acquireWifiLock();
            networkMonitor.start();
            started = true;
            serviceRunning = true;
            identity.setHostRunning(true);
            bindRetryCount = 0;
            if (startNetworkServices()) {
                sendStatusChanged();
            } else {
                // Keep the foreground service alive and retry with backoff
                // instead of silently going offline. The notification tells
                // the owner the listener is temporarily unavailable.
                scheduleBindRetry();
            }
        }
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        if (projectionLostReceiver != null) {
            try {
                unregisterReceiver(projectionLostReceiver);
            } catch (IllegalArgumentException ignored) {
                // Already unregistered.
            }
            projectionLostReceiver = null;
        }
        stopHost();
        super.onDestroy();
    }

    @Override
    public void onTaskRemoved(Intent rootIntent) {
        // When the user swipes the app from Recents, schedule an immediate
        // restart so the connection service survives task removal on ROMs that
        // do not honour stopWithTask=false reliably.
        if (started && identity != null && identity.isAutoStartEnabled()) {
            Intent restartIntent = new Intent(this, HostService.class)
                    .setAction(ACTION_START);
            // The alarm fires while the app is in the background. Android 8+
            // rejects a background startService, so the restart must go
            // through the foreground-service PendingIntent variant.
            PendingIntent pendingRestart = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                    ? PendingIntent.getForegroundService(
                            this,
                            99,
                            restartIntent,
                            PendingIntent.FLAG_ONE_SHOT | PendingIntent.FLAG_IMMUTABLE
                    )
                    : PendingIntent.getService(
                            this,
                            99,
                            restartIntent,
                            PendingIntent.FLAG_ONE_SHOT | PendingIntent.FLAG_IMMUTABLE
                    );
            AlarmManager alarmManager = (AlarmManager) getSystemService(ALARM_SERVICE);
            if (alarmManager != null) {
                alarmManager.set(
                        AlarmManager.ELAPSED_REALTIME_WAKEUP,
                        SystemClock.elapsedRealtime() + 1_000,
                        pendingRestart
                );
            }
        }
        super.onTaskRemoved(rootIntent);
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void stopHost() {
        retryHandler.removeCallbacks(bindRetryRunnable);
        bindRetryCount = 0;
        releaseWakeLock();
        releaseWifiLock();
        if (networkMonitor != null) {
            networkMonitor.stop();
        }
        if (advertiser != null) {
            advertiser.stop();
        }
        if (udpResponder != null) {
            udpResponder.close();
            udpResponder = null;
        }
        if (protocolServer != null) {
            protocolServer.close();
            protocolServer = null;
        }
        started = false;
        serviceRunning = false;
        if (identity != null) {
            identity.setHostRunning(false);
        }
        NotificationManager notificationManager = getSystemService(NotificationManager.class);
        if (notificationManager != null) {
            notificationManager.cancel(HostNotificationIdentifiers.CONTROL_SETUP);
            notificationManager.cancel(HostNotificationIdentifiers.SCREEN_SHARE_SETUP);
        }
        stopForeground(STOP_FOREGROUND_REMOVE);
        sendStatusChanged();
    }

    @SuppressWarnings("deprecation") // Required only for the Android 7 fallback path.
    private Notification buildNotification() {
        return buildNotification(false);
    }

    @SuppressWarnings("deprecation") // Required only for the Android 7 fallback path.
    private Notification buildNotification(boolean retrying) {
        Intent openIntent = new Intent(this, MainActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent openPendingIntent = PendingIntent.getActivity(
                this,
                0,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE
        );

        Intent stopIntent = new Intent(this, HostService.class).setAction(ACTION_STOP);
        PendingIntent stopPendingIntent = PendingIntent.getService(
                this,
                1,
                stopIntent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE
        );

        Notification.Builder builder = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(this, NOTIFICATION_CHANNEL)
                : new Notification.Builder(this);
        return builder
                .setSmallIcon(android.R.drawable.stat_sys_upload_done)
                .setContentTitle(getString(R.string.notification_title))
                .setContentText(getString(retrying
                        ? R.string.notification_text_retrying
                        : R.string.notification_text))
                .setContentIntent(openPendingIntent)
                .setOngoing(true)
                .setCategory(Notification.CATEGORY_SERVICE)
                .addAction(
                        new Notification.Action.Builder(
                                null,
                                getString(R.string.notification_stop),
                                stopPendingIntent
                        ).build()
                )
                .build();
    }

    @SuppressWarnings("deprecation") // Required only for the Android 7 fallback path.
    private static Notification buildControlSetupNotification(Context context) {
        Intent settingsIntent = new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        PendingIntent settingsPendingIntent = PendingIntent.getActivity(
                context,
                2,
                settingsIntent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE
        );

        Notification.Builder builder = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(context, CONTROL_SETUP_NOTIFICATION_CHANNEL)
                : new Notification.Builder(context);
        return builder
                .setSmallIcon(android.R.drawable.stat_sys_warning)
                .setContentTitle(context.getString(R.string.control_setup_notification_title))
                .setContentText(context.getString(R.string.control_setup_notification_text))
                .setStyle(new Notification.BigTextStyle().bigText(
                        context.getString(R.string.control_setup_notification_expanded_text)
                ))
                .setContentIntent(settingsPendingIntent)
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_REMINDER)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setPriority(Notification.PRIORITY_HIGH)
                .addAction(
                        new Notification.Action.Builder(
                                null,
                                context.getString(R.string.control_setup_notification_action),
                                settingsPendingIntent
                        ).build()
                )
                .build();
    }

    @SuppressWarnings("deprecation") // Required only for the Android 7 fallback path.
    private static Notification buildScreenShareSetupNotification(Context context) {
        Intent screenShareIntent = new Intent(context, MainActivity.class)
                .setAction(MainActivity.ACTION_REQUEST_SCREEN_SHARE)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent screenSharePendingIntent = PendingIntent.getActivity(
                context,
                3,
                screenShareIntent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE
        );

        Notification.Builder builder = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(context, SCREEN_SHARE_SETUP_NOTIFICATION_CHANNEL)
                : new Notification.Builder(context);
        return builder
                .setSmallIcon(android.R.drawable.stat_sys_warning)
                .setContentTitle(context.getString(R.string.screen_share_setup_notification_title))
                .setContentText(context.getString(R.string.screen_share_setup_notification_text))
                .setStyle(new Notification.BigTextStyle().bigText(
                        context.getString(R.string.screen_share_setup_notification_expanded_text)
                ))
                .setContentIntent(screenSharePendingIntent)
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_REMINDER)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setPriority(Notification.PRIORITY_HIGH)
                .addAction(
                        new Notification.Action.Builder(
                                null,
                                context.getString(R.string.screen_share_setup_notification_action),
                                screenSharePendingIntent
                        ).build()
                )
                .build();
    }

    private static boolean postUserHandoff(
            Context appContext,
            int notificationId,
            Notification notification
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
                && appContext.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) {
            return false;
        }

        NotificationManager notificationManager = appContext.getSystemService(
                NotificationManager.class
        );
        if (notificationManager == null) {
            return false;
        }
        notificationManager.notify(notificationId, notification);
        return true;
    }

    private void createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return;
        }
        NotificationChannel channel = new NotificationChannel(
                NOTIFICATION_CHANNEL,
                getString(R.string.notification_channel_name),
                NotificationManager.IMPORTANCE_DEFAULT
        );
        // Suppress sound/vibration for the ongoing service notification while
        // still benefiting from the higher process priority that DEFAULT gives
        // on vendor ROMs that deprioritize IMPORTANCE_LOW foreground services.
        channel.setSound(null, null);
        channel.enableVibration(false);
        channel.setDescription(getString(R.string.notification_text));
        NotificationChannel controlSetupChannel = new NotificationChannel(
                CONTROL_SETUP_NOTIFICATION_CHANNEL,
                getString(R.string.control_setup_notification_channel_name),
                NotificationManager.IMPORTANCE_HIGH
        );
        controlSetupChannel.setDescription(
                getString(R.string.control_setup_notification_channel_description)
        );
        NotificationChannel screenShareSetupChannel = new NotificationChannel(
                SCREEN_SHARE_SETUP_NOTIFICATION_CHANNEL,
                getString(R.string.screen_share_setup_notification_channel_name),
                NotificationManager.IMPORTANCE_HIGH
        );
        screenShareSetupChannel.setDescription(
                getString(R.string.screen_share_setup_notification_channel_description)
        );
        NotificationManager notificationManager = getSystemService(NotificationManager.class);
        notificationManager.createNotificationChannel(channel);
        notificationManager.createNotificationChannel(controlSetupChannel);
        notificationManager.createNotificationChannel(screenShareSetupChannel);
    }

    private void sendStatusChanged() {
        Intent statusIntent = new Intent(ACTION_STATUS_CHANGED)
                .setPackage(getPackageName());
        sendBroadcast(statusIntent);
    }

    /**
     * Tears down and rebuilds the TCP listener and NSD advertisement. Called
     * when the network changes (WiFi switch/reconnect) so existing sockets
     * bound to the old IP are replaced and the mDNS record points to the
     * correct new address.
     */
    private void restartNetworkServices() {
        retryHandler.removeCallbacks(bindRetryRunnable);
        bindRetryCount = 0;
        if (advertiser != null) {
            advertiser.stop();
        }
        if (protocolServer != null) {
            protocolServer.close();
            protocolServer = null;
        }
        if (!startNetworkServices()) {
            scheduleBindRetry();
        }
    }

    /**
     * Binds the TCP listener and registers the NSD advertisement. Returns
     * false when binding fails so callers can schedule a bounded retry.
     */
    private boolean startNetworkServices() {
        try {
            boolean hasPairing = pairingStore != null && pairingStore.count() > 0;
            protocolServer = new HostProtocolServer(
                    identity.publicId(),
                    hasPairing,
                    pairingStore == null
                            ? null
                            : new AuthenticatedHostSession(
                                    getApplicationContext(),
                                    identity.publicId(),
                                    pairingStore
                            )
            );
            int port = protocolServer.start();
            advertiser.start(port, identity.publicId(), hasPairing);
            startUdpResponder(port, hasPairing);
            bindRetryCount = 0;
            updateConnectionNotification(false);
            sendStatusChanged();
            return true;
        } catch (IOException error) {
            if (protocolServer != null) {
                protocolServer.close();
                protocolServer = null;
            }
            return false;
        }
    }

    /**
     * Best-effort UDP discovery fallback for networks where NSD/mDNS fails
     * silently. Bind failure is tolerated; mDNS remains the primary path.
     */
    private void startUdpResponder(int tcpPort, boolean paired) {
        if (udpResponder != null) {
            udpResponder.close();
        }
        udpResponder = new UdpDiscoveryResponder(
                identity.publicId(),
                NsdAdvertiser.advertisedServiceName(identity.publicId())
        );
        udpResponder.start(tcpPort, paired);
    }

    private void scheduleBindRetry() {
        long delay = BIND_RETRY_DELAYS_MS[
                Math.min(bindRetryCount, BIND_RETRY_DELAYS_MS.length - 1)
        ];
        bindRetryCount++;
        updateConnectionNotification(true);
        retryHandler.removeCallbacks(bindRetryRunnable);
        retryHandler.postDelayed(bindRetryRunnable, delay);
    }

    private void retryNetworkServices() {
        if (!started || protocolServer != null) {
            return;
        }
        if (!startNetworkServices()) {
            scheduleBindRetry();
        }
    }

    /**
     * Refreshes the ongoing service notification so the owner can see when
     * the LAN listener is temporarily unavailable and being retried.
     */
    private void updateConnectionNotification(boolean retrying) {
        NotificationManager notificationManager = getSystemService(NotificationManager.class);
        if (notificationManager == null) {
            return;
        }
        notificationManager.notify(
                HostNotificationIdentifiers.CONNECTION,
                buildNotification(retrying)
        );
    }

    private void acquireWakeLock() {
        if (wakeLock != null) {
            return;
        }
        PowerManager powerManager = (PowerManager) getSystemService(POWER_SERVICE);
        if (powerManager == null) {
            return;
        }
        wakeLock = powerManager.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "RemotePhoneLink:HostKeepAlive"
        );
        wakeLock.acquire();
    }

    private void releaseWakeLock() {
        if (wakeLock != null && wakeLock.isHeld()) {
            wakeLock.release();
        }
        wakeLock = null;
    }

    @SuppressWarnings("deprecation")
    private void acquireWifiLock() {
        if (wifiLock != null) {
            return;
        }
        WifiManager wifiManager = (WifiManager) getApplicationContext()
                .getSystemService(Context.WIFI_SERVICE);
        if (wifiManager == null) {
            return;
        }
        int lockMode = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
                ? WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                : WifiManager.WIFI_MODE_FULL_HIGH_PERF;
        wifiLock = wifiManager.createWifiLock(lockMode, "RemotePhoneLink:HostWiFi");
        wifiLock.setReferenceCounted(false);
        wifiLock.acquire();
    }

    private void releaseWifiLock() {
        if (wifiLock != null && wifiLock.isHeld()) {
            wifiLock.release();
        }
        wifiLock = null;
    }

    /**
     * Returns true if the app is already exempt from battery optimization.
     * Used by MainActivity to decide whether to show the white-list prompt.
     */
    static boolean isIgnoringBatteryOptimizations(Context context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return true;
        }
        PowerManager pm = (PowerManager) context.getSystemService(Context.POWER_SERVICE);
        return pm != null && pm.isIgnoringBatteryOptimizations(context.getPackageName());
    }
}
