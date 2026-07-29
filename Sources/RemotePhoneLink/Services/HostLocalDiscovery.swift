import Foundation

protocol HostLocalDiscovering: Sendable {
    func discoverAuthenticatedDevices() async throws -> [AuthenticatedHostDevice]
    func perform(_ command: HostRemoteCommand, on device: AuthenticatedHostDevice) async throws
}

final class HostLocalDiscovery: HostLocalDiscovering, @unchecked Sendable {
    private let runner: ProcessRunning
    private let executable = URL(fileURLWithPath: "/usr/bin/dns-sd")
    private let authenticator: HostEndpointAuthenticator
    private let udpDiscovery = HostUDPDiscovery()

    init(
        runner: ProcessRunning = ProcessRunner(),
        defaults: UserDefaults = .standard
    ) {
        self.runner = runner
        authenticator = HostEndpointAuthenticator(defaults: defaults)
    }

    func discoverAuthenticatedDevices() async throws -> [AuthenticatedHostDevice] {
        let browseOutput = try await capture([
            "-B", HostLocalDiscoveryParser.serviceType, "local.",
        ], for: .seconds(2))
        let names = HostLocalDiscoveryParser.serviceNames(from: browseOutput)

        var endpoints: [HostServiceEndpoint] = []
        for name in names {
            let resolveOutput = try await capture([
                "-L", name, HostLocalDiscoveryParser.serviceType, "local.",
            ], for: .seconds(1))
            if let endpoint = HostLocalDiscoveryParser.endpoint(
                from: resolveOutput,
                serviceName: name
            ) {
                endpoints.append(endpoint)
            }
        }

        if endpoints.isEmpty {
            // NSD fails silently on several Android builds and multicast-
            // filtering routers drop mDNS entirely. A subnet UDP probe finds
            // the same Hosts; every reply still passes mutual authentication
            // below before a device is trusted.
            endpoints = await udpDiscovery.probe()
        }

        var devices: [AuthenticatedHostDevice] = []
        var lastAuthenticationError: Error?
        for endpoint in endpoints {
            do {
                devices.append(try await authenticator.authenticate(endpoint: endpoint))
            } catch {
                lastAuthenticationError = error
            }
        }
        if devices.isEmpty, let lastAuthenticationError {
            throw lastAuthenticationError
        }
        return devices.sorted { $0.serviceName < $1.serviceName }
    }

    func perform(
        _ command: HostRemoteCommand,
        on device: AuthenticatedHostDevice
    ) async throws {
        let endpoint = HostServiceEndpoint(
            serviceName: device.serviceName,
            host: device.host,
            port: device.port
        )
        try await authenticator.perform(command, endpoint: endpoint)
    }

    /// A fast single-shot mDNS resolve intended for reconnection scenarios.
    /// When the Android Host restarts, it may bind a new random port. This
    /// completes in at most 1 second and returns the updated endpoint for a
    /// known service name, or `nil` if the service is currently unavailable.
    func quickResolve(serviceName: String) async -> HostServiceEndpoint? {
        guard let output = try? await capture([
            "-L", serviceName, HostLocalDiscoveryParser.serviceType, "local.",
        ], for: .seconds(1)) else { return nil }
        return HostLocalDiscoveryParser.endpoint(from: output, serviceName: serviceName)
    }

    private func capture(_ arguments: [String], for duration: Duration) async throws -> String {
        let process = try runner.launch(
            executable: executable,
            arguments: arguments,
            environment: ProcessInfo.processInfo.environment
        )
        try? await Task.sleep(for: duration)
        process.terminate()
        return await process.waitForExit().combinedOutput
    }
}

private final class HostEndpointAuthenticator: @unchecked Sendable {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func authenticate(endpoint: HostServiceEndpoint) async throws -> AuthenticatedHostDevice {
        try await exchange(endpoint: endpoint, command: nil)
    }

    func perform(
        _ command: HostRemoteCommand,
        endpoint: HostServiceEndpoint
    ) async throws {
        _ = try await exchange(endpoint: endpoint, command: command)
    }

    private func exchange(
        endpoint: HostServiceEndpoint,
        command: HostRemoteCommand?
    ) async throws -> AuthenticatedHostDevice {
        let wire = try HostTCPWire(endpoint: endpoint)
        let timeoutTask = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { wire.close() }
        }
        defer {
            timeoutTask.cancel()
            wire.close()
        }

        try await wire.start()
        let statusData = try await wire.receiveLine(maximumBytes: 16_384)
        let status = try JSONDecoder().decode(HostStatusResponse.self, from: statusData)
        guard status.protocolVersion == HostPairingCrypto.protocolVersion,
              status.device.range(
                of: #"^[a-f0-9]{12}$"#,
                options: .regularExpression
              ) != nil,
              !status.commands
        else { throw HostDiscoveryError.invalidStatus }

        guard let secret = try HostPairingStore.secret(for: status.device) else {
            throw HostDiscoveryError.notPaired
        }
        let macID = HostPairingStore.macIdentity(defaults: defaults).uuidString.lowercased()
        let clientNonceData = HostPairingCrypto.randomBytes(count: 16)
        let clientNonce = clientNonceData.base64URLString
        let helloProof = HostPairingCrypto.authenticationCode(
            for: HostSessionCrypto.helloCanonicalData(
                phoneID: status.device,
                macID: macID,
                clientNonce: clientNonce
            ),
            secret: secret
        )
        let hello = HostHelloRequest(
            type: "hello",
            version: HostPairingCrypto.protocolVersion,
            macID: macID,
            clientNonce: clientNonce,
            proof: helloProof.base64URLString
        )
        try await wire.sendLine(JSONEncoder().encode(hello))

