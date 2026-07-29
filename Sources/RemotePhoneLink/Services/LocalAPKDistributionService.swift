import Darwin
import Foundation
import Network

enum LocalAPKDistributionError: LocalizedError {
    case packageUnavailable
    case emptyPackage
    case noLocalAddress
    case listenerUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .packageUnavailable:
            "本机安装包未随桌面应用一起安装，请重新运行本地安装器。"
        case .emptyPackage:
            "手机端安装包为空，无法创建本地安装二维码。"
        case .noLocalAddress:
            "没有找到可供手机访问的本机局域网地址，请先连接 Wi-Fi。"
        case let .listenerUnavailable(message):
            "无法启动本地安装通道：\(message)"
        }
    }
}

/// A short-lived HTTP endpoint used only to get the companion APK onto a
/// phone without asking the user to reconnect USB. The random path is a
/// download capability, not an authentication channel; pairing remains a
/// separate, encrypted confirmation step.
final class LocalAPKDistributionService: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.remotephonelink.host-installer")
    private let lock = NSLock()
    private var listener: NWListener?

    deinit {
        stop()
    }

    func start(
        packageURL: URL,
        validFor duration: TimeInterval = 10 * 60
    ) async throws -> HostInstallerInvitation {
        guard FileManager.default.fileExists(atPath: packageURL.path) else {
            throw LocalAPKDistributionError.packageUnavailable
        }
        let package = try Data(contentsOf: packageURL, options: .mappedIfSafe)
        guard !package.isEmpty else { throw LocalAPKDistributionError.emptyPackage }

        let address = try LocalNetworkAddressResolver.preferredIPv4()
        let token = HostPairingCrypto.randomBytes(count: 32).base64URLString
        let expiry = Date().addingTimeInterval(duration)
        let requestPath = "/host/\(token)/RemotePhoneHost.apk"

        stop()

        let listener: NWListener
        do {
            // The QR intentionally contains the Wi-Fi IPv4 address because
            // Android camera/browser handoff is most reliable on local IPv4.
            // On this macOS release `.tcp` may otherwise create an IPv6-only
            // wildcard listener, leaving the printed IPv4 URL unreachable.
            let parameters = NWParameters.tcp
            if let options = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
                options.version = .v4
            }
            listener = try NWListener(using: parameters, on: .any)
        } catch {
            throw LocalAPKDistributionError.listenerUnavailable(error.localizedDescription)
        }

        listener.newConnectionHandler = { [weak self] connection in
            self?.serve(
                connection,
                expectedPath: requestPath,
                package: package,
                expiresAt: expiry
            )
        }

        let port: UInt16
        do {
            port = try await start(listener)
        } catch {
            listener.cancel()
            throw error
        }

        lock.withLock {
            self.listener = listener
        }

        guard let url = URL(string: "http://\(address):\(port)\(requestPath)") else {
            listener.cancel()
            lock.withLock { self.listener = nil }
            throw LocalAPKDistributionError.listenerUnavailable("本地下载地址无效")
        }

        return HostInstallerInvitation(
            id: UUID(),
            url: url,
            expiresAt: expiry,
            packageSize: package.count
        )
    }

    func stop() {
        let activeListener = lock.withLock { () -> NWListener? in
            let value = listener
            listener = nil
            return value
        }
        activeListener?.cancel()
    }

    private func start(_ listener: NWListener) async throws -> UInt16 {
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<UInt16, Error>) in
            let gate = InstallerListenerGate(continuation: continuation)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard let port = listener.port else {
                        gate.fail(LocalAPKDistributionError.listenerUnavailable("系统没有分配端口"))
                        return
                    }
                    gate.succeed(port.rawValue)
                case let .failed(error):
                    gate.fail(LocalAPKDistributionError.listenerUnavailable(error.localizedDescription))
                case .cancelled:
                    gate.fail(LocalAPKDistributionError.listenerUnavailable("安装通道已取消"))
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func serve(
        _ connection: NWConnection,
        expectedPath: String,
        package: Data,
        expiresAt: Date
    ) {
        connection.start(queue: queue)
        receiveRequest(
            on: connection,
            expectedPath: expectedPath,
            package: package,
            expiresAt: expiresAt,
            accumulated: Data()
        )
    }

    private func receiveRequest(
        on connection: NWConnection,
        expectedPath: String,
        package: Data,
        expiresAt: Date,
        accumulated: Data
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4_096) {
            [weak self] content, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }

            var request = accumulated
            if let content { request.append(content) }
            guard request.count <= 16_384 else {
                self.respond(on: connection, status: "413 Payload Too Large")
                return
            }

            let boundary = Data([13, 10, 13, 10])
            guard let headerRange = request.range(of: boundary) else {
                if isComplete {
                    self.respond(on: connection, status: "400 Bad Request")
                } else {
                    self.receiveRequest(
                        on: connection,
                        expectedPath: expectedPath,
                        package: package,
                        expiresAt: expiresAt,
                        accumulated: request
                    )
                }
                return
            }

            let header = String(decoding: request[..<headerRange.lowerBound], as: UTF8.self)
            let requestLine = header.split(whereSeparator: \.isNewline).first
            let parts = requestLine?.split(separator: " ", maxSplits: 2) ?? []
            let requestedPath = parts.count > 1
                ? String(parts[1].split(separator: "?", maxSplits: 1).first ?? "")
                : ""

            guard parts.first == "GET", requestedPath == expectedPath else {
                self.respond(on: connection, status: "404 Not Found")
                return
            }
            guard Date() < expiresAt else {
                self.respond(on: connection, status: "410 Gone")
                return
            }
            self.respond(on: connection, package: package)
        }
    }

    private func respond(on connection: NWConnection, package: Data? = nil, status: String = "200 OK") {
        let isSuccess = package != nil && status == "200 OK"
        let header: String
        if let package, isSuccess {
            header = [
                "HTTP/1.1 200 OK",
                "Content-Type: application/vnd.android.package-archive",
                "Content-Length: \(package.count)",
                "Content-Disposition: attachment; filename=\"RemotePhoneHost.apk\"",
                "Cache-Control: no-store, max-age=0",
                "X-Content-Type-Options: nosniff",
                "Connection: close",
                "",
                "",
            ].joined(separator: "\r\n")
        } else {
            header = [
                "HTTP/1.1 \(status)",
                "Content-Length: 0",
                "Cache-Control: no-store, max-age=0",
                "Connection: close",
                "",
                "",
            ].joined(separator: "\r\n")
        }

        connection.send(
            content: Data(header.utf8),
            completion: .contentProcessed { error in
                guard error == nil, let package, isSuccess else {
                    connection.cancel()
                    return
                }
                connection.send(
                    content: package,
                    contentContext: .finalMessage,
                    isComplete: true,
                    completion: .contentProcessed { _ in connection.cancel() }
                )
            }
        )
    }
}

