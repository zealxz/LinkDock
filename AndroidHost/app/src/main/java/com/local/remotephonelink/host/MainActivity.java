package com.local.remotephonelink.host;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.media.projection.MediaProjectionManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.text.TextUtils;
import android.widget.Toast;
import android.widget.Button;
import android.widget.Switch;
import android.widget.TextView;

import java.security.GeneralSecurityException;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class MainActivity extends Activity {
    static final String ACTION_REQUEST_SCREEN_SHARE =
            "com.local.remotephonelink.host.REQUEST_SCREEN_SHARE";
    private static final int NOTIFICATION_PERMISSION_REQUEST = 41;
    private static final int SCREEN_CAPTURE_REQUEST = 42;
    private static final int RECORD_AUDIO_PERMISSION_REQUEST = 43;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final ExecutorService pairingExecutor = Executors.newSingleThreadExecutor();
    private final BroadcastReceiver statusReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            refreshStatus();
        }
    };

    private DeviceIdentity identity;
    private TextView hostStatus;
    private TextView hostSummary;
    private TextView accessibilityStatus;
    private Button accessibilitySettings;
    private Button hostToggle;
    private Button managePairedMacs;
    private Button primaryAction;
    private Button themeToggle;
    private Switch autoStart;
    private TextView pairedMacStatus;
    private TextView screenShareStatus;
    private MacPairingStore pairingStore;
    private boolean pairingInProgress;
    private boolean screenCaptureRequestInFlight;
    private boolean startScreenShareAfterResume;
    private boolean activityResumed;
    private HostReadiness.State currentReadiness = HostReadiness.State.HOST_OFFLINE;

    /**
     * Applies the user-selected theme (light/dark/system) by overriding the
     * activity's uiMode configuration before resources are resolved. This
     * makes the platform pick values/ or values-night/ automatically without
     * an AppCompat dependency.
     */
    @Override
    protected void attachBaseContext(Context newBase) {
        String mode = DeviceIdentity.themeMode(newBase);
        if (DeviceIdentity.THEME_SYSTEM.equals(mode)) {
            super.attachBaseContext(newBase);
            return;
        }
        Configuration override = new Configuration();
        int nightBits = DeviceIdentity.THEME_DARK.equals(mode)
                ? Configuration.UI_MODE_NIGHT_YES
                : Configuration.UI_MODE_NIGHT_NO;
        override.uiMode = nightBits
                | (newBase.getResources().getConfiguration().uiMode
                    & ~Configuration.UI_MODE_NIGHT_MASK);
        super.attachBaseContext(newBase.createConfigurationContext(override));
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        identity = DeviceIdentity.load(this);
        hostStatus = findViewById(R.id.hostStatus);
        hostSummary = findViewById(R.id.hostSummary);
        accessibilityStatus = findViewById(R.id.accessibilityStatus);
        hostToggle = findViewById(R.id.hostToggle);
        pairedMacStatus = findViewById(R.id.pairedMacStatus);
        managePairedMacs = findViewById(R.id.managePairedMacs);
        screenShareStatus = findViewById(R.id.screenShareStatus);
        primaryAction = findViewById(R.id.screenShareToggle);
        autoStart = findViewById(R.id.autoStart);
        TextView deviceId = findViewById(R.id.deviceId);
        accessibilitySettings = findViewById(R.id.accessibilitySettings);

        try {
            pairingStore = new MacPairingStore(this);
        } catch (GeneralSecurityException error) {
            pairedMacStatus.setText(R.string.pairing_storage_unavailable);
            managePairedMacs.setEnabled(false);
        }

        deviceId.setText(getString(R.string.device_id_format, identity.publicId()));
        autoStart.setChecked(identity.isAutoStartEnabled());
        autoStart.setOnCheckedChangeListener((button, checked) ->
                identity.setAutoStartEnabled(checked)
        );

        hostToggle.setOnClickListener(view -> {
            if (HostService.isRunning()) {
                HostService.stop(this);
            } else {
                startHostSafely();
            }
            handler.postDelayed(this::refreshStatus, 400);
        });

        themeToggle = findViewById(R.id.themeToggle);
        if (themeToggle != null) {
            updateThemeToggleText();
            themeToggle.setOnClickListener(view -> showThemeDialog());
        }

        accessibilitySettings.setOnClickListener(view -> startActivity(
                new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
        ));
        managePairedMacs.setOnClickListener(view -> showPairedMacs());
        primaryAction.setOnClickListener(view -> performPrimaryReadinessAction());

        if (identity.isAutoStartEnabled() && !HostService.isRunning()) {
            startHostSafely();
        }
        refreshStatus();
        handlePairingIntent(getIntent());
        handleScreenShareRequestIntent(getIntent());
        promptBatteryOptimizationIfNeeded();
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handlePairingIntent(intent);
        handleScreenShareRequestIntent(intent);
    }

    @Override
    @SuppressLint("UnspecifiedRegisterReceiverFlag")
    protected void onStart() {
        super.onStart();
        IntentFilter filter = new IntentFilter(HostService.ACTION_STATUS_CHANGED);
        filter.addAction(ScreenCaptureService.ACTION_STATUS_CHANGED);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(statusReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            registerReceiver(statusReceiver, filter);
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        activityResumed = true;
        refreshStatus();
        startRequestedScreenShareIfNeeded();
    }

    @Override
    protected void onPause() {
        activityResumed = false;
        super.onPause();
    }

    @Override
    protected void onStop() {
        unregisterReceiver(statusReceiver);
        super.onStop();
    }

    @Override
    protected void onDestroy() {
        pairingExecutor.shutdownNow();
        super.onDestroy();
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != SCREEN_CAPTURE_REQUEST) {
            return;
        }
        screenCaptureRequestInFlight = false;
        if (resultCode != RESULT_OK || data == null) {
            Toast.makeText(this, R.string.screen_share_not_started, Toast.LENGTH_SHORT).show();
            refreshStatus();
            return;
        }

        Intent serviceIntent = new Intent(this, ScreenCaptureService.class)
                .setAction(ScreenCaptureService.ACTION_START)
                .putExtra(ScreenCaptureService.EXTRA_RESULT_CODE, resultCode)
                .putExtra(ScreenCaptureService.EXTRA_RESULT_DATA, data);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(serviceIntent);
        } else {
            startService(serviceIntent);
        }
        handler.postDelayed(this::refreshStatus, 500);
    }

    private void refreshStatus() {
        boolean running = HostService.isRunning();
        hostToggle.setText(running ? R.string.stop_host : R.string.start_host);

        int pairedCount = pairingStore == null ? 0 : pairingStore.count();
        if (pairingStore != null && !pairingInProgress) {
            pairedMacStatus.setText(getResources().getQuantityString(
                    R.plurals.paired_mac_count,
                    pairedCount,
                    pairedCount
            ));
            pairedMacStatus.setTextColor(getColor(
                    pairedCount > 0 ? R.color.status_green : R.color.text_secondary
            ));
            managePairedMacs.setEnabled(pairedCount > 0);
        }

        boolean accessibilityEnabled = isAccessibilityServiceEnabled();
        accessibilityStatus.setText(
                accessibilityEnabled
                        ? R.string.accessibility_enabled
                        : R.string.accessibility_disabled
        );
        accessibilityStatus.setTextColor(getColor(
                accessibilityEnabled ? R.color.status_green : R.color.text_secondary
        ));
        accessibilitySettings.setText(
                accessibilityEnabled
                        ? R.string.manage_accessibility_settings
                        : R.string.open_accessibility_settings
        );

        boolean screenSharing = ScreenCaptureService.isRunning();
        screenShareStatus.setText(
                screenSharing ? R.string.screen_share_active : R.string.screen_share_inactive
        );
        screenShareStatus.setTextColor(getColor(
                screenSharing ? R.color.status_green : R.color.text_secondary
        ));
        currentReadiness = HostReadiness.resolve(
                running,
                pairingStore != null,
                pairedCount,
                accessibilityEnabled,
                screenSharing
        );
        hostStatus.setText(readinessTitle(currentReadiness));
        hostSummary.setText(readinessSummary(currentReadiness));
        hostStatus.setTextColor(getColor(readinessColor(currentReadiness)));
        updatePrimaryAction();
    }

    private void updatePrimaryAction() {
        if (pairingInProgress) {
            primaryAction.setText(R.string.pairing_in_progress);
            primaryAction.setEnabled(false);
            return;
        }
        primaryAction.setEnabled(true);
        switch (HostReadiness.actionFor(currentReadiness)) {
            case START_HOST:
                primaryAction.setText(R.string.start_host);
                break;
            case RETRY_SECURE_STORAGE:
                primaryAction.setText(R.string.retry_pairing_storage);
                break;
            case SHOW_PAIRING_HELP:
                primaryAction.setText(R.string.show_pairing_help);
                break;
            case OPEN_CONTROL_SETTINGS:
                primaryAction.setText(R.string.open_remote_control);
                break;
            case START_SCREEN_SHARE:
                primaryAction.setText(R.string.start_screen_share);
                break;
            case STOP_SCREEN_SHARE:
            default:
                primaryAction.setText(R.string.stop_screen_share);
                break;
        }
    }

    private void performPrimaryReadinessAction() {
        switch (HostReadiness.actionFor(currentReadiness)) {
            case START_HOST:
                startHostSafely();
                handler.postDelayed(this::refreshStatus, 400);
                break;
            case RETRY_SECURE_STORAGE:
                recreate();
                break;
            case SHOW_PAIRING_HELP:
                new AlertDialog.Builder(this)
                        .setTitle(R.string.pairing_help_title)
                        .setMessage(R.string.pairing_help_message)
                        .setPositiveButton(android.R.string.ok, null)
                        .show();
                break;
            case OPEN_CONTROL_SETTINGS:
                startActivity(new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS));
                break;
            case START_SCREEN_SHARE:
                startScreenShareRequest();
                break;
            case STOP_SCREEN_SHARE:
            default:
                ScreenCaptureService.stop(this);
                handler.postDelayed(this::refreshStatus, 400);
                break;
        }
    }

    private void startHostSafely() {
        requestNotificationPermissionIfNeeded();
        try {
            HostService.start(this);
        } catch (RuntimeException ignored) {
            identity.setHostRunning(false);
        }
    }

    private int readinessTitle(HostReadiness.State state) {
        switch (state) {
            case HOST_OFFLINE:
                return R.string.readiness_offline_title;
            case PAIRING_STORAGE_UNAVAILABLE:
                return R.string.readiness_storage_title;
            case PAIRING_REQUIRED:
                return R.string.readiness_pairing_title;
            case CONTROL_PERMISSION_REQUIRED:
                return R.string.readiness_control_title;
            case SCREEN_SHARE_REQUIRED:
                return R.string.readiness_screen_title;
            case READY:
            default:
                return R.string.readiness_ready_title;
        }
    }

    private int readinessSummary(HostReadiness.State state) {
        switch (state) {
            case HOST_OFFLINE:
                return R.string.readiness_offline_summary;
            case PAIRING_STORAGE_UNAVAILABLE:
                return R.string.readiness_storage_summary;
            case PAIRING_REQUIRED:
                return R.string.readiness_pairing_summary;
            case CONTROL_PERMISSION_REQUIRED:
                return R.string.readiness_control_summary;
            case SCREEN_SHARE_REQUIRED:
                return R.string.readiness_screen_summary;
            case READY:
            default:
                return R.string.readiness_ready_summary;
        }
    }

    private int readinessColor(HostReadiness.State state) {
        switch (state) {
            case READY:
                return R.color.status_green;
            case HOST_OFFLINE:
                return R.color.text_secondary;
            case PAIRING_STORAGE_UNAVAILABLE:
            case PAIRING_REQUIRED:
            case CONTROL_PERMISSION_REQUIRED:
            case SCREEN_SHARE_REQUIRED:
            default:
                return R.color.status_orange;
        }
    }

    private boolean isAccessibilityServiceEnabled() {
        ComponentName expected = new ComponentName(
                this,
                RemoteControlAccessibilityService.class
        );
        String enabledServices = Settings.Secure.getString(
                getContentResolver(),
                Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
        );
        if (enabledServices == null) {
            return false;
        }

        TextUtils.SimpleStringSplitter splitter = new TextUtils.SimpleStringSplitter(':');
        splitter.setString(enabledServices);
        while (splitter.hasNext()) {
            ComponentName enabled = ComponentName.unflattenFromString(splitter.next());
            if (expected.equals(enabled)) {
                return true;
            }
        }
        return false;
    }

    private void requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
                && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(
                    new String[]{Manifest.permission.POST_NOTIFICATIONS},
                    NOTIFICATION_PERMISSION_REQUEST
            );
        }
    }

    /**
     * Requested alongside screen sharing so system audio can be forwarded
     * to a Mac that negotiated the audio capability. Denial is fully
     * supported: capture simply runs without sound.
     */
    private void requestRecordAudioPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
                && checkSelfPermission(Manifest.permission.RECORD_AUDIO)
                != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(
                    new String[]{Manifest.permission.RECORD_AUDIO},
                    RECORD_AUDIO_PERMISSION_REQUEST
            );
        }
    }

    @Override
    public void onRequestPermissionsResult(
            int requestCode,
            String[] permissions,
            int[] grantResults
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == RECORD_AUDIO_PERMISSION_REQUEST
                && grantResults.length > 0
                && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
            // The capture session may already be running (the projection
            // consent dialog raced this one). Attach audio to it now instead
            // of leaving the whole session silent.
            ScreenCaptureService.refreshAudioCapture();
        }
    }

    private void toggleScreenSharing() {
        if (ScreenCaptureService.isRunning()) {
            ScreenCaptureService.stop(this);
            handler.postDelayed(this::refreshStatus, 400);
            return;
        }
        startScreenShareRequest();
    }

    private void handleScreenShareRequestIntent(Intent intent) {
        if (intent == null || !ACTION_REQUEST_SCREEN_SHARE.equals(intent.getAction())) {
            return;
        }
        intent.setAction(null);
        if (!ScreenCaptureService.isRunning()) {
            startScreenShareAfterResume = true;
            if (activityResumed) {
                handler.post(this::startRequestedScreenShareIfNeeded);
            }
        }
    }

    private void startRequestedScreenShareIfNeeded() {
        if (!startScreenShareAfterResume || ScreenCaptureService.isRunning()) {
            startScreenShareAfterResume = false;
            return;
        }
        startScreenShareAfterResume = false;
        startScreenShareRequest();
    }

    private void startScreenShareRequest() {
        if (screenCaptureRequestInFlight || isFinishing()
                || (Build.VERSION.SDK_INT >= Build.VERSION_CODES.JELLY_BEAN_MR1 && isDestroyed())) {
            return;
        }
        requestNotificationPermissionIfNeeded();
        requestRecordAudioPermissionIfNeeded();
        MediaProjectionManager manager = (MediaProjectionManager) getSystemService(
                MEDIA_PROJECTION_SERVICE
        );
        if (manager == null) {
            Toast.makeText(this, R.string.screen_share_not_started, Toast.LENGTH_SHORT).show();
            return;
        }
        screenCaptureRequestInFlight = true;
        try {
            startActivityForResult(
                    manager.createScreenCaptureIntent(),
                    SCREEN_CAPTURE_REQUEST
            );
        } catch (RuntimeException error) {
            screenCaptureRequestInFlight = false;
            Toast.makeText(this, R.string.screen_share_not_started, Toast.LENGTH_SHORT).show();
        }
    }

    private void handlePairingIntent(Intent intent) {
        if (intent == null || intent.getData() == null || pairingInProgress) {
            return;
        }

        PairingInvitation invitation;
        try {
            invitation = PairingInvitation.parse(
                    intent.getData(),
                    System.currentTimeMillis() / 1000
            );
        } catch (IllegalArgumentException error) {
            showMessageDialog(
                    getString(R.string.invalid_pairing_title),
                    error.getMessage()
            );
            intent.setData(null);
            return;
        }
        intent.setData(null);

        if (pairingStore == null) {
            showMessageDialog(
                    getString(R.string.pairing_failed_title),
                    getString(R.string.pairing_storage_unavailable)
            );
            return;
        }

        new AlertDialog.Builder(this)
                .setTitle(R.string.confirm_pairing_title)
                .setMessage(getString(
                        R.string.confirm_pairing_message,
                        invitation.macName,
                        invitation.host
                ))
                .setNegativeButton(android.R.string.cancel, null)
                .setPositiveButton(R.string.confirm_pairing_action, (dialog, which) ->
                        performPairing(invitation)
                )
                .show();
    }

    private void performPairing(PairingInvitation invitation) {
        if (pairingInProgress || pairingStore == null) {
            return;
        }
        pairingInProgress = true;
        pairedMacStatus.setText(R.string.pairing_in_progress);
        pairedMacStatus.setTextColor(getColor(R.color.brand_blue));
        managePairedMacs.setEnabled(false);

        pairingExecutor.execute(() -> {
            try {
                String manufacturer = android.os.Build.MANUFACTURER == null
                        ? "Android"
                        : android.os.Build.MANUFACTURER;
                String model = android.os.Build.MODEL == null
                        ? "手机"
                        : android.os.Build.MODEL;
                new PairingClient().pair(
                        invitation,
                        identity.publicId(),
                        (manufacturer + " " + model).trim()
                );
                pairingStore.save(invitation, System.currentTimeMillis());
                identity.setAutoStartEnabled(true);
                runOnUiThread(() -> pairingSucceeded(invitation));
            } catch (Exception error) {
                runOnUiThread(() -> pairingFailed(error));
            }
        });
    }

    private void pairingSucceeded(PairingInvitation invitation) {
        pairingInProgress = false;
        autoStart.setChecked(true);
        requestNotificationPermissionIfNeeded();
        try {
            if (HostService.isRunning()) {
                HostService.reload(this);
            } else {
                HostService.start(this);
            }
        } catch (RuntimeException ignored) {
            identity.setHostRunning(false);
        }
        refreshStatus();
        // The pairing worker delivers this via runOnUiThread; the activity
        // may have been rotated or closed in the meantime. Showing a dialog
        // on a destroyed window token throws BadTokenException.
        if (isFinishing() || (Build.VERSION.SDK_INT >= 17 && isDestroyed())) {
            return;
        }
        new AlertDialog.Builder(this)
                .setTitle(R.string.pairing_success_title)
                .setMessage(getString(
                        R.string.pairing_success_message,
                        invitation.macName
                ))
                .setPositiveButton(android.R.string.ok, null)
                .show();
    }

    private void pairingFailed(Exception error) {
        pairingInProgress = false;
        refreshStatus();
        String message = error.getMessage();
        if (message == null || message.trim().isEmpty()) {
            message = getString(R.string.pairing_failed_generic);
        }
        showMessageDialog(getString(R.string.pairing_failed_title), message);
    }

    private void showPairedMacs() {
        if (pairingStore == null) {
            Toast.makeText(this, R.string.pairing_storage_unavailable, Toast.LENGTH_LONG).show();
            return;
        }
        List<MacPairingStore.Record> records = pairingStore.records();
        if (records.isEmpty()) {
            Toast.makeText(this, R.string.no_paired_macs, Toast.LENGTH_SHORT).show();
            return;
        }

        String[] labels = new String[records.size()];
        for (int index = 0; index < records.size(); index++) {
            MacPairingStore.Record record = records.get(index);
            String suffix = record.id.substring(Math.max(0, record.id.length() - 6));
            labels[index] = record.name + "  ·  " + suffix;
        }
        new AlertDialog.Builder(this)
                .setTitle(R.string.manage_paired_macs)
                .setItems(labels, (dialog, which) -> confirmRemoveMac(records.get(which)))
                .setNegativeButton(android.R.string.cancel, null)
                .show();
    }

    private void confirmRemoveMac(MacPairingStore.Record record) {
        new AlertDialog.Builder(this)
                .setTitle(R.string.remove_paired_mac_title)
                .setMessage(getString(R.string.remove_paired_mac_message, record.name))
                .setNegativeButton(android.R.string.cancel, null)
                .setPositiveButton(R.string.remove_action, (dialog, which) -> {
                    pairingStore.remove(record.id);
                    if (HostService.isRunning()) {
                        HostService.reload(this);
                    }
                    refreshStatus();
                })
                .show();
    }

    private void showMessageDialog(String title, String message) {
        if (isFinishing() || (Build.VERSION.SDK_INT >= 17 && isDestroyed())) {
            return;
        }
        new AlertDialog.Builder(this)
                .setTitle(title)
                .setMessage(message)
                .setPositiveButton(android.R.string.ok, null)
                .show();
    }

    private void updateThemeToggleText() {
        if (themeToggle == null) {
            return;
        }
        String mode = DeviceIdentity.themeMode(this);
        int label;
        if (DeviceIdentity.THEME_LIGHT.equals(mode)) {
            label = R.string.theme_light;
        } else if (DeviceIdentity.THEME_DARK.equals(mode)) {
            label = R.string.theme_dark;
        } else {
            label = R.string.theme_system;
        }
        themeToggle.setText(getString(R.string.theme_toggle_format, getString(label)));
    }

    private void showThemeDialog() {
        String current = DeviceIdentity.themeMode(this);
        String[] labels = {
                getString(R.string.theme_system),
                getString(R.string.theme_light),
                getString(R.string.theme_dark),
        };
        String[] values = {
                DeviceIdentity.THEME_SYSTEM,
                DeviceIdentity.THEME_LIGHT,
                DeviceIdentity.THEME_DARK,
        };
        int checked = 0;
        for (int index = 0; index < values.length; index++) {
            if (values[index].equals(current)) {
                checked = index;
                break;
            }
        }
        new AlertDialog.Builder(this)
                .setTitle(R.string.theme_dialog_title)
                .setSingleChoiceItems(labels, checked, (dialog, which) -> {
                    dialog.dismiss();
                    if (!values[which].equals(current)) {
                        DeviceIdentity.setThemeMode(this, values[which]);
                        recreate();
                    }
                })
                .setNegativeButton(android.R.string.cancel, null)
                .show();
    }

    /**
     * Prompts the user to exclude this app from battery optimization on the
     * first launch after pairing. Without this, MIUI/ColorOS/OneUI will kill
     * the foreground service during aggressive Doze. Market leaders (ToDesk,
     * Sunlogin) all request this on first run.
     */
    @SuppressLint("BatteryLife")
    private void promptBatteryOptimizationIfNeeded() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return;
        }
        if (HostService.isIgnoringBatteryOptimizations(this)) {
            return;
        }
        // Only prompt after a pairing has been established so a fresh install
        // does not immediately bother the user with a system dialog.
        if (pairingStore == null || pairingStore.count() == 0) {
            return;
        }
        new AlertDialog.Builder(this)
                .setTitle(R.string.battery_optimization_title)
                .setMessage(R.string.battery_optimization_message)
                .setPositiveButton(R.string.battery_optimization_action, (dialog, which) -> {
                    try {
                        Intent intent = new Intent(
                                android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS
                        );
                        intent.setData(Uri.parse("package:" + getPackageName()));
                        startActivity(intent);
                    } catch (RuntimeException ignored) {
                        // Some ROMs block the direct intent; fall back to the
                        // general battery settings page.
                        try {
                            startActivity(new Intent(
                                    android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS
                            ));
                        } catch (RuntimeException alsoIgnored) {
                            Toast.makeText(
                                    this,
                                    R.string.battery_optimization_manual,
                                    Toast.LENGTH_LONG
                            ).show();
                        }
                    }
                })
                .setNegativeButton(android.R.string.cancel, null)
                .show();
    }
}