        let welcomeData = try await wire.receiveLine(maximumBytes: 16_384)
        let welcome = try JSONDecoder().decode(HostWelcomeResponse.self, from: welcomeData)
        guard welcome.type == "welcome",
              welcome.version == HostPairingCrypto.protocolVersion,
              welcome.phoneID == status.device,
              let serverNonceData = Data(base64URLString: welcome.serverNonce),
              serverNonceData.count == 16,
              let suppliedProof = Data(base64URLString: welcome.proof),
              suppliedProof.count == 32,
              HostPairingCrypto.isValid(
                code: suppliedProof,
                for: HostSessionCrypto.welcomeCanonicalData(
                    phoneID: status.device,
                    macID: macID,
                    clientNonce: clientNonce,
                    serverNonce: welcome.serverNonce
                ),
                secret: secret
              )
        else { throw HostDiscoveryError.authenticationFailed }

        let sessionKey = HostSessionCrypto.sessionKey(
            pairingSecret: secret,
            phoneID: status.device,
            macID: macID,
            clientNonce: clientNonce,
            serverNonce: welcome.serverNonce
        )
        let sendKey = HostSessionCrypto.directionKey(
            sessionKey: sessionKey,
            direction: .clientToPhone
        )
        let encryptedPing = try HostSessionCrypto.encrypt(
            JSONEncoder().encode(HostPing(type: "ping")),
            key: sendKey,
            direction: .clientToPhone,
            counter: 0
        )
        let pingFrame = HostEncryptedFrame(
            type: "frame",
            counter: 0,
            ciphertext: encryptedPing.base64URLString
        )
        try await wire.sendLine(JSONEncoder().encode(pingFrame))

        let responseFrameData = try await wire.receiveLine(maximumBytes: 16_384)
        let responseFrame = try JSONDecoder().decode(
            HostEncryptedFrame.self,
            from: responseFrameData
        )
        guard responseFrame.type == "frame",
              responseFrame.counter == 0,
              let responseCiphertext = Data(base64URLString: responseFrame.ciphertext)
        else { throw HostDiscoveryError.invalidEncryptedResponse }
        let receiveKey = HostSessionCrypto.directionKey(
            sessionKey: sessionKey,
            direction: .phoneToClient
        )
        let pongData = try HostSessionCrypto.decrypt(
            responseCiphertext,
            key: receiveKey,
            direction: .phoneToClient,
            counter: 0
        )
        let pong = try JSONDecoder().decode(HostPong.self, from: pongData)
        guard pong.type == "pong" else {
            throw HostDiscoveryError.invalidEncryptedResponse
        }

        if let command {
            guard pong.commands else { throw HostDiscoveryError.commandsUnavailable }
            let commandData = try JSONEncoder().encode(command)
            let encryptedCommand = try HostSessionCrypto.encrypt(
                commandData,
                key: sendKey,
                direction: .clientToPhone,
                counter: 1
            )
            try await wire.sendLine(
                JSONEncoder().encode(HostEncryptedFrame(
                    type: "frame",
                    counter: 1,
                    ciphertext: encryptedCommand.base64URLString
                ))
            )
            let acknowledgementFrameData = try await wire.receiveLine(maximumBytes: 16_384)
            let acknowledgementFrame = try JSONDecoder().decode(
                HostEncryptedFrame.self,
                from: acknowledgementFrameData
            )
            guard acknowledgementFrame.type == "frame",
                  acknowledgementFrame.counter == 1,
                  let acknowledgementCiphertext = Data(
                    base64URLString: acknowledgementFrame.ciphertext
                  )
            else { throw HostDiscoveryError.invalidEncryptedResponse }
            let acknowledgementData = try HostSessionCrypto.decrypt(
                acknowledgementCiphertext,
                key: receiveKey,
                direction: .phoneToClient,
                counter: 1
            )
            let acknowledgement = try JSONDecoder().decode(
                HostCommandAcknowledgement.self,
                from: acknowledgementData
            )
            guard acknowledgement.type == "ack",
                  acknowledgement.id == command.id
            else { throw HostDiscoveryError.invalidEncryptedResponse }
            guard acknowledgement.ok else { throw HostDiscoveryError.commandRejected }
        }

        return AuthenticatedHostDevice(
            id: status.device,
            serviceName: endpoint.serviceName,
            host: endpoint.host,
            port: endpoint.port,
            accessibilityEnabled: pong.accessibility,
            commandsEnabled: pong.commands,
            gesturesEnabled: pong.gestures,
            screenSharingEnabled: pong.screenSharing ?? false,
            screenLocked: pong.screenLocked,
            authenticatedAt: .now
        )
    }

}

private struct HostStatusResponse: Decodable {
    let protocolVersion: Int
    let device: String
    let state: String
    let commands: Bool

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol"
        case device, state, commands
    }
}

private struct HostHelloRequest: Encodable {
    let type: String
    let version: Int
    let macID: String
    let clientNonce: String
    let proof: String
}

private struct HostWelcomeResponse: Decodable {
    let type: String
    let version: Int
    let phoneID: String
    let serverNonce: String
    let proof: String
}

private struct HostEncryptedFrame: Codable {
    let type: String
    let counter: UInt64
    let ciphertext: String
}

private struct HostPing: Encodable {
    let type: String
}

private struct HostPong: Decodable {
    let type: String
    let commands: Bool
    let accessibility: Bool
    let gestures: Bool?
    let screenSharing: Bool?
    let screenLocked: Bool?
}

private struct HostCommandAcknowledgement: Decodable {
    let type: String
    let id: String
    let ok: Bool
}
