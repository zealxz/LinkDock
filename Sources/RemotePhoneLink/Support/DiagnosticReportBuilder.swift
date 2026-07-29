import Foundation
import OSLog

/// Builds the self-service diagnostic report the owner can attach to a bug
/// report. Assembly is a pure function so its layout stays locked by tests;
/// gathering (environment, unified log) is separated for the same reason.
/// Every log line was already sanitised by `PrivacySanitizer` when written.
enum DiagnosticReportBuilder {
    static func reportText(
        environment: [String: String],
        entries: [DiagnosticEntry],
        osLogLines: [String],
        generatedAt: Date = .now
    ) -> String {
        let timestamp = ISO8601DateFormatter().string(from: generatedAt)
        var sections: [String] = []
        sections.append("LinkDock诊断报告")
        sections.append("生成时间: \(timestamp)")

        sections.append("\n== 运行环境 ==")
        for key in environment.keys.sorted() {
            sections.append("\(key): \(environment[key] ?? "")")
        }

        sections.append("\n== 应用日志（最新在前，已脱敏，共 \(entries.count) 条） ==")
        if entries.isEmpty {
            sections.append("（暂无记录）")
        }
        let entryFormatter = ISO8601DateFormatter()
        for entry in entries {
            sections.append(
                "[\(entry.level.rawValue)] \(entryFormatter.string(from: entry.date)) \(entry.message)"
            )
        }

        sections.append("\n== 系统统一日志（本进程，最近 15 分钟） ==")
        if osLogLines.isEmpty {
            sections.append("（本进程没有可导出的统一日志）")
        } else {
            sections.append(contentsOf: osLogLines)
        }
        return sections.joined(separator: "\n") + "\n"
    }

    static func environmentSnapshot(
        processInfo: ProcessInfo = .processInfo,
        bundle: Bundle = .main
    ) -> [String: String] {
        var snapshot: [String: String] = [:]
        snapshot["macOS"] = processInfo.operatingSystemVersionString
        snapshot["应用版本"] = [
            bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
        ].compactMap { $0 }.joined(separator: " / ")
        #if arch(arm64)
        snapshot["架构"] = "arm64"
        #else
        snapshot["架构"] = "x86_64"
        #endif
        snapshot["进程运行时长(秒)"] = String(Int(processInfo.systemUptime))
        return snapshot
    }

    /// Fetches this process's unified log for the export window. Only the
    /// app's own subsystem is included, so nothing from other processes and
    /// nothing unsanitised can leak into the report.
    static func recentOSLogLines(minutes: Int = 15) -> [String] {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier) else {
            return []
        }
        let start = store.position(date: Date().addingTimeInterval(-Double(minutes) * 60))
        guard let entries = try? store.getEntries(at: start) else { return [] }
        let formatter = ISO8601DateFormatter()
        var lines: [String] = []
        for entry in entries {
            guard let logEntry = entry as? OSLogEntryLog,
                  logEntry.subsystem == AppLogger.subsystem
            else { continue }
            lines.append(
                "\(formatter.string(from: logEntry.date)) [\(logEntry.category)] \(logEntry.composedMessage)"
            )
            if lines.count >= 2_000 {
                break
            }
        }
        return lines
    }
}
