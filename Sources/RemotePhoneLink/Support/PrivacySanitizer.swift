import Foundation

enum PrivacySanitizer {
    static func log(_ text: String) -> String {
        var sanitized = text

        if let expression = try? NSRegularExpression(pattern: #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#) {
            let range = NSRange(sanitized.startIndex..., in: sanitized)
            sanitized = expression.stringByReplacingMatches(
                in: sanitized,
                range: range,
                withTemplate: "***.***.***.***"
            )
        }

        if let expression = try? NSRegularExpression(pattern: #"\b[A-Za-z0-9]{8,}\b"#) {
            let range = NSRange(sanitized.startIndex..., in: sanitized)
            sanitized = expression.stringByReplacingMatches(
                in: sanitized,
                range: range,
                withTemplate: "••••••"
            )
        }

        return sanitized
    }

    static func serial(_ serial: String) -> String {
        guard serial.count > 6 else { return "••••" }
        return "\(serial.prefix(2))••••\(serial.suffix(2))"
    }
}
