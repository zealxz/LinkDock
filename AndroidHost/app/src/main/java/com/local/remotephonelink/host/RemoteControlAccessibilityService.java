package com.local.remotephonelink.host;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.AccessibilityServiceInfo;
import android.accessibilityservice.GestureDescription;
import android.content.Context;
import android.media.AudioManager;
import android.graphics.Path;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.util.DisplayMetrics;
import android.view.Display;
import android.view.ViewConfiguration;
import android.view.accessibility.AccessibilityEvent;
import android.view.WindowManager;

import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;

public final class RemoteControlAccessibilityService extends AccessibilityService {
    private static volatile RemoteControlAccessibilityService activeService;
    private static final Object gestureDispatchLock = new Object();
    private static final long GESTURE_RESULT_GRACE_MS = 750;

    static boolean isConnected() {
        return activeService != null;
    }

    /**
     * Keep a separately observable capability for direct screen gestures.
     * A service can be enabled while an OEM has not yet applied its gesture
     * capability after an app update; global Back/Home can still work, but
     * showing a normal touch surface would be misleading in that state.
     */
    static boolean canPerformGestures() {
        RemoteControlAccessibilityService service = activeService;
        return service != null && service.hasGestureCapability();
    }

    static boolean performBack() {
        RemoteControlAccessibilityService service = activeService;
        return service != null && service.performGlobalAction(GLOBAL_ACTION_BACK);
    }

    static boolean performHome() {
        RemoteControlAccessibilityService service = activeService;
        return service != null && service.performGlobalAction(GLOBAL_ACTION_HOME);
    }

    static boolean performRecents() {
        RemoteControlAccessibilityService service = activeService;
        return service != null && service.performGlobalAction(GLOBAL_ACTION_RECENTS);
    }

    static boolean performLock() {
        RemoteControlAccessibilityService service = activeService;
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
                && service != null
                && service.performGlobalAction(GLOBAL_ACTION_LOCK_SCREEN);
    }

    static boolean performNotifications() {
        RemoteControlAccessibilityService service = activeService;
        return service != null
                && service.performGlobalAction(GLOBAL_ACTION_NOTIFICATIONS);
    }

    static boolean adjustVolume(boolean increase) {
        RemoteControlAccessibilityService service = activeService;
        if (service == null) {
            return false;
        }
        AudioManager audioManager = (AudioManager) service.getSystemService(
                Context.AUDIO_SERVICE
        );
        if (audioManager == null) {
            return false;
        }
        audioManager.adjustSuggestedStreamVolume(
                increase ? AudioManager.ADJUST_RAISE : AudioManager.ADJUST_LOWER,
                AudioManager.USE_DEFAULT_STREAM_TYPE,
                AudioManager.FLAG_SHOW_UI
        );
        return true;
    }

    @SuppressWarnings("deprecation")
    static boolean performWake() {
        RemoteControlAccessibilityService service = activeService;
        if (service == null) {
            return false;
        }
        PowerManager powerManager = (PowerManager) service.getSystemService(
                Context.POWER_SERVICE
        );
        if (powerManager == null || powerManager.isInteractive()) {
            return powerManager != null;
        }
        PowerManager.WakeLock wakeLock = powerManager.newWakeLock(
                PowerManager.SCREEN_BRIGHT_WAKE_LOCK | PowerManager.ACQUIRE_CAUSES_WAKEUP,
                "RemotePhoneLink:WakeScreen"
        );
        wakeLock.acquire(3_000);
        wakeLock.release();
        return true;
    }

    static boolean tapNormalized(double x, double y) {
        RemoteControlAccessibilityService service = activeService;
        if (service == null || !isNormalized(x) || !isNormalized(y)) {
            return false;
        }
        DisplayMetrics metrics = displayMetricsForInjection(service);
        return tap((float) (x * metrics.widthPixels), (float) (y * metrics.heightPixels));
    }

    static boolean swipeNormalized(
            double startX,
            double startY,
            double endX,
            double endY,
            long durationMs
    ) {
        RemoteControlAccessibilityService service = activeService;
        if (service == null
                || !isNormalized(startX)
                || !isNormalized(startY)
                || !isNormalized(endX)
                || !isNormalized(endY)) {
            return false;
        }
        DisplayMetrics metrics = displayMetricsForInjection(service);
        return swipe(
                (float) (startX * metrics.widthPixels),
                (float) (startY * metrics.heightPixels),
                (float) (endX * metrics.widthPixels),
                (float) (endY * metrics.heightPixels),
                durationMs
        );
    }

