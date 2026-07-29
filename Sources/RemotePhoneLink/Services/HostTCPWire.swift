import Darwin
import Foundation

/// A single inbound protocol message: either a UTF-8 JSON line or a binary
/// media frame envelope (video `0x01` / audio `0x02`) from the negotiated
/// binary capabilities.
enum HostWireMessage: Sendable {
    case line(Data)
    case binaryFrame(marker: UInt8, counter: UInt64, ciphertext: Data)
}

/// A small, line-oriented TCP transport for the local Android Host protocol.
///
/// The product is intentionally usable as a locally installed launcher on
/// this Mac. On recent macOS versions, `NWConnection` can remain in
/// `preparing` for an unbundled local launcher even though ordinary BSD TCP is
/// allowed. This transport uses the same system resolver and normal TCP
/// sockets as `nc`, while retaining bounded reads, cancellation, and the
/// encrypted protocol above it.
final class HostTCPWire: @unchecked Sendable {
    private static let defaultMaximumLineBytes = 8 * 1024 * 1024
    private static let connectTimeoutMilliseconds: Int32 = 2_000
    private static let receiveBufferBytes: Int = 256 * 1024
    private static let socketReceiveBufferBytes: Int32 = 512 * 1024
    /// A session that produces no bytes for this long is considered dead.
    /// Active sessions always carry heartbeats (≤1.5 s) or keepalives (2 s),
    /// so this only fires for leaked wires whose owner forgot to close them —
    /// preventing a read thread from being pinned forever.
    private static let idleTimeoutSeconds = 60

    private let host: String
    private let port: UInt16
    private let stateLock = NSLock()
    private let sendLock = NSLock()
    private let readLock = NSLock()
    private var socketDescriptor: Int32 = -1
    private var isClosed = false
    private var pendingReadBuffer = Data()

    init(endpoint: HostServiceEndpoint) throws {
        guard endpoint.port > 0 else {
            throw HostDiscoveryError.connectionFailed("端口无效")
        }
        host = endpoint.host
        port = endpoint.port
    }

