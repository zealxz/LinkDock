import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("诊断报告生成")
struct DiagnosticReportBuilderTests {
    @Test("报告包含环境、应用日志与系统日志三段")
    func assemblesAllSections() {
        let report = DiagnosticReportBuilder.reportText(
            environment: ["macOS": "26.4", "架构": "arm64"],
            entries: [
                DiagnosticEntry(
                    level: .warning,
                    message: "投屏进程中断",
                    date: Date(timeIntervalSinceReferenceDate: 700_000)
                ),
            ],
            osLogLines: ["2026-07-26T00:00:00Z [diagnostics] 会话已恢复"],
            generatedAt: Date(timeIntervalSinceReferenceDate: 700_100)
        )
        #expect(report.contains("== 运行环境 =="))
        #expect(report.contains("macOS: 26.4"))
        #expect(report.contains("架构: arm64"))
        #expect(report.contains("[warning]"))
        #expect(report.contains("投屏进程中断"))
        #expect(report.contains("会话已恢复"))
    }

    @Test("空数据用占位文本而不是空段落")
    func emptySectionsUsePlaceholders() {
        let report = DiagnosticReportBuilder.reportText(
            environment: [:],
            entries: [],
            osLogLines: []
        )
        #expect(report.contains("（暂无记录）"))
        #expect(report.contains("（本进程没有可导出的统一日志）"))
    }

    @Test("环境快照包含系统与架构字段")
    func environmentSnapshotHasCoreFields() {
        let snapshot = DiagnosticReportBuilder.environmentSnapshot()
        #expect(snapshot["macOS"]?.isEmpty == false)
        #expect(snapshot["架构"] == "arm64" || snapshot["架构"] == "x86_64")
    }
}
