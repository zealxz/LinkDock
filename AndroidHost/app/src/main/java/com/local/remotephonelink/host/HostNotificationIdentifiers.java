package com.local.remotephonelink.host;

/**
 * Notification identifiers are intentionally centralized because Android
 * treats IDs as app-wide, not channel-scoped. Keeping the setup prompts and
 * the ongoing capture service distinct prevents one useful permission prompt
 * from replacing another in the notification shade.
 */
final class HostNotificationIdentifiers {
    static final int CONNECTION = 1001;
    static final int CONTROL_SETUP = 1002;
    static final int SCREEN_SHARE_SETUP = 1003;
    static final int ACTIVE_SCREEN_SHARE = 1004;

    private HostNotificationIdentifiers() {}

    static boolean areDistinct() {
        return CONNECTION != CONTROL_SETUP
                && CONNECTION != SCREEN_SHARE_SETUP
                && CONNECTION != ACTIVE_SCREEN_SHARE
                && CONTROL_SETUP != SCREEN_SHARE_SETUP
                && CONTROL_SETUP != ACTIVE_SCREEN_SHARE
                && SCREEN_SHARE_SETUP != ACTIVE_SCREEN_SHARE;
    }
}