    func start() async throws {
        try await Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else {
                throw HostDiscoveryError.connectionFailed("连接对象已释放")
            }
            try self.connect()
        }.value
    }

    func sendLine(_ data: Data) async throws {
        var payload = data
        payload.append(0x0A)
        try await Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else {
                throw HostDiscoveryError.connectionFailed("连接对象已释放")
            }
            try self.sendAll(payload)
        }.value
    }

    func receiveLine(maximumBytes: Int = HostTCPWire.defaultMaximumLineBytes) async throws -> Data {
        try await Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else {
                throw HostDiscoveryError.connectionFailed("连接对象已释放")
            }
            return try self.receiveLineBlocking(maximumBytes: maximumBytes)
        }.value
    }

    /// Receives the next message, transparently handling both JSON lines and
    /// binary video frame envelopes (`0x01 | u32 len | u64 counter | bytes`).
    func receiveMessage(
        maximumBytes: Int = HostTCPWire.defaultMaximumLineBytes
    ) async throws -> HostWireMessage {
        try await Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else {
                throw HostDiscoveryError.connectionFailed("连接对象已释放")
            }
            return try self.receiveMessageBlocking(maximumBytes: maximumBytes)
        }.value
    }

    func close() {
        let descriptor = stateLock.withLock { () -> Int32 in
            isClosed = true
            let value = socketDescriptor
            socketDescriptor = -1
            return value
        }
        guard descriptor >= 0 else { return }
        Darwin.shutdown(descriptor, SHUT_RDWR)
        Darwin.close(descriptor)
    }

    private func connect() throws {
        var hints = addrinfo(
            ai_flags: AI_ADDRCONFIG,
            ai_family: AF_UNSPEC,
            ai_socktype: SOCK_STREAM,
            ai_protocol: IPPROTO_TCP,
            ai_addrlen: 0,
            ai_canonname: nil,
            ai_addr: nil,
            ai_next: nil
        )
        var addresses: UnsafeMutablePointer<addrinfo>?
        let resolutionStatus = getaddrinfo(host, String(port), &hints, &addresses)
        guard resolutionStatus == 0, let firstAddress = addresses else {
            throw HostDiscoveryError.connectionFailed(
                resolutionStatus == 0
                    ? "没有可用的局域网地址"
                    : "无法解析手机的局域网地址"
            )
        }
        defer { freeaddrinfo(firstAddress) }

        // Android Host listens on IPv4. Prefer it over a stale or scope-less
        // IPv6 link-local answer so a failed first candidate cannot delay the
        // reachable endpoint until the overall connection timeout expires.
        var lastError = "手机暂时无法通过局域网连接，请确认两端保持在同一 Wi-Fi"
        for preferredFamily in [AF_INET, AF_INET6] {
            var cursor: UnsafeMutablePointer<addrinfo>? = firstAddress
            while let candidate = cursor {
                let address = candidate.pointee
                cursor = address.ai_next
                guard address.ai_family == preferredFamily else { continue }

                let descriptor = socket(
                    address.ai_family,
                    address.ai_socktype,
                    address.ai_protocol
                )
                guard descriptor >= 0 else {
                    lastError = systemErrorDescription()
                    continue
                }

                var noSignalPipe: Int32 = 1
                _ = setsockopt(
                    descriptor,
                    SOL_SOCKET,
                    SO_NOSIGPIPE,
                    &noSignalPipe,
                    socklen_t(MemoryLayout<Int32>.size)
                )

                if tryConnect(descriptor, address: address) {
                    // Increase socket receive buffer to reduce syscall
                    // frequency when the phone pushes 30 FPS video at high
                    // bitrate. TCP_NODELAY ensures command latency stays low.
                    var rcvBuf = HostTCPWire.socketReceiveBufferBytes
                    _ = setsockopt(
                        descriptor,
                        SOL_SOCKET,
                        SO_RCVBUF,
                        &rcvBuf,
                        socklen_t(MemoryLayout<Int32>.size)
                    )
                    var noDelay: Int32 = 1
                    _ = setsockopt(
                        descriptor,
                        IPPROTO_TCP,
                        TCP_NODELAY,
                        &noDelay,
                        socklen_t(MemoryLayout<Int32>.size)
                    )

                    let installed = stateLock.withLock { () -> Bool in
                        guard !isClosed, socketDescriptor < 0 else { return false }
                        socketDescriptor = descriptor
                        return true
                    }
                    if installed {
                        return
                    }
                    Darwin.close(descriptor)
                    throw HostDiscoveryError.connectionFailed("连接已取消")
                }

                lastError = systemErrorDescription()
                Darwin.close(descriptor)
            }
        }
        throw HostDiscoveryError.connectionFailed(lastError)
    }

    private func tryConnect(_ descriptor: Int32, address: addrinfo) -> Bool {
        let originalFlags = fcntl(descriptor, F_GETFL)
        guard originalFlags >= 0 else { return false }
        guard fcntl(descriptor, F_SETFL, originalFlags | O_NONBLOCK) == 0 else { return false }
        defer { _ = fcntl(descriptor, F_SETFL, originalFlags) }

        if Darwin.connect(descriptor, address.ai_addr, address.ai_addrlen) == 0 {
            return true
        }
        guard errno == EINPROGRESS else { return false }

        var pollEntry = pollfd(
            fd: descriptor,
            events: Int16(POLLOUT),
            revents: 0
        )
        let pollResult = Darwin.poll(
            &pollEntry,
            1,
            HostTCPWire.connectTimeoutMilliseconds
        )
        guard pollResult > 0 else { return false }

        var socketError: Int32 = 0
        var socketErrorLength = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(
            descriptor,
            SOL_SOCKET,
            SO_ERROR,
            &socketError,
            &socketErrorLength
        ) == 0 else { return false }
        if socketError != 0 {
            errno = socketError
            return false
        }
        return true
    }

    private func sendAll(_ data: Data) throws {
        sendLock.lock()
        defer { sendLock.unlock() }
        let descriptor = try activeSocket()
        try data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            var offset = 0
            while offset < data.count {
                let count = Darwin.send(
                    descriptor,
                    baseAddress.advanced(by: offset),
                    data.count - offset,
                    0
                )
                if count > 0 {
                    offset += count
                    continue
                }
                if count < 0, errno == EINTR {
                    continue
                }
                throw HostDiscoveryError.connectionFailed(systemErrorDescription())
            }
        }
    }

    private func receiveLineBlocking(maximumBytes: Int) throws -> Data {
        switch try receiveMessageBlocking(maximumBytes: maximumBytes) {
        case let .line(data):
            return data
        case .binaryFrame:
            // Binary frames are only valid after the session layer has
            // negotiated them; a caller expecting a line treats one as a
            // protocol violation.
            throw HostDiscoveryError.invalidEncryptedResponse
        }
    }

    private func receiveMessageBlocking(maximumBytes: Int) throws -> HostWireMessage {
        readLock.lock()
        defer { readLock.unlock() }

        var idleSeconds = 0
        while true {
            if let message = try takeBufferedMessage(maximumBytes: maximumBytes) {
                return message
            }
            // Allow the wire header on top of the payload budget so a
            // maximum-size binary frame cannot trip the overflow guard.
            guard bufferedByteCount < maximumBytes + 16 else {
                throw HostDiscoveryError.invalidEncryptedResponse
            }

            let descriptor = try activeSocket()
            var pollEntry = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let pollResult = Darwin.poll(&pollEntry, 1, 1_000)
            if pollResult == 0 {
                idleSeconds += 1
                guard idleSeconds < HostTCPWire.idleTimeoutSeconds else {
                    throw HostDiscoveryError.connectionFailed("连接长时间没有数据，已断开")
                }
                continue
            }
            if pollResult < 0 {
                if errno == EINTR { continue }
                throw HostDiscoveryError.connectionFailed(systemErrorDescription())
            }
            if (pollEntry.revents & Int16(POLLIN)) == 0 {
                throw HostDiscoveryError.connectionFailed("手机提前关闭连接")
            }

            var buffer = [UInt8](repeating: 0, count: HostTCPWire.receiveBufferBytes)
            let count = buffer.withUnsafeMutableBytes { rawBuffer in
                Darwin.recv(descriptor, rawBuffer.baseAddress, rawBuffer.count, 0)
            }
            if count > 0 {
                idleSeconds = 0
                appendReceived(Data(buffer.prefix(count)))
                continue
            }
            if count < 0, errno == EINTR {
                continue
            }
            throw HostDiscoveryError.connectionFailed("手机提前关闭连接")
        }
    }

    private func activeSocket() throws -> Int32 {
        try stateLock.withLock {
            guard socketDescriptor >= 0, !isClosed else {
                throw HostDiscoveryError.connectionFailed("连接已关闭")
            }
            return socketDescriptor
        }
    }

    private func takeBufferedMessage(maximumBytes: Int) throws -> HostWireMessage? {
        try stateLock.withLock {
            guard let first = pendingReadBuffer.first else { return nil }
            if first == HostBinaryVideoProtocol.frameMarker
                || first == HostBinaryAudioProtocol.frameMarker {
                let headerBytes = 5
                guard pendingReadBuffer.count >= headerBytes else { return nil }
                let start = pendingReadBuffer.startIndex
                let lengthRange = pendingReadBuffer.index(start, offsetBy: 1)
                    ..< pendingReadBuffer.index(start, offsetBy: headerBytes)
                let payloadLength = pendingReadBuffer[lengthRange]
                    .reduce(0) { ($0 << 8) | Int($1) }
                // Payload must hold the 8-byte counter plus a non-empty
                // AES-GCM ciphertext (16-byte tag minimum).
                guard payloadLength > 24, payloadLength <= maximumBytes else {
                    throw HostDiscoveryError.invalidEncryptedResponse
                }
                guard pendingReadBuffer.count >= headerBytes + payloadLength else {
                    return nil
                }
                let payloadStart = pendingReadBuffer.index(start, offsetBy: headerBytes)
                let counterEnd = pendingReadBuffer.index(payloadStart, offsetBy: 8)
                let payloadEnd = pendingReadBuffer.index(payloadStart, offsetBy: payloadLength)
                let counter = pendingReadBuffer[payloadStart..<counterEnd]
                    .reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                let ciphertext = Data(pendingReadBuffer[counterEnd..<payloadEnd])
                pendingReadBuffer = Data(pendingReadBuffer[payloadEnd...])
                return .binaryFrame(marker: first, counter: counter, ciphertext: ciphertext)
            }
            guard let newline = pendingReadBuffer.firstIndex(of: 0x0A) else { return nil }
            let line = Data(pendingReadBuffer[..<newline])
            let nextIndex = pendingReadBuffer.index(after: newline)
            pendingReadBuffer = Data(pendingReadBuffer[nextIndex...])
            return .line(line)
        }
    }

    private var bufferedByteCount: Int {
        stateLock.withLock { pendingReadBuffer.count }
    }

    private func appendReceived(_ data: Data) {
        stateLock.withLock {
            pendingReadBuffer.append(data)
        }
    }

    private func systemErrorDescription() -> String {
        switch errno {
        case EINPROGRESS, ETIMEDOUT, EHOSTUNREACH, ENETUNREACH, ECONNREFUSED:
            "手机暂时无法通过局域网连接，请确认两端保持在同一 Wi-Fi"
        case EADDRNOTAVAIL:
            "当前网络无法访问手机，请检查 Wi-Fi 是否已切换"
        default:
            String(cString: strerror(errno))
        }
    }
}
