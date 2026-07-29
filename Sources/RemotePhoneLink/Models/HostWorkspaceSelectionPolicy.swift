import Foundation

/// Background discovery is allowed to restore a transport, but it must not
/// replace the user's deliberate choice of a long-term paired Host workspace.
enum HostWorkspaceSelectionPolicy {
    /// A paired Host remains the durable identity for a phone, but it must
    /// not mask an already-authorized direct control path when the Host is
    /// offline or has not granted screen/control capability yet.
    static func shouldPreferADBWhenHostControlUnavailable(
        hasUsableHostControl: Bool,
        hasAvailableADBTransport: Bool
    ) -> Bool {
        !hasUsableHostControl && hasAvailableADBTransport
    }

    /// The desktop launcher explicitly requests a live control session. If a
    /// compatible ADB transport is already available, it must win over an
    /// offline Host workspace so the user is not stranded on an "offline"
    /// page while their phone is actually reachable.
    static func shouldPreferADBForAutoStart(
        autoStartPending: Bool,
        hasAvailableADBTransport: Bool,
        hasUsableHostControl: Bool = false
    ) -> Bool {
        autoStartPending && hasAvailableADBTransport && !hasUsableHostControl
    }

    static func shouldPromoteDiscoveredADBTransport(
        autoStartPending: Bool,
        isHostWorkspaceSelected: Bool,
        hasSelectedADBDevice: Bool
    ) -> Bool {
        autoStartPending || (!isHostWorkspaceSelected && !hasSelectedADBDevice)
    }
}
