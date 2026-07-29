import Foundation

/// Single source of truth for the desktop app's marketing version.
///
/// `script/build_and_run.sh` extracts this constant when generating the app
/// bundle's Info.plist, and SettingsView falls back to it when running
/// outside a packaged bundle. Bump a release by editing this one value.
enum AppVersion {
    static let current = "0.9.15"
}
