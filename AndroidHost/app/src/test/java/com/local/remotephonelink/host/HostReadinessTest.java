package com.local.remotephonelink.host;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public final class HostReadinessTest {
    @Test
    public void discoveryAloneIsNotPresentedAsReady() {
        assertEquals(
                HostReadiness.State.PAIRING_REQUIRED,
                HostReadiness.resolve(true, true, 0, true, true)
        );
        assertEquals(
                HostReadiness.State.CONTROL_PERMISSION_REQUIRED,
                HostReadiness.resolve(true, true, 1, false, true)
        );
        assertEquals(
                HostReadiness.State.SCREEN_SHARE_REQUIRED,
                HostReadiness.resolve(true, true, 1, true, false)
        );
    }

    @Test
    public void readyRequiresEveryOwnerControlledCapability() {
        assertEquals(
                HostReadiness.State.READY,
                HostReadiness.resolve(true, true, 1, true, true)
        );
    }

    @Test
    public void offlineAndSecureStorageFailuresStayActionable() {
        assertEquals(
                HostReadiness.State.HOST_OFFLINE,
                HostReadiness.resolve(false, true, 1, true, true)
        );
        assertEquals(
                HostReadiness.State.PAIRING_STORAGE_UNAVAILABLE,
                HostReadiness.resolve(true, false, 0, true, true)
        );
    }

    @Test
    public void applicationLaunchAcceptsOnlyCanonicalPackageNames() {
        assertTrue(AuthenticatedHostSession.isValidPackageName("com.example.notes"));
        assertTrue(AuthenticatedHostSession.isValidPackageName("org.example_app.mobile2"));
        assertFalse(AuthenticatedHostSession.isValidPackageName("single"));
        assertFalse(AuthenticatedHostSession.isValidPackageName("https://example.com"));
        assertFalse(AuthenticatedHostSession.isValidPackageName("com.example;whoami"));
        assertFalse(AuthenticatedHostSession.isValidPackageName("com..example"));
    }

    @Test
    public void primaryActionAlwaysMatchesTheSingleMissingRequirement() {
        assertEquals(
                HostReadiness.Action.START_HOST,
                HostReadiness.actionFor(HostReadiness.State.HOST_OFFLINE)
        );
        assertEquals(
                HostReadiness.Action.RETRY_SECURE_STORAGE,
                HostReadiness.actionFor(HostReadiness.State.PAIRING_STORAGE_UNAVAILABLE)
        );
        assertEquals(
                HostReadiness.Action.SHOW_PAIRING_HELP,
                HostReadiness.actionFor(HostReadiness.State.PAIRING_REQUIRED)
        );
        assertEquals(
                HostReadiness.Action.OPEN_CONTROL_SETTINGS,
                HostReadiness.actionFor(HostReadiness.State.CONTROL_PERMISSION_REQUIRED)
        );
        assertEquals(
                HostReadiness.Action.START_SCREEN_SHARE,
                HostReadiness.actionFor(HostReadiness.State.SCREEN_SHARE_REQUIRED)
        );
        assertEquals(
                HostReadiness.Action.STOP_SCREEN_SHARE,
                HostReadiness.actionFor(HostReadiness.State.READY)
        );
    }
}
