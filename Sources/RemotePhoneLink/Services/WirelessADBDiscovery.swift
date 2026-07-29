import Foundation

struct WirelessADBEndpoint: Equatable, Sendable {
    let serviceName: String
    let host: String
    let port: Int

    var address: String { "\(host):\(port)" }
}

enum WirelessADBDiscoveryParser {
    static let serviceType = "_adb-tls-connect._tcp"

    static func serviceNames(from output: String) -> [String] {
        let marker = "\(serviceType)."
        var names: [String] = []

        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let text = String(line)
            guard text.contains(" Add "),
                  let markerRange = text.range(of: marker)
            else { continue }

            let name = text[markerRange.upperBound...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.hasPrefix("adb-"), !names.contains(name) else { continue }
            names.append(name)
        }
        return names
    }

    static func endpoint(from output: String, serviceName: String) -> WirelessADBEndpoint? {
        let destinationMarker = " can be reached at "

        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let text = String(line)
            guard text.contains(serviceName),
                  let destinationRange = text.range(of: destinationMarker)
            else { continue }

            var destination = String(text[destinationRange.upperBound...])
            if let interfaceRange = destination.range(of: " (interface ") {
                destination = String(destination[..<interfaceRange.lowerBound])
            }
            destination = destination.trimmingCharacters(in: .whitespacesAndNewlines)

            guard let separator = destination.lastIndex(of: ":"),
                  let port = Int(destination[destination.index(after: separator)...]),
                  (1...65535).contains(port)
            else { continue }

            let host = String(destination[..<separator])
            guard !host.isEmpty else { continue }
            return WirelessADBEndpoint(serviceName: serviceName, host: host, port: port)
        }
        return nil
    }
}

protocol WirelessADBDiscovering: Sendable {
    func discover() async throws -> [WirelessADBEndpoint]
}

/// Discovers Android 11+ Wireless Debugging services through macOS Bonjour.
///
/// Platform-Tools may fail to enumerate mDNS services on some macOS/network
/// combinations even while Bonjour itself sees them. `/usr/bin/dns-sd` is a
/// stable system client for the same native service and lets us resolve the
/// dynamic TLS port without guessing or scanning the LAN.
final class WirelessADBDiscovery: WirelessADBDiscovering, @unchecked Sendable {
    private let runner: ProcessRunning
    private let executable = URL(fileURLWithPath: "/usr/bin/dns-sd")

    init(runner: ProcessRunning = ProcessRunner()) {
        self.runner = runner
    }

    func discover() async throws -> [WirelessADBEndpoint] {
        let browseOutput = try await capture([
            "-B", WirelessADBDiscoveryParser.serviceType, "local.",
        ], for: .seconds(2))
        let names = WirelessADBDiscoveryParser.serviceNames(from: browseOutput)

        var endpoints: [WirelessADBEndpoint] = []
        for name in names {
            let resolveOutput = try await capture([
                "-L", name, WirelessADBDiscoveryParser.serviceType, "local.",
            ], for: .seconds(1))
            if let endpoint = WirelessADBDiscoveryParser.endpoint(
                from: resolveOutput,
                serviceName: name
            ) {
                endpoints.append(endpoint)
            }
        }
        return endpoints
    }

    private func capture(_ arguments: [String], for duration: Duration) async throws -> String {
        let process = try runner.launch(
            executable: executable,
            arguments: arguments,
            environment: ProcessInfo.processInfo.environment
        )

        try? await Task.sleep(for: duration)
        process.terminate()
        let result = await process.waitForExit()
        return result.combinedOutput
    }
}
