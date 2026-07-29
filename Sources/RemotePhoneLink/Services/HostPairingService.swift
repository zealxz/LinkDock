import Darwin
import Foundation
import Network

final class HostPairingService: @unchecked Sendable {
    typealias PairedHandler = @Sendable (HostPairedDevice) -> Void

    private let queue = DispatchQueue(label: "com.local.remotephonelink.host-pairing")
    private let lock = NSLock()
    private var listener: NWListener?
    private var invitation: HostPairingInvitation?
    private var timeoutTask: Task<Void, Never>?
    private var pairedHandler: PairedHandler?
    private var acceptedPhoneID: String?

    func start(onPaired: @escaping PairedHandler) async throws -> HostPairingInvitation {
        cancel()

        guard let host = LANAddressProvider.privateIPv4Address() else {
            throw HostPairingError.noPrivateNetwork
        }

        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        let _: Void = try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            let gate = ListenerReadinessGate(continuation: continuation)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    gate.succeed()
                case let .failed(error):
                    gate.fail(HostPairingError.listenerFailed(error.localizedDescription))
                case .cancelled:
                    gate.fail(CancellationError())
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        guard let listenerPort = listener.port else {
            listener.cancel()
            throw HostPairingError.listenerFailed("系统没有分配监听端口")
        }

        let invitation = HostPairingInvitation(
            id: UUID(),
            macID: HostPairingStore.macIdentity(),
            macName: Host.current().localizedName ?? "这台 Mac",
            host: host,
            port: listenerPort.rawValue,
            secret: HostPairingCrypto.randomSecret(),
            expiresAt: Date().addingTimeInterval(HostPairingCrypto.invitationLifetime)
        )

        lock.withLock {
            self.listener = listener
            self.invitation = invitation
            pairedHandler = onPaired
            acceptedPhoneID = nil
        }
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(HostPairingCrypto.invitationLifetime))
            self?.expire(invitationID: invitation.id)
        }
        return invitation
    }

    func cancel() {
        let resources = lock.withLock { () -> (NWListener?, Task<Void, Never>?) in
            let resources = (listener, timeoutTask)
            listener = nil
            invitation = nil
            timeoutTask = nil
            pairedHandler = nil
            acceptedPhoneID = nil
            return resources
        }
        resources.0?.cancel()
        resources.1?.cancel()
    }

    private func expire(invitationID: UUID) {
        let shouldCancel = lock.withLock {
            invitation?.id == invitationID && acceptedPhoneID == nil
        }
        if shouldCancel { cancel() }
    }

    private func handle(_ connection: NWConnection) {
        guard let invitation = lock.withLock({ self.invitation }),
              invitation.expiresAt > .now
        else {
            connection.cancel()
            return
        }

        connection.start(queue: queue)
        receiveLine(from: connection, accumulated: Data()) { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success(data):
                process(data, from: connection, invitation: invitation)
            case .failure:
                connection.cancel()
            }
        }
    }

    private func process(
        _ data: Data,
        from connection: NWConnection,
        invitation: HostPairingInvitation
    ) {
        do {
            guard invitation.expiresAt > .now else {
                throw HostPairingError.invitationExpired
            }
            let request = try JSONDecoder().decode(HostPairingRequest.self, from: data)
            let invitationID = invitation.id.uuidString.lowercased()
            let macID = invitation.macID.uuidString.lowercased()
            let phoneID = request.phoneID.lowercased()

            guard request.version == HostPairingCrypto.protocolVersion,
                  request.invitationID.lowercased() == invitationID,
                  phoneID.range(of: #"^[a-f0-9]{12}$"#, options: .regularExpression) != nil,
                  !request.phoneName.isEmpty,
                  request.phoneName.count <= 64,
                  let nonce = Data(base64URLString: request.nonce), nonce.count == 16,
                  let proof = Data(base64URLString: request.proof), proof.count == 32
            else {
                throw HostPairingError.invalidRequest
            }

            let canonicalRequest = HostPairingCrypto.requestCanonicalData(
                invitationID: invitationID,
                phoneID: phoneID,
                nonce: request.nonce
            )
            guard HostPairingCrypto.isValid(
                code: proof,
                for: canonicalRequest,
                secret: invitation.secret
            ) else {
                throw HostPairingError.authenticationFailed
            }

            let accepted = lock.withLock { () -> Bool in
                guard acceptedPhoneID == nil else { return false }
                acceptedPhoneID = phoneID
                return true
            }
            guard accepted else { throw HostPairingError.authenticationFailed }

            try HostPairingStore.save(
                phoneID: phoneID,
                phoneName: request.phoneName,
                secret: invitation.secret
            )

            let responseData = HostPairingCrypto.responseCanonicalData(
                invitationID: invitationID,
                phoneID: phoneID,
                nonce: request.nonce,
                macID: macID
            )
            let response = HostPairingResponse(
                version: HostPairingCrypto.protocolVersion,
                status: "paired",
                macID: macID,
                proof: HostPairingCrypto.authenticationCode(
                    for: responseData,
                    secret: invitation.secret
                ).base64URLString
            )
            var encoded = try JSONEncoder().encode(response)
            encoded.append(0x0A)
            connection.send(content: encoded, completion: .contentProcessed { [weak self] _ in
                connection.cancel()
                self?.finishPairing(phoneID: phoneID, phoneName: request.phoneName)
            })
        } catch {
            connection.cancel()
            lock.withLock {
                if acceptedPhoneID == requestPhoneIDIfDecodable(from: data) {
                    acceptedPhoneID = nil
                }
            }
        }
    }

    private func finishPairing(phoneID: String, phoneName: String) {
        let resources = lock.withLock {
            () -> (NWListener?, Task<Void, Never>?, PairedHandler?) in
            let resources = (listener, timeoutTask, pairedHandler)
            listener = nil
            invitation = nil
            timeoutTask = nil
            pairedHandler = nil
            return resources
        }
        resources.0?.cancel()
        resources.1?.cancel()
        resources.2?(HostPairedDevice(
            id: phoneID,
            name: phoneName,
            pairedAt: .now,
            lastSeenAt: nil
        ))
    }

    private func receiveLine(
        from connection: NWConnection,
        accumulated: Data,
        completion: @escaping @Sendable (Result<Data, Error>) -> Void
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4_096) {
            [weak self] content, _, isComplete, error in
            guard let self else { return }
            if let error {
                completion(.failure(error))
                return
            }

            var next = accumulated
            if let content { next.append(content) }
            if next.count > 16_384 {
                completion(.failure(HostPairingError.invalidRequest))
                return
            }
            if let newline = next.firstIndex(of: 0x0A) {
                completion(.success(Data(next[..<newline])))
                return
            }
            if isComplete {
                completion(.failure(HostPairingError.invalidRequest))
                return
            }
            receiveLine(from: connection, accumulated: next, completion: completion)
        }
    }

    private func requestPhoneIDIfDecodable(from data: Data) -> String? {
        try? JSONDecoder().decode(HostPairingRequest.self, from: data).phoneID.lowercased()
    }
}

