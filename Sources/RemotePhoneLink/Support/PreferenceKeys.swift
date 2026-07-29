import AppKit
import Foundation
import SwiftUI

enum PreferenceKeys {
    static let streamProfile = "streamProfile"
    static let controlInputMode = "controlInputMode"
    static let audioEnabled = "audioEnabled"
    static let clipboardSyncEnabled = "clipboardSyncEnabled"
    static let virtualDisplayEnabled = "virtualDisplayEnabled"
    static let uhidKeyboardEnabled = "uhidKeyboardEnabled"
    static let keepScreenAwake = "keepScreenAwake"
    static let lastWiFiAddress = "lastWiFiAddress"
    static let lastWirelessServiceName = "lastWirelessServiceName"
    static let knownDevices = "knownDevices.v1"
    static let lastSelectedDeviceID = "lastSelectedDeviceID"
    static let appearanceMode = "appearanceMode"
}

/// Swift Package debug builds historically persisted settings under the
/// executable name (`RemotePhoneLink`), while the installed app uses its bundle
/// identifier (`com.local.remotephonelink`). Migrate only missing product data
/// so installing LinkDock does not make a previously configured phone vanish.
enum LegacyPreferencesMigration {
    static let sourceDomain = "RemotePhoneLink"
    static let installedBundleIdentifier = "com.local.remotephonelink"
    static let completionKey = "legacyExecutablePreferencesMigrated.v1"

    private static let keys = [
        PreferenceKeys.streamProfile,
        PreferenceKeys.controlInputMode,
        PreferenceKeys.audioEnabled,
        PreferenceKeys.clipboardSyncEnabled,
        PreferenceKeys.virtualDisplayEnabled,
        PreferenceKeys.uhidKeyboardEnabled,
        PreferenceKeys.keepScreenAwake,
        PreferenceKeys.lastWiFiAddress,
        PreferenceKeys.lastWirelessServiceName,
        PreferenceKeys.knownDevices,
        PreferenceKeys.lastSelectedDeviceID,
        PreferenceKeys.appearanceMode,
        "hostPairedDevices.v1",
        "hostMacIdentity.v1",
    ]

    static func migrateIfNeeded(
        target: UserDefaults = .standard,
        source: [String: Any]? = UserDefaults.standard.persistentDomain(forName: sourceDomain),
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) {
        guard bundleIdentifier == installedBundleIdentifier,
              !target.bool(forKey: completionKey)
        else { return }

        if let source {
            for key in keys where target.object(forKey: key) == nil {
                if let value = source[key] {
                    target.set(value, forKey: key)
                }
            }
        }
        target.set(true, forKey: completionKey)
    }
}

/// User-selectable appearance: follow the system, or force light/dark.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var systemImage: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        }
    }

    /// `nil` lets SwiftUI follow the system appearance.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// Applies the appearance app-wide via NSApp. Unlike SwiftUI's
    /// `preferredColorScheme`, assigning `NSApp.appearance = nil` reliably
    /// returns the app to following the system after an explicit override.
    @MainActor
    func applyToApplication() {
        switch self {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Reads the persisted mode and applies it. Called at app launch and
    /// whenever the preference changes.
    @MainActor
    static func applyCurrent(defaults: UserDefaults = .standard) {
        let raw = defaults.string(forKey: PreferenceKeys.appearanceMode) ?? ""
        (AppearanceMode(rawValue: raw) ?? .system).applyToApplication()
    }
}
