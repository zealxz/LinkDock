import Foundation

struct HostVideoFormat: Decodable, Sendable {
    let type: String
    let width: Int
    let height: Int
    let csd0: String
    let csd1: String
}

struct HostVideoFrame: Decodable, Sendable {
    let type: String
    let ptsUs: Int64
    let key: Bool
    let config: Bool
    let data: String
    /// Host 0.3.6+ adds these live status values to each frame. Both remain
    /// optional so a paired phone running an older Host continues to work.
    let commands: Bool?
    /// Host 0.3.8+ reports the actual Accessibility gesture capability. The
    /// field remains optional for phones paired with an older Host release.
    let gestures: Bool?
    let screenLocked: Bool?
    /// Set on the negotiated binary path (Host 0.4+): the raw H.264 access
    /// unit, delivered without any base64 round-trip. When present it takes
    /// precedence over the legacy base64 `data` field.
    var rawData: Data?
}

final class HostVideoSession: @unchecked Sendable {
    typealias FormatHandler = @Sendable (HostVideoFormat) -> Void
    typealias FrameHandler = @Sendable (HostVideoFrame) -> Void
    typealias AudioFrameHandler = @Sendable (HostBinaryAudioFrame) -> Void
    typealias FailureHandler = @Sendable (Error) -> Void
    /// Heartbeat delivery. The optional flag is the phone's live capture
    /// state (`nil` for Host releases that predate the field): `false` means
    /// the socket is healthy but MediaProjection has been revoked, so the
    /// heartbeat must not be treated as proof that video is alive.
    typealias HeartbeatHandler = @Sendable (_ screenSharing: Bool?) -> Void

    let device: AuthenticatedHostDevice

    private let channel: HostPersistentChannel
    private let onFormat: FormatHandler
    private let onFrame: FrameHandler
    private let onAudioFrame: AudioFrameHandler?
    private let onFailure: FailureHandler
    private let onHeartbeat: HeartbeatHandler?
    private let lock = NSLock()
    private var receiveTask: Task<Void, Never>?
    private var keepaliveTask: Task<Void, Never>?
    private var heartbeatWatchdogTask: Task<Void, Never>?
    private var pendingAcknowledgements: [String: CheckedContinuation<Void, Error>] = [:]
    private var stopped = false
    /// One-shot latch: the receive loop and the heartbeat watchdog can both
    /// detect the same dead connection; only the first may consume a
    /// recovery attempt from the caller's bounded retry budget.
    private var failureDelivered = false
    private var lastHeartbeatAt: Date = .now

    static func start(
        endpoint: HostServiceEndpoint,
        defaults: UserDefaults = .standard,
        requestAudio: Bool = false,
        onFormat: @escaping FormatHandler,
        onFrame: @escaping FrameHandler,
        onAudioFrame: AudioFrameHandler? = nil,
        onFailure: @escaping FailureHandler,
        onHeartbeat: HeartbeatHandler? = nil
    ) async throws -> HostVideoSession {
        let channel = try await HostPersistentChannel.open(
            endpoint: endpoint,
            defaults: defaults,
            requestAudio: requestAudio
        )
        guard channel.device.screenSharingEnabled else {
            await channel.close()
            throw HostDiscoveryError.connectionFailed(
                "请先在手机 Host 中点击“开启屏幕共享”并确认系统提示"
            )
        }
        let command = HostStreamCommand(action: "startVideo")
        try await channel.send(command)
        let acknowledgementData = try await channel.receivePayload()
        let acknowledgement = try JSONDecoder().decode(
            HostStreamAcknowledgement.self,
            from: acknowledgementData
        )
        guard acknowledgement.type == "ack",
              acknowledgement.id == command.id,
              acknowledgement.ok
        else {
            await channel.close()
            throw HostDiscoveryError.commandRejected
        }

        let session = HostVideoSession(
            device: channel.device,
            channel: channel,
            onFormat: onFormat,
            onFrame: onFrame,
            onAudioFrame: onAudioFrame,
            onFailure: onFailure,
            onHeartbeat: onHeartbeat
        )
        session.beginReceiving()
        session.beginKeepalive()
        session.beginHeartbeatWatchdog()
        return session
    }

