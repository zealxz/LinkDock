import Foundation

enum DiagnosticLevel: String, Sendable {
    case info
    case success
    case warning
    case error
}

struct DiagnosticEntry: Identifiable, Sendable {
    let id = UUID()
    let date: Date
    let level: DiagnosticLevel
    let message: String

    init(level: DiagnosticLevel, message: String, date: Date = .now) {
        self.level = level
        self.message = message
        self.date = date
    }
}

enum SidebarSelection: Hashable, Sendable {
    case guide
    case hostDevice(String)
    case device(String)
    case diagnostics
}
