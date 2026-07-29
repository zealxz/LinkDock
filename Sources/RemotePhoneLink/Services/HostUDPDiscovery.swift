import Darwin
import Foundation

/// Parses one UDP discovery reply into a connectable endpoint.
/// Kept as a pure function so the wire format stays locked by tests.
enum HostUDPDiscoveryParser {
    static func endpoint(fromResponse data: Data, host: String) -> HostServiceEndpoint? {
        guard !host.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["proto"] as? Int == 1,
              let id = json["id"] as? String,
              id.range(of: #"^[a-f0-9]{12}$"#, options: .regularExpression) != nil,
              let port = json["port"] as? Int,
              (1...65_535).contains(port)
        else { return nil }
        // The Host advertises the same service name over NSD, so a later
        // quick mDNS re-resolve keeps working for UDP-discovered devices.
        let serviceName = (json["name"] as? String).flatMap { name in
            name.isEmpty || name.count > 63 ? nil : name
        } ?? "RemotePhone-Android-\(id.suffix(6))"
        return HostServiceEndpoint(
            serviceName: serviceName,
            host: host,
            port: UInt16(port)
        )
    }
}

/// Subnet-broadcast discovery fallback for the Android Host.
///
/// NSD/mDNS fails silently on several Android builds and on routers that
/// filter multicast. When the Bonjour browse returns nothing, one small
/// UDP probe is broadcast; every listening Host answers with the same
/// non-sensitive status fields its mDNS TXT record already exposes. All
/// replies still go through the normal mutual authentication before any
/// device is shown as trusted.
final class HostUDPDiscovery: @unchecked Sendable {
    static let probePort: UInt16 = 38_474
    static let probePayload = Data("RPLDISC1".utf8)

    func probe(timeoutSeconds: Double = 1.0) async -> [HostServiceEndpoint] {
        await Task.detached(priority: .userInitiated) {
            Self.blockingProbe(timeoutSeconds: timeoutSeconds)
        }.value
    }

    private static func blockingProbe(timeoutSeconds: Double) -> [HostServiceEndpoint] {
        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard descriptor >= 0 else { return [] }
        defer { Darwin.close(descriptor) }

        var enable: Int32 = 1
        _ = setsockopt(
            descriptor,
            SOL_SOCKET,
            SO_BROADCAST,
            &enable,
            socklen_t(MemoryLayout<Int32>.size)
        )

        var destination = sockaddr_in()
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = HostUDPDiscovery.probePort.bigEndian
        destination.sin_addr = in_addr(s_addr: INADDR_BROADCAST.bigEndian)
        let sent = withUnsafePointer(to: &destination) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                probePayload.withUnsafeBytes { payload in
                    sendto(
                        descriptor,
                        payload.baseAddress,
                        payload.count,
                        0,
                        address,
                        socklen_t(MemoryLayout<sockaddr_in>.size)
                    )
                }
            }
        }
        guard sent == probePayload.count else { return [] }

        var endpoints: [HostServiceEndpoint] = []
        var seenHosts = Set<String>()
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var buffer = [UInt8](repeating: 0, count: 2048)

        while true {
            let remainingMs = Int32(deadline.timeIntervalSinceNow * 1_000)
            guard remainingMs > 0 else { break }
            var pollEntry = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let pollResult = Darwin.poll(&pollEntry, 1, remainingMs)
            if pollResult == 0 { break }
            if pollResult < 0 {
                if errno == EINTR { continue }
                break
            }

            var sender = sockaddr_storage()
            var senderLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let received = withUnsafeMutablePointer(to: &sender) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                    buffer.withUnsafeMutableBytes { raw in
                        recvfrom(
                            descriptor,
                            raw.baseAddress,
                            raw.count,
                            0,
                            address,
                            &senderLength
                        )
                    }
                }
            }
            guard received > 0 else { continue }

            var hostBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            let host: String? = withUnsafePointer(to: &sender) { pointer in
                pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { address in
                    guard address.pointee.sin_family == sa_family_t(AF_INET) else {
                        return nil
                    }
                    var ipv4 = address.pointee.sin_addr
                    guard inet_ntop(
                        AF_INET,
                        &ipv4,
                        &hostBuffer,
                        socklen_t(INET_ADDRSTRLEN)
                    ) != nil else { return nil }
                    let bytes = hostBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                    return String(decoding: bytes, as: UTF8.self)
                }
            }
            guard let host, !seenHosts.contains(host) else { continue }

            var response = Data(buffer.prefix(received))
            if response.last == 0x0A {
                response.removeLast()
            }
            if let endpoint = HostUDPDiscoveryParser.endpoint(
                fromResponse: response,
                host: host
            ) {
                seenHosts.insert(host)
                endpoints.append(endpoint)
            }
        }
        return endpoints
    }
}