    /// Asks a paired phone to surface the system-owned control permission
    /// flow. Android presents a user-tappable notification rather than the
    /// app attempting a restricted background Settings launch.
    static func requestControlSettings(
        endpoint: HostServiceEndpoint,
        defaults: UserDefaults = .standard
    ) async throws {
        try await requestUserHandoff(
            action: "requestControlSettings",
            endpoint: endpoint,
            defaults: defaults
        )
    }

    /// Asks a paired phone to surface the user-owned MediaProjection flow.
    /// The phone must still tap the notification and accept Android's native
    /// capture dialog before any pixels leave the device.
    static func requestScreenShare(
        endpoint: HostServiceEndpoint,
        defaults: UserDefaults = .standard
    ) async throws {
        try await requestUserHandoff(
            action: "requestScreenShare",
            endpoint: endpoint,
            defaults: defaults
        )
    }

    private static func requestUserHandoff(
        action: String,
        endpoint: HostServiceEndpoint,
        defaults: UserDefaults
    ) async throws {
        let channel = try await HostPersistentChannel.open(
            endpoint: endpoint,
            defaults: defaults
        )
        do {
            let command = HostStreamCommand(action: action)
            try await channel.send(command)
            let acknowledgementData = try await channel.receivePayload()
            let acknowledgement = try JSONDecoder().decode(
                HostStreamAcknowledgement.self,
                from: acknowledgementData
            )
            guard acknowledgement.type == "ack",
                  acknowledgement.id == command.id,
                  acknowledgement.ok
            else {
                throw HostDiscoveryError.commandRejected
            }
            await channel.close()
        } catch {
            await channel.close()
            throw error
        }
    }

    private init(
        device: AuthenticatedHostDevice,
        channel: HostPersistentChannel,
        onFormat: @escaping FormatHandler,
        onFrame: @escaping FrameHandler,
        onAudioFrame: AudioFrameHandler?,
        onFailure: @escaping FailureHandler,
        onHeartbeat: HeartbeatHandler?
    ) {
        self.device = device
        self.channel = channel
        self.onFormat = onFormat
        self.onFrame = onFrame
        self.onAudioFrame = onAudioFrame
        self.onFailure = onFailure
        self.onHeartbeat = onHeartbeat
    }

    func send(_ action: HostRemoteAction) async throws {
        // Keep the rail compatible with already-installed Host releases.
        // `swipe` has been part of the encrypted Host protocol since the
        // first control build, whereas the two convenience action names are
        // a Mac UI concern. Encode them as normalized gestures here instead
        // of requiring a phone-app update just to add the two buttons.
        try await sendAndAwaitAcknowledgement(HostRemoteCommand.shortcut(for: action))
    }

    func tap(x: Double, y: Double) async throws {
        try await sendAndAwaitAcknowledgement(HostRemoteCommand(tapX: x, y: y))
    }

    /// Pushes text to the phone clipboard over the authenticated channel.
    /// Awaits the ack so a vendor-ROM background-write restriction surfaces
    /// as an actionable error instead of a silent no-op.
    func sendClipboardText(_ text: String) async throws {
        try await sendAndAwaitAcknowledgement(HostRemoteCommand(clipboardText: text))
    }

    /// Starts an installed app through its normal launcher activity. Arbitrary
    /// intents, URIs, components and shell commands are deliberately excluded.
    func launchApp(packageName: String) async throws {
        guard let command = HostRemoteCommand(packageName: packageName) else {
            throw HostDiscoveryError.commandRejected
        }
        try await sendAndAwaitAcknowledgement(command)
    }

    /// Asks the phone encoder for an immediate IDR frame. Fire-and-forget:
    /// the renderer calls this on decode failure or prolonged delta loss,
    /// and a lost request is naturally retried by the next failure signal.
    func requestKeyFrame() {
        guard !lock.withLock({ stopped }) else { return }
        Task { [channel] in
            try? await channel.send(HostStreamCommand(action: "requestKeyFrame"))
        }
    }

