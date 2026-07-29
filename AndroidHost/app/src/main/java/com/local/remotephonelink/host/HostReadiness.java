package com.local.remotephonelink.host;

/**
 * Resolves the phone companion's independent capabilities into one truthful
 * owner-facing state. A running discovery service alone is not "ready": the
 * phone also needs secure pairing, control permission and active screen
 * sharing before the Mac can actually show and manipulate the display.
 */
final class HostReadiness {
    enum State {
        HOST_OFFLINE,
        PAIRING_STORAGE_UNAVAILABLE,
        PAIRING_REQUIRED,
        CONTROL_PERMISSION_REQUIRED,
        SCREEN_SHARE_REQUIRED,
        READY
    }

    enum Action {
        START_HOST,
        RETRY_SECURE_STORAGE,
        SHOW_PAIRING_HELP,
        OPEN_CONTROL_SETTINGS,
        START_SCREEN_SHARE,
        STOP_SCREEN_SHARE
    }

    private HostReadiness() {}

    static State resolve(
            boolean hostRunning,
            boolean pairingStorageAvailable,
            int pairedMacCount,
            boolean controlEnabled,
            boolean screenSharing
    ) {
        if (!hostRunning) {
            return State.HOST_OFFLINE;
        }
        if (!pairingStorageAvailable) {
            return State.PAIRING_STORAGE_UNAVAILABLE;
        }
        if (pairedMacCount <= 0) {
            return State.PAIRING_REQUIRED;
        }
        if (!controlEnabled) {
            return State.CONTROL_PERMISSION_REQUIRED;
        }
        if (!screenSharing) {
            return State.SCREEN_SHARE_REQUIRED;
        }
        return State.READY;
    }

    static Action actionFor(State state) {
        switch (state) {
            case HOST_OFFLINE:
                return Action.START_HOST;
            case PAIRING_STORAGE_UNAVAILABLE:
                return Action.RETRY_SECURE_STORAGE;
            case PAIRING_REQUIRED:
                return Action.SHOW_PAIRING_HELP;
            case CONTROL_PERMISSION_REQUIRED:
                return Action.OPEN_CONTROL_SETTINGS;
            case SCREEN_SHARE_REQUIRED:
                return Action.START_SCREEN_SHARE;
            case READY:
            default:
                return Action.STOP_SCREEN_SHARE;
        }
    }
}
