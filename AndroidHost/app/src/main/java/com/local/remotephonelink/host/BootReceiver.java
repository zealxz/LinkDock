package com.local.remotephonelink.host;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public final class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        String action = intent.getAction();
        if (!Intent.ACTION_BOOT_COMPLETED.equals(action)
                && !Intent.ACTION_MY_PACKAGE_REPLACED.equals(action)) {
            return;
        }

        DeviceIdentity identity = DeviceIdentity.load(context);
        if (!identity.isAutoStartEnabled()) {
            return;
        }

        try {
            HostService.start(context);
        } catch (RuntimeException ignored) {
            // New Android versions may reject a background foreground-service
            // start. The app keeps the enabled preference and retries visibly
            // the next time the user opens it; screen capture is never started
            // from BOOT_COMPLETED.
            identity.setHostRunning(false);
        }
    }
}