    /// Applies the AIMD controller's bitrate decision on the phone encoder.
    /// Fire-and-forget: an older Host acknowledges `false` and simply keeps
    /// its fixed bitrate, so no error surfaces to the owner.
    func setVideoBitrate(_ bitsPerSecond: Int) {
        guard !lock.withLock({ stopped }) else { return }
        Task { [channel] in
            try? await channel.send(HostVideoBitrateCommand(bps: bitsPerSecond))
        }
    }

    func swipe(
        fromX: Double,
        fromY: Double,
        toX: Double,
        toY: Double,
        durationMs: Int = 300
    ) async throws {
        try await sendAndAwaitAcknowledgement(HostRemoteCommand(
            swipeFromX: fromX,
            y: fromY,
            toX: toX,
            y: toY,
            durationMs: durationMs
        ))
    }

    /// Opens the phone's system-owned PIN keypad using the same encrypted
    /// gesture channel that already powers normal pointer control. This does
    /// not bypass Android's credential check; it only replaces the old ADB
    /// dependency for a phone that has already authorized this Mac.
    func preparePINUnlock() async throws {
        try await send(.wake)
        try await Task.sleep(for: .milliseconds(220))
        try await swipe(
            fromX: HostPINUnlockPlanner.revealSwipeStart.x,
            fromY: HostPINUnlockPlanner.revealSwipeStart.y,
            toX: HostPINUnlockPlanner.revealSwipeEnd.x,
            toY: HostPINUnlockPlanner.revealSwipeEnd.y,
            durationMs: 240
        )
        try await Task.sleep(for: .milliseconds(420))
    }

    /// Sends only normalized keypad taps. The plaintext PIN is not placed in
    /// a command payload, process argument, preference, or diagnostic entry.
    func submitPINDigits(_ pin: String) async throws {
        guard let points = HostPINUnlockPlanner.tapPoints(for: pin) else {
            throw SessionError.invalidHostPIN
        }
        for point in points {
            try await tap(x: point.x, y: point.y)
            try await Task.sleep(for: .milliseconds(105))
        }
    }

    /// Some vendor keyguards validate a fixed-length PIN immediately, while
    /// others expose an explicit confirmation key. The caller polls lock
    /// state before using this fallback so an already-unlocked home screen is
    /// never tapped accidentally.
    func confirmPINUnlock() async throws {
        try await tap(
            x: HostPINUnlockPlanner.confirmationPoint.x,
            y: HostPINUnlockPlanner.confirmationPoint.y
        )
    }

    static func currentStatus(
        endpoint: HostServiceEndpoint,
        defaults: UserDefaults = .standard
    ) async throws -> AuthenticatedHostDevice {
        let channel = try await HostPersistentChannel.open(
            endpoint: endpoint,
            defaults: defaults
        )
        let device = channel.device
        await channel.close()
        return device
    }

    func stop() {
        let result = lock.withLock { () -> (Task<Void, Never>?, Task<Void, Never>?, Task<Void, Never>?, [CheckedContinuation<Void, Error>])? in
            guard !stopped else { return nil }
            stopped = true
            let task = receiveTask
            receiveTask = nil
            let keepalive = keepaliveTask
            keepaliveTask = nil
            let watchdog = heartbeatWatchdogTask
            heartbeatWatchdogTask = nil
            let acknowledgements = Array(pendingAcknowledgements.values)
            pendingAcknowledgements.removeAll()
            return (task, keepalive, watchdog, acknowledgements)
        }
        guard let result else { return }
        result.0?.cancel()
        result.1?.cancel()
        result.2?.cancel()
        for acknowledgement in result.3 {
            acknowledgement.resume(throwing: HostDiscoveryError.connectionFailed("会话已关闭"))
        }
        Task { [channel] in
            try? await channel.send(HostStreamCommand(action: "stopVideo"))
            await channel.close()
        }
    }

    /// The Android Host acknowledges every input. Waiting briefly for that
    /// acknowledgement turns a silent no-op (for example, control permission
    /// being revoked by the system) into an actionable message on the Mac.
    private func sendAndAwaitAcknowledgement(_ command: HostRemoteCommand) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let canSend = lock.withLock { () -> Bool in
                    guard !stopped else { return false }
                    pendingAcknowledgements[command.id] = continuation
                    return true
                }
                guard canSend else {
                    continuation.resume(throwing: HostDiscoveryError.connectionFailed("会话已关闭"))
                    return
                }

