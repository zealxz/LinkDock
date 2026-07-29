import Foundation

enum ADBOutputParser {
    static func devices(from output: String) -> [DeviceDescriptor] {
        output
            .split(whereSeparator: \.isNewline)
            .drop(while: { $0.hasPrefix("List of devices") })
            .compactMap(parseDeviceLine)
    }

    static func wifiAddress(from routeOutput: String) -> String? {
        let pattern = #"\bsrc\s+((?:\d{1,3}\.){3}\d{1,3})\b"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(
                  in: routeOutput,
                  range: NSRange(routeOutput.startIndex..., in: routeOutput)
              ),
              let range = Range(match.range(at: 1), in: routeOutput)
        else { return nil }

        let address = String(routeOutput[range])
        let octets = address.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else { return nil }
        return address
    }

    private static func parseDeviceLine(_ line: Substring) -> DeviceDescriptor? {
        let fields = line.split(whereSeparator: \.isWhitespace)
        guard fields.count >= 2 else { return nil }

        let serial = String(fields[0])
        guard serial != "*" else { return nil }

        let availability = DeviceAvailability(rawValue: String(fields[1])) ?? .unknown
        var properties: [String: String] = [:]
        for field in fields.dropFirst(2) {
            let pair = field.split(separator: ":", maxSplits: 1).map(String.init)
            if pair.count == 2 {
                properties[pair[0]] = pair[1]
            }
        }

        return DeviceDescriptor(
            serial: serial,
            availability: availability,
            model: properties["model"],
            product: properties["product"],
            transportID: properties["transport_id"]
        )
    }
}
