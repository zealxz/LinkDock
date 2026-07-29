import Foundation

/// Keeps the live-control rail short enough to scan at a glance while making
/// every supported phone action reachable.  Left/right gestures remain in the
/// primary rail because they are explicit navigation controls requested for
/// this product; hardware-style actions live under the native “设备” menu.
enum HostControlRailLayout {
    static let navigationActions: [HostRemoteAction] = [
        .back,
        .home,
        .recents,
    ]

    static let gestureActions: [HostRemoteAction] = [
        .swipeUp,
        .swipeDown,
        .swipeLeft,
        .swipeRight,
    ]

    static let primaryActions = navigationActions + gestureActions

    static let deviceActions: [HostRemoteAction] = [
        .volumeDown,
        .volumeUp,
        .wake,
        .lock,
        .notifications,
    ]

    static let allActions = primaryActions + deviceActions
}