                Task { [weak self, channel] in
                    do {
                        try await channel.send(command)
                    } catch {
                        self?.failAcknowledgement(command.id, with: error)
                    }
                }

                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    self?.failAcknowledgement(
                        command.id,
                        with: HostDiscoveryError.connectionFailed("手机没有确认这次操作，请重新连接后再试")
                    )
                }
            }
        } onCancel: { [weak self] in
            self?.failAcknowledgement(command.id, with: CancellationError())
        }
    }

    private func acknowledge(_ acknowledgement: HostStreamAcknowledgement) {
        let continuation = lock.withLock {
            pendingAcknowledgements.removeValue(forKey: acknowledgement.id)
        }
        guard let continuation else { return }
        if acknowledgement.ok {
            continuation.resume()
        } else {
            continuation.resume(throwing: HostDiscoveryError.commandRejected)
        }
    }

    private func failAcknowledgement(_ id: String, with error: Error) {
        let continuation = lock.withLock {
            pendingAcknowledgements.removeValue(forKey: id)
        }
        continuation?.resume(throwing: error)
    }

    /// Atomically claims the right to report the connection failure. Returns
    /// false when the session is already stopped or another detector (receive
    /// loop vs heartbeat watchdog) has reported first.
    private func consumeFailureSlot() -> Bool {
        lock.withLock {
            guard !stopped, !failureDelivered else { return false }
            failureDelivered = true
            return true
        }
    }

    private func beginReceiving() {
        let task = Task { [weak self] in
            guard let self else { return }
            // A single shared decoder avoids the allocation cost of creating
            // a new JSONDecoder for every 30 FPS video frame.
            let decoder = JSONDecoder()
            defer {
                self.lock.withLock { self.receiveTask = nil }
            }
            do {
                while !Task.isCancelled {
                    let payload = try await channel.receiveAnyPayload()
                    let data: Data
                    switch payload {
                    case let .binaryVideoFrame(decoded):
                        // Negotiated binary path: the raw H.264 access unit
                        // arrives without base64 or JSON overhead.
                        // A flowing video frame is at least as strong a
                        // liveness proof as a heartbeat; without this the
                        // watchdog can kill a healthy session whenever the
                        // phone's heartbeat lags behind bulk video writes.
                        lock.withLock { lastHeartbeatAt = .now }
                        onFrame(HostVideoFrame(
                            type: "videoFrame",
                            ptsUs: decoded.ptsUs,
                            key: decoded.key,
                            config: decoded.config,
                            data: "",
                            commands: decoded.commands,
                            gestures: decoded.gestures,
                            screenLocked: decoded.screenLocked,
                            rawData: decoded.videoData
                        ))
                        continue
                    case let .binaryAudioFrame(decoded):
                        onAudioFrame?(decoded)
                        continue
                    case let .json(jsonData):
                        data = jsonData
                    }
                    // Lightweight type extraction via JSONSerialization is
                    // measurably faster than a full Decodable round-trip for
                    // the envelope when frames arrive at 30 FPS.
                    guard let json = try? JSONSerialization.jsonObject(
                        with: data
                    ) as? [String: Any],
                          let type = json["type"] as? String
                    else { continue }

                    switch type {
                    case "videoFormat":
                        onFormat(try decoder.decode(HostVideoFormat.self, from: data))
                    case "videoFrame":
                        // Hot path: extract fields directly from the already-
                        // parsed dictionary to avoid a second Decodable pass.
                        lock.withLock { lastHeartbeatAt = .now }
                        let frame = HostVideoFrame(
                            type: "videoFrame",
                            ptsUs: (json["ptsUs"] as? Int64)
                                ?? Int64(json["ptsUs"] as? Int ?? 0),
                            key: json["key"] as? Bool ?? false,
                            config: json["config"] as? Bool ?? false,
                            data: json["data"] as? String ?? "",
                            commands: json["commands"] as? Bool,
                            gestures: json["gestures"] as? Bool,
                            screenLocked: json["screenLocked"] as? Bool,
                            rawData: nil
                        )
                        onFrame(frame)
                    case "ack":
                        acknowledge(try decoder.decode(
                            HostStreamAcknowledgement.self,
                            from: data
                        ))
                    case "heartbeat":
                        // Android Host sends periodic heartbeats to prove
                        // liveness even when the screen is static.
                        lock.withLock { lastHeartbeatAt = .now }
                        onHeartbeat?(json["screenSharing"] as? Bool)
                    default:
                        // Ignore unknown frame types for forward compatibility
                        // with newer Host releases that may add new payloads.
                        break
                    }
                }
            } catch {
                guard !Task.isCancelled, self.consumeFailureSlot() else { return }
                onFailure(error)
                await channel.close()
            }
        }
        lock.withLock { receiveTask = task }
    }

    /// Sends a lightweight encrypted keepalive every 2 seconds so the Android
    /// Host can detect when the Mac has silently disconnected (e.g. lid close,
    /// Wi-Fi switch). The phone uses the absence of these to clean up its
    /// VideoStreamer and release the MediaProjection wake lock. The period
    /// must stay well below the phone's 15 s session read timeout: on a
    /// static screen these keepalives are the only Mac→phone traffic.
    private func beginKeepalive() {
        let task = Task { [weak self, channel] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled,
                      let self,
                      !self.lock.withLock({ self.stopped })
                else { return }
                try? await channel.send(HostKeepaliveFrame(type: "keepalive"))
            }
        }
        lock.withLock { keepaliveTask = task }
    }

    /// Monitors liveness signals (heartbeats or video frames). If neither
    /// arrives for longer than 4 seconds, assume the connection is dead and
    /// trigger failure recovery (which starts the bounded reconnect sequence).
    private func beginHeartbeatWatchdog() {
        let task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled,
                      let self,
                      !self.lock.withLock({ self.stopped })
                else { return }
                let last = self.lock.withLock { self.lastHeartbeatAt }
                if Date.now.timeIntervalSince(last) > 4 {
                    // Only fire if we are still active and no other detector
                    // already reported this connection as dead.
                    guard self.consumeFailureSlot() else { return }
                    self.onFailure(
                        HostDiscoveryError.connectionFailed("手机心跳超时，连接可能已丢失")
                    )
                    await self.channel.close()
                    return
                }
            }
        }
        lock.withLock { heartbeatWatchdogTask = task }
    }
}

