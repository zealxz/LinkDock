import Foundation
import os

/// Unified structured logging for the app.
///
/// Every `AppModel.addLog` entry is mirrored into the system unified log
/// (already privacy-sanitised at the call site), which gives three things
/// the in-memory diagnostics ring cannot: persistence across app restarts,
/// Console.app searchability by subsystem/category, and a data source for
/// the one-tap diagnostic report export.
enum AppLogger {
    static let subsystem = "com.local.remotephonelink"

    private static let diagnostics = Logger(
        subsystem: subsystem,
        category: "diagnostics"
    )

    /// Messages are sanitised by `PrivacySanitizer` before reaching this
    /// point, so `.public` is deliberate: an export is useless if every
    /// field renders as `<private>`.
    static func log(_ level: DiagnosticLevel, _ message: String) {
        switch level {
        case .info:
            diagnostics.info("\(message, privacy: .public)")
        case .success:
            diagnostics.notice("\(message, privacy: .public)")
        case .warning:
            diagnostics.warning("\(message, privacy: .public)")
        case .error:
            diagnostics.error("\(message, privacy: .public)")
        }
    }
}
