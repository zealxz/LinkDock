import Foundation

enum HostLocalDiscoveryParser {
    static let serviceType = "_remotephonelink._tcp"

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
            guard !name.isEmpty, !names.contains(name) else { continue }
            names.append(name)
        }
        return names
    }

    static func endpoint(
        from output: String,
        serviceName: String
    ) -> HostServiceEndpoint? {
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
                  let port = UInt16(destination[destination.index(after: separator)...])
            else { continue }

            let host = String(destination[..<separator])
            guard !host.isEmpty else { continue }
            return HostServiceEndpoint(
                serviceName: serviceName,
                host: host,
                port: port
            )
        }
        return nil
    }
}