private struct HostStreamCommand: Encodable, Sendable {
    let type = "command"
    let id = UUID().uuidString.lowercased()
    let action: String
}

private struct HostVideoBitrateCommand: Encodable, Sendable {
    let type = "command"
    let id = UUID().uuidString.lowercased()
    let action = "setVideoBitrate"
    let bps: Int
}

private struct HostKeepaliveFrame: Encodable, Sendable {
    let type: String
}

private struct HostStreamAcknowledgement: Decodable {
    let type: String
    let id: String
    let ok: Bool
}

private struct HostPayloadEnvelope: Decodable {
    let type: String
}

/// One decrypted payload from the persistent channel: either a JSON control
/// message or a binary video frame from the negotiated capability.
private enum HostChannelPayload: Sendable {
    case json(Data)
    case binaryVideoFrame(HostBinaryVideoFrame)
    case binaryAudioFrame(HostBinaryAudioFrame)
}

private actor HostPersistentChannel {
    nonisolated let device: AuthenticatedHostDevice

    private let wire: HostTCPWire
    private let sendKey: Data
    private let receiveKey: Data
    private let binaryVideoEnabled: Bool
    private let audioEnabled: Bool
    private var sendCounter: UInt64 = 1
    private var receiveCounter: UInt64 = 1
    private var closed = false
    /// Tail of the in-flight send chain; keeps frames hitting the wire in
    /// counter order even when concurrent sends interleave at await points.
    private var pendingSend: Task<Void, Error>?

    private init(
        device: AuthenticatedHostDevice,
        wire: HostTCPWire,
        sendKey: Data,
        receiveKey: Data,
        binaryVideoEnabled: Bool,
        audioEnabled: Bool
    ) {
        self.device = device
        self.wire = wire
        self.sendKey = sendKey
        self.receiveKey = receiveKey
        self.binaryVideoEnabled = binaryVideoEnabled
        self.audioEnabled = audioEnabled
    }

    static func open(
        endpoint: HostServiceEndpoint,
        defaults: UserDefaults = .standard,
        requestAudio: Bool = false
    ) async throws -> HostPersistentChannel {
        let wire = try HostTCPWire(endpoint: endpoint)
        let timeoutTask = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { wire.close() }
        }
        do {
            try await wire.start()
            let statusLine = try await wire.receiveLine()
            let status = try JSONDecoder().decode(
                PersistentStatus.self,
                from: statusLine
            )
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

            let macID = HostPairingStore.macIdentity(defaults: defaults)
                .uuidString
                .lowercased()
            let clientNonce = HostPairingCrypto.randomBytes(count: 16).base64URLString
            let proof = HostPairingCrypto.authenticationCode(
                for: HostSessionCrypto.helloCanonicalData(
                    phoneID: status.device,
                    macID: macID,
                    clientNonce: clientNonce
                ),
                secret: secret
            )
            try await wire.sendLine(JSONEncoder().encode(PersistentHello(
                type: "hello",
                version: HostPairingCrypto.protocolVersion,
                macID: macID,
                clientNonce: clientNonce,
                proof: proof.base64URLString,
                binaryVideo: true,
                audio: requestAudio
            )))

            let welcomeLine = try await wire.receiveLine()
            let welcome = try JSONDecoder().decode(
                PersistentWelcome.self,
                from: welcomeLine
            )
            guard welcome.type == "welcome",
                  welcome.version == HostPairingCrypto.protocolVersion,
                  welcome.phoneID == status.device,
                  Data(base64URLString: welcome.serverNonce)?.count == 16,
                  let welcomeProof = Data(base64URLString: welcome.proof),
                  welcomeProof.count == 32,
                  HostPairingCrypto.isValid(
                    code: welcomeProof,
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
            let receiveKey = HostSessionCrypto.directionKey(
                sessionKey: sessionKey,
                direction: .phoneToClient
            )

            let encryptedPing = try HostSessionCrypto.encrypt(
                JSONEncoder().encode(PersistentPing(type: "ping")),
                key: sendKey,
                direction: .clientToPhone,
                counter: 0
            )
            try await wire.sendLine(JSONEncoder().encode(PersistentFrame(
                type: "frame",
                counter: 0,
                ciphertext: encryptedPing.base64URLString
            )))
            let pongFrameLine = try await wire.receiveLine()
            let pongFrame = try JSONDecoder().decode(
                PersistentFrame.self,
                from: pongFrameLine
            )
            guard pongFrame.type == "frame",
                  pongFrame.counter == 0,
                  let encryptedPong = Data(base64URLString: pongFrame.ciphertext)
            else { throw HostDiscoveryError.invalidEncryptedResponse }
            let pongData = try HostSessionCrypto.decrypt(
                encryptedPong,
                key: receiveKey,
                direction: .phoneToClient,
                counter: 0
            )
            let pong = try JSONDecoder().decode(PersistentPong.self, from: pongData)
            guard pong.type == "pong" else {
                throw HostDiscoveryError.invalidEncryptedResponse
            }
            timeoutTask.cancel()
            return HostPersistentChannel(
                device: AuthenticatedHostDevice(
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
                ),
                wire: wire,
                sendKey: sendKey,
                receiveKey: receiveKey,
                binaryVideoEnabled: welcome.binaryVideo == true,
                audioEnabled: welcome.audio == true
            )
        } catch {
            timeoutTask.cancel()
            wire.close()
            throw error
        }
    }

    func send<T: Encodable>(_ payload: T) async throws {
        guard !closed else {
            throw HostDiscoveryError.connectionFailed("会话已关闭")
        }
        // Consume the counter before any suspension point: the actor is
        // reentrant across `await`, so overlapping sends would otherwise
        // encrypt two different frames with the same counter — reusing the
        // AES-GCM nonce and tripping the phone's strict ordering check.
        // The counter is never reused, even if the write below fails
        // (mirroring the Android SecureSender contract).
        let counter = sendCounter
        sendCounter += 1
        let encrypted = try HostSessionCrypto.encrypt(
            JSONEncoder().encode(payload),
            key: sendKey,
            direction: .clientToPhone,
            counter: counter
        )
        let line = try JSONEncoder().encode(PersistentFrame(
            type: "frame",
            counter: counter,
            ciphertext: encrypted.base64URLString
        ))
        // Chain onto the previous in-flight send so frames reach the wire
        // in counter order; the phone closes the session on any gap.
        let previous = pendingSend
        let wire = wire
        let task = Task {
            try? await previous?.value
            try await wire.sendLine(line)
        }
        pendingSend = task
        try await task.value
    }

    func receivePayload() async throws -> Data {
        switch try await receiveAnyPayload() {
        case let .json(data):
            return data
        case .binaryVideoFrame, .binaryAudioFrame:
            // Media frames only start after the caller has switched to
            // receiveAnyPayload; seeing one here is a protocol violation.
            throw HostDiscoveryError.invalidEncryptedResponse
        }
    }

    func receiveAnyPayload() async throws -> HostChannelPayload {
        guard !closed else {
            throw HostDiscoveryError.connectionFailed("会话已关闭")
        }
        switch try await wire.receiveMessage() {
        case let .binaryFrame(marker, counter, ciphertext):
            guard counter == receiveCounter else {
                throw HostDiscoveryError.invalidEncryptedResponse
            }
            let plaintext = try HostSessionCrypto.decrypt(
                ciphertext,
                key: receiveKey,
                direction: .phoneToClient,
                counter: receiveCounter
            )
            switch marker {
            case HostBinaryVideoProtocol.frameMarker where binaryVideoEnabled:
                guard let decoded = HostBinaryVideoProtocol.decodeFrame(plaintext) else {
                    throw HostDiscoveryError.invalidEncryptedResponse
                }
                receiveCounter += 1
                return .binaryVideoFrame(decoded)
            case HostBinaryAudioProtocol.frameMarker where audioEnabled:
                guard let decoded = HostBinaryAudioProtocol.decodeFrame(plaintext) else {
                    throw HostDiscoveryError.invalidEncryptedResponse
                }
                receiveCounter += 1
                return .binaryAudioFrame(decoded)
            default:
                throw HostDiscoveryError.invalidEncryptedResponse
            }
        case let .line(frameLine):
            let frame = try JSONDecoder().decode(
                PersistentFrame.self,
                from: frameLine
            )
            guard frame.type == "frame",
                  frame.counter == receiveCounter,
                  let encrypted = Data(base64URLString: frame.ciphertext)
            else { throw HostDiscoveryError.invalidEncryptedResponse }
            let data = try HostSessionCrypto.decrypt(
                encrypted,
                key: receiveKey,
                direction: .phoneToClient,
                counter: receiveCounter
            )
            receiveCounter += 1
            return .json(data)
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        wire.close()
    }
}

private struct PersistentStatus: Decodable {
    let protocolVersion: Int
    let device: String
    let commands: Bool
    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol"
        case device, commands
    }
}

private struct PersistentHello: Encodable {
    let type: String
    let version: Int
    let macID: String
    let clientNonce: String
    let proof: String
    /// Capability request: deliver video frames as binary envelopes. An
    /// older Host silently ignores the extra JSON field.
    let binaryVideo: Bool
    /// Capability request: forward system audio as binary AAC envelopes
    /// (Host 0.4.1+, Android 10+). Ignored by older Hosts.
    let audio: Bool
}

private struct PersistentWelcome: Decodable {
    let type: String
    let version: Int
    let phoneID: String
    let serverNonce: String
    let proof: String
    /// Present and true when the Host accepted the binary video capability.
    let binaryVideo: Bool?
    /// Present and true when the Host will also stream system audio.
    let audio: Bool?
}

private struct PersistentFrame: Codable {
    let type: String
    let counter: UInt64
    let ciphertext: String
}

private struct PersistentPing: Encodable { let type: String }

private struct PersistentPong: Decodable {
    let type: String
    let commands: Bool
    let accessibility: Bool
    let gestures: Bool?
    let screenSharing: Bool?
    let screenLocked: Bool?
}