private final class ListenerReadinessGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func succeed() {
        resume(with: .success(()))
    }

    func fail(_ error: Error) {
        resume(with: .failure(error))
    }

    private func resume(with result: Result<Void, Error>) {
        let continuationToResume = lock.withLock {
            let value = self.continuation
            self.continuation = nil
            return value
        }
        continuationToResume?.resume(with: result)
    }
}

private enum LANAddressProvider {
    static func privateIPv4Address() -> String? {
        var firstAddress: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&firstAddress) == 0, let firstAddress else { return nil }
        defer { freeifaddrs(firstAddress) }

        var candidates: [(rank: Int, address: String)] = []
        var pointer: UnsafeMutablePointer<ifaddrs>? = firstAddress
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            guard let socketAddress = current.pointee.ifa_addr,
                  socketAddress.pointee.sa_family == UInt8(AF_INET)
            else { continue }

            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0
            else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                socketAddress,
                socklen_t(socketAddress.pointee.sa_len),
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            ) == 0 else { continue }

            let address = String(
                decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
                as: UTF8.self
            )
            guard isPrivateIPv4(address) else { continue }
            let interface = String(cString: current.pointee.ifa_name)
            let rank = interface == "en0" ? 0 : (interface.hasPrefix("en") ? 1 : 2)
            candidates.append((rank, address))
        }
        return candidates.sorted { $0.rank < $1.rank }.first?.address
    }

    private static func isPrivateIPv4(_ address: String) -> Bool {
        let octets = address.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return false }
        if octets[0] == 10 { return true }
        if octets[0] == 192 && octets[1] == 168 { return true }
        return octets[0] == 172 && (16...31).contains(octets[1])
    }
}