private enum LocalNetworkAddressResolver {
    static func preferredIPv4() throws -> String {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else {
            throw LocalAPKDistributionError.noLocalAddress
        }
        defer { freeifaddrs(first) }

        var candidates: [(address: String, priority: Int)] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let item = cursor {
            defer { cursor = item.pointee.ifa_next }
            guard let socketAddress = item.pointee.ifa_addr,
                  socketAddress.pointee.sa_family == UInt8(AF_INET)
            else { continue }

            let flags = item.pointee.ifa_flags
            guard flags & UInt32(IFF_UP) != 0,
                  flags & UInt32(IFF_LOOPBACK) == 0
            else { continue }

            var address = socketAddress.pointee
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                &address,
                socklen_t(socketAddress.pointee.sa_len),
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }

            let value = String(
                decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
                as: UTF8.self
            )
            guard !value.hasPrefix("169.254.") else { continue }
            let name = String(cString: item.pointee.ifa_name)
            candidates.append((value, priority: interfacePriority(name)))
        }

        guard let candidate = candidates.sorted(by: {
            $0.priority == $1.priority ? $0.address < $1.address : $0.priority < $1.priority
        }).first else {
            throw LocalAPKDistributionError.noLocalAddress
        }
        return candidate.address
    }

    private static func interfacePriority(_ name: String) -> Int {
        if name == "en0" { return 0 }
        if name == "en1" { return 1 }
        if name.hasPrefix("en") { return 2 }
        if name.hasPrefix("bridge") { return 20 }
        return 10
    }
}

private final class InstallerListenerGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UInt16, Error>?

    init(continuation: CheckedContinuation<UInt16, Error>) {
        self.continuation = continuation
    }

    func succeed(_ port: UInt16) { resume(.success(port)) }
    func fail(_ error: Error) { resume(.failure(error)) }

    private func resume(_ result: Result<UInt16, Error>) {
        let value = lock.withLock {
            let value = continuation
            continuation = nil
            return value
        }
        value?.resume(with: result)
    }
}