    static boolean tap(float x, float y) {
        RemoteControlAccessibilityService service = activeService;
        if (service == null || !service.hasGestureCapability()) {
            return false;
        }
        Path path = new Path();
        path.moveTo(x, y);
        GestureDescription.Builder builder = new GestureDescription.Builder()
                .addStroke(new GestureDescription.StrokeDescription(
                        path,
                        0,
                        ViewConfiguration.getTapTimeout()
                ));
        // The capture service and the mouse fallback both target the primary
        // physical display. Explicitly target the same display for a tap as
        // well (swipes already did this). Some Android 13 vendor builds keep
        // a virtual display alive after a screen-share recovery; leaving the
        // display implicit can make a completed gesture land nowhere useful.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setDisplayId(Display.DEFAULT_DISPLAY);
        }
        return dispatchAndAwaitCompletion(
                service,
                builder.build(),
                ViewConfiguration.getTapTimeout()
        );
    }

    static boolean swipe(float startX, float startY, float endX, float endY, long durationMs) {
        RemoteControlAccessibilityService service = activeService;
        if (service == null || !service.hasGestureCapability()) {
            return false;
        }
        Path path = new Path();
        path.moveTo(startX, startY);
        path.lineTo(endX, endY);
        long safeDuration = Math.max(1, Math.min(durationMs, 10_000));
        GestureDescription.Builder builder = new GestureDescription.Builder()
                .addStroke(new GestureDescription.StrokeDescription(path, 0, safeDuration));
        // Explicitly target the phone's primary display on Android 11+.
        // Older systems already use that display by default.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setDisplayId(Display.DEFAULT_DISPLAY);
        }
        return dispatchAndAwaitCompletion(service, builder.build(), safeDuration);
    }

    /**
     * `dispatchGesture` only confirms scheduling synchronously. Its callback
     * tells us whether Android actually completed or cancelled the injected
     * touch. Waiting on the encrypted Host worker (never the UI thread) makes
     * a Mac-side "已送达" message meaningful and serializes gestures: Android
     * cancels an in-progress gesture when a new one is dispatched.
     */
    private static boolean dispatchAndAwaitCompletion(
            RemoteControlAccessibilityService service,
            GestureDescription gesture,
            long durationMs
    ) {
        if (Looper.myLooper() == service.getMainLooper()) {
            // This path is not used by the Host socket worker, but avoid
            // blocking the callback looper if a future caller invokes it on
            // the service main thread.
            return service.dispatchGesture(gesture, null, null);
        }

        synchronized (gestureDispatchLock) {
            CountDownLatch completionLatch = new CountDownLatch(1);
            AtomicBoolean completed = new AtomicBoolean(false);
            AtomicBoolean settled = new AtomicBoolean(false);
            Handler mainHandler = new Handler(service.getMainLooper());
            Runnable dispatch = () -> {
                if (settled.get()) {
                    return;
                }
                boolean accepted = service.dispatchGesture(
                        gesture,
                        new GestureResultCallback() {
                            @Override
                            public void onCompleted(GestureDescription completedGesture) {
                                if (settled.compareAndSet(false, true)) {
                                    completed.set(true);
                                    completionLatch.countDown();
                                }
                            }

                            @Override
                            public void onCancelled(GestureDescription cancelledGesture) {
                                if (settled.compareAndSet(false, true)) {
                                    completionLatch.countDown();
                                }
                            }
                        },
                        mainHandler
                );
                if (!accepted && settled.compareAndSet(false, true)) {
                    completionLatch.countDown();
                }
            };
            mainHandler.post(dispatch);

            long timeoutMs = Math.min(durationMs + GESTURE_RESULT_GRACE_MS, 1_800);
            try {
                boolean signalled = completionLatch.await(timeoutMs, TimeUnit.MILLISECONDS);
                if (!signalled) {
                    settled.compareAndSet(false, true);
                    return false;
                }
                return completed.get();
            } catch (InterruptedException error) {
                Thread.currentThread().interrupt();
                settled.compareAndSet(false, true);
                return false;
            }
        }
    }

    private boolean hasGestureCapability() {
        AccessibilityServiceInfo info = getServiceInfo();
        return info != null && (info.getCapabilities()
                & AccessibilityServiceInfo.CAPABILITY_CAN_PERFORM_GESTURES) != 0;
    }

    private static boolean isNormalized(double value) {
        return Double.isFinite(value) && value >= 0 && value <= 1;
    }

    @SuppressWarnings("deprecation")
    private static DisplayMetrics displayMetricsForInjection(
            RemoteControlAccessibilityService service
    ) {
        // ScreenCaptureService deliberately captures the physical display with
        // getRealMetrics(). A Service's resource metrics, however, can be the
        // app-safe area can be shorter than the captured physical display.
        // That small-looking inset sends every remote tap
        // progressively above the pixel selected on the Mac. Use the exact
        // same real display space as the capture pipeline, with a safe legacy
        // fallback for unusual Android builds.
        WindowManager windowManager = (WindowManager) service.getSystemService(
                Context.WINDOW_SERVICE
        );
        if (windowManager != null) {
            DisplayMetrics metrics = new DisplayMetrics();
            windowManager.getDefaultDisplay().getRealMetrics(metrics);
            if (metrics.widthPixels > 0 && metrics.heightPixels > 0) {
                return metrics;
            }
        }
        return service.getResources().getDisplayMetrics();
    }

    @Override
    protected void onServiceConnected() {
        activeService = this;
    }

    @Override
    public boolean onUnbind(android.content.Intent intent) {
        if (activeService == this) {
            activeService = null;
        }
        return super.onUnbind(intent);
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {
        // Deliberately do not inspect or retain window content.
    }

    @Override
    public void onInterrupt() {}
}
