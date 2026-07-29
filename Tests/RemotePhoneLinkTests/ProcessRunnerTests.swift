import Foundation
import Testing
@testable import RemotePhoneLink

@Suite("子进程执行")
struct ProcessRunnerTests {
    @Test("参数不会经过 shell 插值")
    func capturesOutputWithoutShellInterpolation() async throws {
        let runner = ProcessRunner()
        let result = try await runner.run(
            executable: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["%s", "literal $(uname)"],
            environment: ProcessInfo.processInfo.environment,
            timeout: 2
        )

        #expect(result.exitCode == 0)
        #expect(result.output == "literal $(uname)")
    }
}
