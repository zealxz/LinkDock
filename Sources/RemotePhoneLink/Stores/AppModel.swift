import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    var devices: [DeviceDescriptor] = []
    var knownDevices: [KnownDevice] = [] {
        didSet {
            KnownDeviceLibrary.save(
                knownDevices,
                to: preferences,
                key: PreferenceKeys.knownDevices
            )
        }
    }
    var selection: SidebarSelection? = .guide {
        didSet {
            switch selection {
            case let .hostDevice(id):
                preferences.set("host:\(id)", forKey: PreferenceKeys.lastSelectedDeviceID)
            case let .device(id):
                preferences.set(id, forKey: PreferenceKeys.lastSelectedDeviceID)
                if let profile = knownDevices.first(where: { $0.id == id })?.preferredStreamProfile,
                   profile != selectedProfile {
                    selectedProfile = profile
                }
            case .guide, .diagnostics, .none:
                break
            }
        }
    }
    var connectionState: ConnectionState = .idle
    var toolReadiness: ToolReadiness = .checking
    var diagnostics: [DiagnosticEntry] = []
    var isScanning = false
    var isConfiguringWiFi = false
    var isDiscoveringPairedWiFi = false
    var isUnlocking = false
    var isConfiguringTrust = false
    var hostPairingState: HostPairingState = .idle
    var hostInstallerState: HostInstallerState = .idle
    var hostPairedDevices: [HostPairedDevice]
    var authenticatedHostDevices: [AuthenticatedHostDevice] = []
    var isDiscoveringHostDevices = false
    /// Starts false so a remembered Host is presented as reconnecting while
    /// the app performs its first mDNS/authentication pass, not as abruptly
    /// offline for the first few seconds after launch.
    var hasCompletedInitialHostDiscovery = false
    var hostDiscoveryErrorMessage: String?

    var selectedProfile: StreamProfile {
        didSet {
            preferences.set(selectedProfile.rawValue, forKey: PreferenceKeys.streamProfile)
            if case let .device(id) = selection {
                updateKnownDevice(id: id) {
                    $0.preferredStreamProfile = selectedProfile
                }
            }
        }
    }
    var controlInputMode: ControlInputMode {
        didSet {
            preferences.set(controlInputMode.rawValue, forKey: PreferenceKeys.controlInputMode)
        }
    }
    var audioEnabled: Bool {
        didSet { preferences.set(audioEnabled, forKey: PreferenceKeys.audioEnabled) }
    }
    var clipboardSyncEnabled: Bool {
        didSet {
            preferences.set(
                clipboardSyncEnabled,
                forKey: PreferenceKeys.clipboardSyncEnabled
            )
        }
    }
    var virtualDisplayEnabled: Bool {
        didSet {
            preferences.set(
                virtualDisplayEnabled,
                forKey: PreferenceKeys.virtualDisplayEnabled
            )
        }
    }
    var uhidKeyboardEnabled: Bool {
        didSet {
            preferences.set(
                uhidKeyboardEnabled,
                forKey: PreferenceKeys.uhidKeyboardEnabled
            )
        }
    }
    var keepScreenAwake: Bool {
        didSet {
            preferences.set(keepScreenAwake, forKey: PreferenceKeys.keepScreenAwake)
            if keepScreenAwake, let mirrorSession {
                maintainDeviceAwake(mirrorSession)
            } else {
                keepAwakeTask?.cancel()
                keepAwakeTask = nil
            }
        }
    }
    var lastWiFiAddress: String {
        didSet { preferences.set(lastWiFiAddress, forKey: PreferenceKeys.lastWiFiAddress) }
    }
    var lastWirelessServiceName: String {
        didSet {
            preferences.set(
                lastWirelessServiceName,
                forKey: PreferenceKeys.lastWirelessServiceName
            )
        }
    }

    @ObservationIgnored private var preferences: UserDefaults
    @ObservationIgnored private var runtime: ToolRuntime?
    @ObservationIgnored private var adbService: ADBService?
    @ObservationIgnored private var mirrorService: MirrorService?
    @ObservationIgnored private var wirelessDiscovery: WirelessADBDiscovery?
    @ObservationIgnored private var mirrorSession: MirrorSession?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var inputHealthTask: Task<Void, Never>?
    @ObservationIgnored private var keepAwakeTask: Task<Void, Never>?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var isStopping = false
    @ObservationIgnored private var autoStartPending: Bool
    @ObservationIgnored private var autoHostPairingPending: Bool
    @ObservationIgnored private let pairingInvitationExportPath: String?
    @ObservationIgnored private var shouldResumeControl = false
    @ObservationIgnored private var lastBackgroundResumeAttempt: Date?
    @ObservationIgnored private let hostPairingService = HostPairingService()
    @ObservationIgnored private var hostPairingExpiryTask: Task<Void, Never>?
    @ObservationIgnored private let hostInstallerService = LocalAPKDistributionService()
    @ObservationIgnored private var hostInstallerExpiryTask: Task<Void, Never>?
    @ObservationIgnored private let hostLocalDiscovery = HostLocalDiscovery()

    init(defaults: UserDefaults = .standard) {
        LegacyPreferencesMigration.migrateIfNeeded(target: defaults)
        preferences = defaults
        autoStartPending = ProcessInfo.processInfo.arguments.contains("--start")
        autoHostPairingPending = ProcessInfo.processInfo.arguments.contains("--pair-host")
        pairingInvitationExportPath = ProcessInfo.processInfo.environment[
            "REMOTE_PHONE_PAIRING_URL_FILE"
        ]
        selectedProfile = StreamProfile(
            rawValue: defaults.string(forKey: PreferenceKeys.streamProfile) ?? ""
        ) ?? .balanced
        controlInputMode = ControlInputMode(
            rawValue: defaults.string(forKey: PreferenceKeys.controlInputMode) ?? ""
        ) ?? .automatic
        audioEnabled = defaults.bool(forKey: PreferenceKeys.audioEnabled)
        clipboardSyncEnabled = defaults.bool(forKey: PreferenceKeys.clipboardSyncEnabled)
        virtualDisplayEnabled = defaults.bool(forKey: PreferenceKeys.virtualDisplayEnabled)
        uhidKeyboardEnabled = defaults.bool(forKey: PreferenceKeys.uhidKeyboardEnabled)
        if defaults.object(forKey: PreferenceKeys.keepScreenAwake) == nil {
            keepScreenAwake = true
        } else {
            keepScreenAwake = defaults.bool(forKey: PreferenceKeys.keepScreenAwake)
        }
        lastWiFiAddress = defaults.string(forKey: PreferenceKeys.lastWiFiAddress) ?? ""
        lastWirelessServiceName = defaults.string(
            forKey: PreferenceKeys.lastWirelessServiceName
        ) ?? ""
        knownDevices = KnownDeviceLibrary.load(
            from: defaults,
            key: PreferenceKeys.knownDevices
        )
        hostPairedDevices = HostPairingStore.loadDevices(defaults: defaults)
        if autoHostPairingPending {
            selection = .guide
        } else if let lastSelectedID = defaults.string(forKey: PreferenceKeys.lastSelectedDeviceID) {
            if lastSelectedID.hasPrefix("host:") {
                let hostID = String(lastSelectedID.dropFirst("host:".count))
                if hostPairedDevices.contains(where: { $0.id == hostID }) {
                    selection = .hostDevice(hostID)
                }
            } else if knownDevices.contains(where: { $0.id == lastSelectedID }) {
                selection = .device(lastSelectedID)
            }
        }
    }

    var managedDevices: [ManagedDevice] {
        KnownDeviceLibrary.managedDevices(
            knownDevices: knownDevices,
            liveDevices: devices
        )
    }

    /// Legacy ADB records may contain several historical endpoints for one
    /// physical phone. Keep those aliases out of the user-facing device count,
    /// especially when the same phone already has a permanent Host identity.
    var nonHostManagedDevices: [ManagedDevice] {
        var seenNames = Set<String>()
        let hostNames = hostPairedDevices.map { normalizedDeviceName($0.name) }

        return managedDevices.filter { device in
            let name = normalizedDeviceName(device.displayName)
            let belongsToHost = hostNames.contains { hostName in
                hostName.contains(name) || name.contains(hostName)
            }
            guard !belongsToHost, seenNames.insert(name).inserted else { return false }
            return true
        }
    }

    var rememberedDeviceCount: Int {
        hostPairedDevices.count + nonHostManagedDevices.count
    }

    var selectedManagedDevice: ManagedDevice? {
        guard case let .device(id) = selection else { return nil }
        return managedDevices.first(where: { $0.id == id })
    }

    private func normalizedDeviceName(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func deviceNameMatchScore(_ hostName: String, _ deviceName: String) -> Int {
        guard hostName.count >= 4, deviceName.count >= 4 else { return 0 }
        if hostName == deviceName { return 4 }
        if hostName.contains(deviceName) || deviceName.contains(hostName) { return 3 }

        let hostTokens = Set(hostName.components(
            separatedBy: CharacterSet.alphanumerics.inverted
        ).filter { $0.count >= 4 })
        let deviceTokens = Set(deviceName.components(
            separatedBy: CharacterSet.alphanumerics.inverted
        ).filter { $0.count >= 4 })
        return hostTokens.intersection(deviceTokens).isEmpty ? 0 : 1
    }

    var selectedHostPairedDevice: HostPairedDevice? {
        guard case let .hostDevice(id) = selection else { return nil }
        return hostPairedDevices.first(where: { $0.id == id })
    }

    var selectedAuthenticatedHostDevice: AuthenticatedHostDevice? {
        guard case let .hostDevice(id) = selection else { return nil }
        return authenticatedHostDevices.first(where: { $0.id == id })
    }

    var selectedDevice: DeviceDescriptor? {
        selectedManagedDevice?.preferredTransport
    }

    var activeControlInputMode: ResolvedControlInputMode? {
        mirrorSession?.configuration.controlInputMode
    }

    /// Resolve a remembered Host identity to its corresponding local ADB
    /// record. A name match is deliberately accepted only when it has one
    /// clear winner, so a second same-model phone can never receive control by
    /// accident.
    func linkedManagedDevice(forHostDeviceID hostID: String) -> ManagedDevice? {
        guard let host = hostPairedDevices.first(where: { $0.id == hostID }) else {
            return nil
        }

        let hostName = normalizedDeviceName(host.name)
        let candidates = managedDevices.compactMap { device -> (ManagedDevice, Int)? in
            let score = [device.displayName, device.known.model]
                .compactMap { $0 }
                .map { deviceNameMatchScore(hostName, normalizedDeviceName($0)) }
                .max() ?? 0
            return score > 0 ? (device, score) : nil
        }

        guard let best = candidates.max(by: { lhs, rhs in lhs.1 < rhs.1 }) else {
            return nil
        }
        guard candidates.filter({ $0.1 == best.1 }).count == 1 else {
            return nil
        }
        return best.0
    }

    /// When a durable Host has not provided a usable screen/control channel,
    /// surface the already-authorized ADB transport behind the same device row
    /// rather than leaving the user on an apparently offline page.
    func preferredSidebarSelection(forHostDeviceID hostID: String) -> SidebarSelection {
        let usableHostControl = authenticatedHostDevices
            .first(where: { $0.id == hostID })
            .map(hasUsableHostControl) ?? false
        let linkedDevice = linkedManagedDevice(forHostDeviceID: hostID)
        if HostWorkspaceSelectionPolicy.shouldPreferADBWhenHostControlUnavailable(
            hasUsableHostControl: usableHostControl,
            hasAvailableADBTransport: linkedDevice?.isOnline == true
        ), let linkedDevice {
            return .device(linkedDevice.id)
        }
        return .hostDevice(hostID)
    }

    func isActivelyControlling(_ device: ManagedDevice) -> Bool {
        guard let mirrorSession, mirrorSession.process.isRunning else { return false }
        return mirrorSession.device.stableDeviceID == device.id
    }

    private func hasUsableHostControl(_ device: AuthenticatedHostDevice) -> Bool {
        device.screenSharingEnabled && device.commandsEnabled
    }

    /// Resolves a PIN recovery transport independently from the normal
    /// `ManagedDevice` projection. ADB can briefly report a Wi-Fi endpoint
    /// before its hardware serial has been enriched, while the Host workspace
    /// is already showing the secure lock screen. In that small window the
    /// normal grouping intentionally has no transport for the remembered
    /// hardware ID, which used to hide the PIN sheet even though the exact
    /// trusted ADB endpoint was online.
    ///
    /// This is deliberately stricter than a "first online device" fallback:
    /// the endpoint must map to a locally remembered, permanently trusted ADB
    /// record *and* have one unambiguous name match to the paired Host.
    private func directlyResolvedUnlockTransport(
        forHostDeviceID hostID: String,
        liveDevices: [DeviceDescriptor]
    ) -> DeviceDescriptor? {
        guard let host = hostPairedDevices.first(where: { $0.id == hostID }) else {
            return nil
        }

        let hostName = normalizedDeviceName(host.name)
        let candidates = liveDevices.compactMap { transport -> (DeviceDescriptor, Int)? in
            guard transport.availability == .device else { return nil }
            let known = knownDevices.first(where: {
                $0.id == transport.stableDeviceID
                    || $0.id == transport.serial
                    || $0.lastWiFiAddress == transport.serial
            })

            // An ADB endpoint in `device` state over a physical USB cable has
            // already passed Android's on-device RSA authorization. Permit
            // that exact local route even when the freshly merged library
            // record has not yet persisted its trust flag. Wi-Fi endpoints
            // remain restricted to an explicitly remembered trusted record.
            let isAuthorizedPhysicalUSB = transport.connectionMode == .usb
            guard isAuthorizedPhysicalUSB || known?.permanentlyTrustsThisMac == true else {
                return nil
            }

            let labels = [
                transport.displayName,
                transport.model,
                transport.product,
                known?.displayName,
                known?.model,
            ].compactMap { $0 }
            let score = labels
                .map { deviceNameMatchScore(hostName, normalizedDeviceName($0)) }
                .max() ?? 0
            return score > 0 ? (transport, score) : nil
        }

        guard let best = candidates.max(by: { $0.1 < $1.1 }) else { return nil }
        guard candidates.filter({ $0.1 == best.1 }).count == 1 else { return nil }
        return best.0
    }

    /// A PIN recovery request must not be dropped merely because the normal
    /// three-second device scan is still running. Query ADB once directly and
    /// merge the result into the observable device cache without taking over
    /// the Host workspace or its video session.
    @discardableResult
    private func refreshUnlockTransportCandidates() async -> [DeviceDescriptor] {
        guard let adbService else { return [] }
        do {
            let refreshed = try await adbService.listDevices(enrich: true)
            devices = refreshed
            knownDevices = KnownDeviceLibrary.merging(
                knownDevices: knownDevices,
                liveDevices: refreshed
            )
            return refreshed
        } catch {
            // The caller continues with the normal remembered-endpoint
            // recovery path and presents its final, actionable error only
            // after all bounded attempts are exhausted.
            return []
        }
    }

    /// Resolves the legacy ADB fallback used when an installed Host does not
    /// expose its authenticated gesture channel. Newer Host sessions perform
    /// PIN entry as encrypted keypad taps and do not need this transport.
    /// Resolve an unlock route against an optional fresh ADB snapshot. The
    /// explicit snapshot wins when present: a normal background scan may
    /// finish later with an older device list, but that must never erase the
    /// exact endpoint the owner just recovered for a PIN entry sheet.
    func unlockTransport(
        forHostDeviceID hostID: String,
        liveDevices: [DeviceDescriptor]? = nil
    ) -> DeviceDescriptor? {
        if let liveDevices,
           let transport = directlyResolvedUnlockTransport(
               forHostDeviceID: hostID,
               liveDevices: liveDevices
           ) {
            return transport
        }
        if let device = linkedManagedDevice(forHostDeviceID: hostID),
           let transport = device.preferredTransport,
           transport.availability == .device {
            return transport
        }
        return directlyResolvedUnlockTransport(
            forHostDeviceID: hostID,
            liveDevices: devices
        )
    }

    var canStartMirror: Bool {
        selectedDevice?.availability == .device && !connectionState.isActive
    }

    var selectedDeviceAllowsAutomaticControl: Bool {
        selectedManagedDevice?.known.effectiveAutomaticallyStartsControl ?? true
    }

    var activeConnectionMode: ConnectionMode? {
        mirrorSession?.device.connectionMode
    }

    func start() async {
        guard !started else { return }
        started = true
        let shouldBeginHostPairing = ProcessInfo.processInfo.arguments.contains("--pair-host")
        if shouldBeginHostPairing {
            await beginHostPairing()
        }
        await initializeRuntime()
        let pairedDevice = await connectDiscoveredWirelessDeviceIfPossible(silent: true)
        if pairedDevice == nil {
            await reconnectRememberedWiFiIfPossible()
        }
        await refreshDevices(silent: true)
        await discoverHostDevices(silent: true)
        // The private ADB daemon is started during runtime validation. On
        // some macOS/Android combinations its first TLS reconnect can race
        // that startup, even though the paired Host is already online. Make
        // one quiet second pass after Host discovery instead of making the
        // owner wait for the 30-second background recovery cadence.
        await restoreRememberedUnlockTransportIfNeeded()
        let preferredDevice = pairedDevice
            ?? devices.first(where: {
                $0.serial == lastWiFiAddress && $0.availability == .device
            })
            ?? devices.first(where: {
                $0.connectionMode == .wifi && $0.availability == .device
            })
            ?? devices.first(where: { $0.availability == .device })
        let usableHostDevice = authenticatedHostDevices.first(where: hasUsableHostControl)
        if shouldBeginHostPairing, selection != .guide {
            selection = .guide
        } else if HostWorkspaceSelectionPolicy.shouldPreferADBForAutoStart(
            autoStartPending: autoStartPending,
            hasAvailableADBTransport: preferredDevice != nil,
            hasUsableHostControl: usableHostDevice != nil
        ), let preferredDevice {
            selection = .device(preferredDevice.stableDeviceID)
        } else if let hostDevice = usableHostDevice {
            selection = .hostDevice(hostDevice.id)
            // The Host workspace starts its own encrypted video session. Do
            // not leave the launcher intent pending, otherwise the first ADB
            // refresh can race in and start a second scrcpy session for the
            // same phone (causing flashing and competing input paths).
            autoStartPending = false
        } else if let preferredDevice {
            selection = .device(preferredDevice.stableDeviceID)
        } else if let hostDevice = authenticatedHostDevices.first {
            selection = .hostDevice(hostDevice.id)
        } else if let pairedHost = hostPairedDevices.first {
            selection = .hostDevice(pairedHost.id)
        } else if case .guide = selection, managedDevices.count == 1 {
            selection = .device(managedDevices[0].id)
        }
        if autoStartPending, canStartMirror, selectedDeviceAllowsAutomaticControl {
            autoStartPending = false
            await startMirror()
        }

        scanTask = Task { [weak self] in
            var scanCount = 0
            while !Task.isCancelled {
                await self?.refreshDevices(silent: true)
                if self?.autoStartPending == true,
                   self?.canStartMirror == true,
                   self?.selectedDeviceAllowsAutomaticControl == true {
                    self?.autoStartPending = false
                    await self?.startMirror()
                }
                if let self,
                   self.shouldResumeControl,
                   self.mirrorSession == nil,
                   self.canStartMirror,
                   !self.connectionState.isActive,
                   self.lastBackgroundResumeAttempt.map({ Date().timeIntervalSince($0) >= 30 }) ?? true,
                   let device = self.selectedDevice {
                    self.lastBackgroundResumeAttempt = .now
                    await self.startMirror(device: device, reconnecting: true)
                }
                scanCount += 1
                if scanCount.isMultiple(of: 10) {
                    if let self, self.mirrorSession == nil {
                        if let pairedDevice = await self.connectDiscoveredWirelessDeviceIfPossible(
                            silent: true
                        ) {
                            await self.refreshDevices(silent: true)
                            // A Host workspace is the owner's chosen primary
                            // control surface. A background ADB discovery may
                            // restore a PIN path, but must not pull the UI away
                            // from the long-term paired phone.
                            if HostWorkspaceSelectionPolicy.shouldPromoteDiscoveredADBTransport(
                                autoStartPending: self.autoStartPending,
                                isHostWorkspaceSelected: self.selectedHostPairedDevice != nil,
                                hasSelectedADBDevice: self.selectedDevice != nil
                            ) {
                                self.selection = .device(pairedDevice.stableDeviceID)
                            }
                            if self.autoStartPending,
                               self.canStartMirror,
                               self.selectedDeviceAllowsAutomaticControl {
                                self.autoStartPending = false
                                await self.startMirror()
                            }
                        } else {
                            await self.restoreRememberedUnlockTransportIfNeeded()
                        }
                    }
                    await self?.discoverHostDevices(silent: true)
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func recheckTools() async {
        await initializeRuntime()
        await refreshDevices()
    }

    func refreshDevices(silent: Bool = false) async {
        guard let adbService else { return }
        guard !isScanning else { return }

        isScanning = true
        if !connectionState.isActive { connectionState = .scanning }
        defer { isScanning = false }

        do {
            let refreshed = try await adbService.listDevices(enrich: true)
            let changed = refreshed != devices
            devices = refreshed
            knownDevices = KnownDeviceLibrary.merging(
                knownDevices: knownDevices,
                liveDevices: refreshed
            )
            let automaticTransport = refreshed.first(where: {
                $0.serial == lastWiFiAddress && $0.availability == .device
            }) ?? refreshed.first(where: {
                $0.connectionMode == .wifi && $0.availability == .device
            }) ?? refreshed.first(where: { $0.availability == .device })
            let hasUsableHostControl = authenticatedHostDevices.contains(where: hasUsableHostControl)

            if HostWorkspaceSelectionPolicy.shouldPreferADBForAutoStart(
                autoStartPending: autoStartPending,
                hasAvailableADBTransport: automaticTransport != nil,
                hasUsableHostControl: hasUsableHostControl
            ), let automaticTransport {
                selection = .device(automaticTransport.stableDeviceID)
            } else {
                if hasUsableHostControl {
                    autoStartPending = false
                }
                reconcileSelection()
            }

            if !connectionState.isActive {
                updatePassiveConnectionState()
            }
            if changed, !silent {
                addLog(.success, "设备列表已刷新，共发现 \(managedDevices.count) 台设备")
            }
            if changed {
                await synchronizePermanentTrustStatus(for: refreshed)
            }
        } catch {
            if !connectionState.isActive {
                connectionState = .failed(message: error.localizedDescription)
            }
            if !silent { addLog(.error, error.localizedDescription) }
        }
    }

    func startMirror() async {
        guard let device = selectedDevice else {
            present(SessionError.noDevice)
            return
        }
        await startMirror(device: device, reconnecting: false)
    }

    func stopMirror() {
        autoStartPending = false
        shouldResumeControl = false
        lastBackgroundResumeAttempt = nil
        isStopping = true
        monitorTask?.cancel()
        monitorTask = nil
        inputHealthTask?.cancel()
        inputHealthTask = nil
        keepAwakeTask?.cancel()
        keepAwakeTask = nil
        mirrorSession?.stop()
        mirrorSession = nil
        connectionState = .stopped
        addLog(.info, "已停止投屏控制会话")
        // Deliberately NOT reset here: a cancelled reconnect continuation
        // (its `Task.sleep` swallows cancellation) resumes after this method
        // returns and re-checks `isStopping`. The flag is cleared at the
        // start of the next `startMirror` instead, so the stop intent stays
        // visible to every in-flight retry loop.
    }

    func resolvedControlInputMode(for device: ManagedDevice) -> ResolvedControlInputMode {
        guard let transport = device.preferredTransport else { return .directTouch }
        return resolvedControlInputMode(for: transport)
    }

    private func resolvedControlInputMode(for device: DeviceDescriptor) -> ResolvedControlInputMode {
        if controlInputMode == .automatic,
           let learnedMode = knownDevices.first(where: { $0.id == device.stableDeviceID })?
            .verifiedControlInputMode {
            return learnedMode
        }
        return controlInputMode.resolved(for: device)
    }

    func setControlInputMode(_ newValue: ControlInputMode) {
        guard controlInputMode != newValue else { return }
        controlInputMode = newValue

        guard mirrorSession != nil, selectedDevice?.availability == .device else {
            addLog(.info, "点击方式已设为“\(newValue.title)”，下次控制时生效")
            return
        }

        addLog(.info, "点击方式已设为“\(newValue.title)”，正在重新建立控制画面")
        Task { [weak self] in
            guard let self else { return }
            self.stopMirror()
            try? await Task.sleep(for: .milliseconds(260))
            guard self.selectedDevice?.availability == .device else { return }
            await self.startMirror()
        }
    }

    /// Clears only a device-specific automatic fallback and restarts the
    /// current session through the natural direct-touch path. This is useful
    /// after a system update or after the owner enables the Android security
    /// setting that permits simulated input.
    func retryAutomaticDirectTouch(for device: ManagedDevice) {
        updateKnownDevice(id: device.id) { $0.verifiedControlInputMode = nil }
        controlInputMode = .automatic

        guard mirrorSession != nil, selectedDevice?.availability == .device else {
            addLog(.info, "将重新检测直接点击方式；下次开始控制时生效")
            return
        }

        addLog(.info, "正在重新检测直接点击方式")
        Task { [weak self] in
            guard let self else { return }
            self.stopMirror()
            try? await Task.sleep(for: .milliseconds(260))
            guard self.selectedDevice?.availability == .device else { return }
            await self.startMirror()
        }
    }

    func configureWiFi() async {
        guard let managedDevice = selectedManagedDevice,
              let device = managedDevice.usbTransport,
              device.availability == .device
        else {
            present(SessionError.noDevice)
            return
        }
        guard let adbService else { return }

        if mirrorSession != nil { stopMirror() }
        isConfiguringWiFi = true
        connectionState = .connecting
        addLog(.info, "正在将手机切换到局域网 ADB 模式")
        defer { isConfiguringWiFi = false }

        do {
            try await adbService.configurePermanentTrust(on: device.serial)
            updateKnownDevice(id: managedDevice.id) {
                $0.permanentlyTrustsThisMac = true
            }
            addLog(.success, "这台 Mac 已保存为手机的长期可信调试设备")
        } catch {
            addLog(.warning, "Wi-Fi 仍可继续配置，但长期信任设置未生效：\(error.localizedDescription)")
        }

        if let pairedDevice = await connectDiscoveredWirelessDeviceIfPossible(silent: true) {
            await refreshDevices(silent: true)
            selection = .device(pairedDevice.stableDeviceID)
            connectionState = .idle
            addLog(.success, "已使用 Android 系统无线调试配对；以后端口变化会自动发现")
            return
        }

        do {
            let endpoint = try await adbService.enableWiFi(for: device.serial)
            lastWiFiAddress = endpoint
            addLog(.success, "Wi-Fi 连接已建立，可以拔下数据线")
            await refreshDevices(silent: true)
            if let wirelessDevice = devices.first(where: { $0.serial == endpoint }) {
                selection = .device(wirelessDevice.stableDeviceID)
            }
            connectionState = .idle
        } catch {
            present(error)
        }
    }

    func reconnectLastWiFi() async {
        connectionState = .connecting
        if let pairedDevice = await connectDiscoveredWirelessDeviceIfPossible(silent: true) {
            await refreshDevices(silent: true)
            selection = .device(pairedDevice.stableDeviceID)
            connectionState = .idle
            addLog(.success, "已自动发现并连接配对手机")
            return
        }

        var addresses = [selectedManagedDevice?.known.lastWiFiAddress]
            .compactMap { $0 }
        addresses.append(contentsOf: knownDevices.compactMap(\.lastWiFiAddress))
        if !lastWiFiAddress.isEmpty { addresses.append(lastWiFiAddress) }
        addresses = addresses.reduce(into: []) { result, address in
            if !result.contains(address) { result.append(address) }
        }

        guard !addresses.isEmpty else {
            present(SessionError.invalidAddress)
            return
        }
        guard let adbService else { return }

        var lastError: Error?
        for address in addresses {
            do {
                let device = try await adbService.connectWiFi(address: address)
                await refreshDevices(silent: true)
                selection = .device(device.stableDeviceID)
                connectionState = .idle
                addLog(.success, "已重新连接记住的 Wi-Fi 设备")
                return
            } catch {
                lastError = error
            }
        }
        present(lastError ?? SessionError.connectionFailed("记住的无线地址暂时不可用"))
    }

    /// Restores an already-authorized local ADB path without changing the
    /// user's current Host workspace. This remains a compatibility fallback
    /// for an older Host or a phone whose accessibility gesture permission is
    /// unavailable; a ready Host gesture channel unlocks without USB.
    ///
    /// This deliberately tries both Android's dynamic Wireless Debugging
    /// service and the last known endpoint.  Dynamic mDNS advertising is not
    /// guaranteed to be visible immediately after a phone wakes, while a
    /// still-valid remembered TLS endpoint often remains usable.
    func recoverUnlockTransport(forHostDeviceID hostID: String) async -> DeviceDescriptor? {
        // Always take one fresh ADB snapshot before presenting a PIN field.
        // A cached `.device` record can be a few seconds old when Android
        // rotates its Wireless Debugging port after sleep; opening a sheet for
        // that stale route makes the owner enter a PIN only to hit a transport
        // error. The direct query is purpose-built for lock-screen recovery
        // and does not wait for the normal discovery cadence.
        let initialSnapshot = await refreshUnlockTransportCandidates()
        if let transport = unlockTransport(
            forHostDeviceID: hostID,
            liveDevices: initialSnapshot
        ) {
            addLog(.success, "已恢复本机 PIN 解锁通道")
            return transport
        }

        // If a momentary ADB refresh itself fails, retain the last explicitly
        // online trusted route as a best-effort fallback rather than hiding
        // the recovery action outright. `UnlockPhoneSheet` still validates
        // the route by preparing Android's PIN surface before it accepts any
        // digits from the owner.
        if let transport = unlockTransport(forHostDeviceID: hostID) {
            return transport
        }

        _ = await connectDiscoveredWirelessDeviceIfPossible(silent: true)
        await reconnectRememberedWiFiIfPossible()

        // A background device scan may be in flight when the owner presses
        // the lock-screen action.  Make a few small, bounded refresh attempts
        // rather than leaving the recovery control silently unavailable.
        for attempt in 0..<3 {
            let snapshot = await refreshUnlockTransportCandidates()
            if let transport = unlockTransport(
                forHostDeviceID: hostID,
                liveDevices: snapshot
            ) {
                addLog(.success, "已恢复本机 PIN 解锁通道")
                return transport
            }
            if attempt < 2 {
                try? await Task.sleep(for: .milliseconds(250))
            }
        }

        addLog(.warning, "未找到可用于 PIN 解锁的已信任 ADB 通道")
        return nil
    }

    func discoverPairedWiFi() async {
        guard !connectionState.isActive else { return }
        connectionState = .connecting

        guard let pairedDevice = await connectDiscoveredWirelessDeviceIfPossible(silent: false) else {
            present(SessionError.connectionFailed(
                "未发现已配对手机。请确认手机已开启“无线调试”，并与 Mac 连接同一 Wi-Fi。"
            ))
            return
        }

        await refreshDevices(silent: true)
        selection = .device(pairedDevice.stableDeviceID)
        connectionState = .idle
    }

    func beginHostPairing() async {
        hostPairingExpiryTask?.cancel()
        hostPairingState = .preparing

        do {
            let invitation = try await hostPairingService.start { [weak self] device in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.hostPairingExpiryTask?.cancel()
                    self.hostPairingExpiryTask = nil
                    self.removeExportedPairingInvitation()
                    self.hostPairedDevices = HostPairingStore.loadDevices(
                        defaults: self.preferences
                    )
                    self.hostPairingState = .paired(deviceName: device.name)
                    self.addLog(.success, "已与 \(device.name) 建立长期安全配对")
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(1))
                        await self?.discoverHostDevices(silent: false)
                    }
                }
            }
            hostPairingState = .ready(invitation)
            exportPairingInvitationForLocalDiagnostics(invitation)
            addLog(.info, "已创建两分钟有效的本地配对二维码")

            hostPairingExpiryTask = Task { [weak self] in
                let delay = max(0, invitation.expiresAt.timeIntervalSinceNow)
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                if case let .ready(current) = self.hostPairingState,
                   current.id == invitation.id {
                    self.hostPairingState = .failed(message: "二维码已过期，请重新生成")
                }
            }
        } catch {
            hostPairingState = .failed(message: error.localizedDescription)
            addLog(.error, error.localizedDescription)
        }
    }

    func cancelHostPairing() {
        hostPairingService.cancel()
        removeExportedPairingInvitation()
        hostPairingExpiryTask?.cancel()
        hostPairingExpiryTask = nil
        hostPairingState = .idle
    }

    func beginHostInstallation() async {
        cancelHostInstallation()
        hostInstallerState = .preparing

        guard let packageURL = bundledHostPackageURL() else {
            hostInstallerState = .failed(
                message: LocalAPKDistributionError.packageUnavailable.localizedDescription
            )
            return
        }

        do {
            let invitation = try await hostInstallerService.start(packageURL: packageURL)
            hostInstallerState = .ready(invitation)
            addLog(.info, "已创建十分钟有效的本地手机端安装二维码")

            hostInstallerExpiryTask = Task { [weak self] in
                let delay = max(0, invitation.expiresAt.timeIntervalSinceNow)
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                if case let .ready(current) = self.hostInstallerState,
                   current.id == invitation.id {
                    self.hostInstallerService.stop()
                    self.hostInstallerState = .failed(message: "本地下载二维码已过期，请重新生成")
                }
            }
        } catch {
            hostInstallerState = .failed(message: error.localizedDescription)
            addLog(.warning, "无法准备本地手机端安装：\(error.localizedDescription)")
        }
    }

    func cancelHostInstallation() {
        hostInstallerService.stop()
        hostInstallerExpiryTask?.cancel()
        hostInstallerExpiryTask = nil
        hostInstallerState = .idle
    }

    func consumeAutomaticHostPairingRequest() -> Bool {
        guard autoHostPairingPending else { return false }
        autoHostPairingPending = false
        return true
    }

    private func exportPairingInvitationForLocalDiagnostics(
        _ invitation: HostPairingInvitation
    ) {
        guard let path = pairingInvitationExportPath,
              !path.isEmpty,
              let url = invitation.url
        else { return }

        let fileURL = URL(fileURLWithPath: path)
        do {
            try url.absoluteString.write(to: fileURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: fileURL.path
            )
        } catch {
            addLog(.warning, "无法导出本地配对诊断邀请")
        }
    }

    private func removeExportedPairingInvitation() {
        guard let path = pairingInvitationExportPath, !path.isEmpty else { return }
        try? FileManager.default.removeItem(atPath: path)
    }

    func forgetHostPairedDevice(id: String) {
        do {
            try HostPairingStore.remove(phoneID: id, defaults: preferences)
            hostPairedDevices = HostPairingStore.loadDevices(defaults: preferences)
            authenticatedHostDevices.removeAll { $0.id == id.lowercased() }
            if selection == .hostDevice(id) {
                selection = .guide
            }
            addLog(.info, "已移除手机 Host 的长期配对凭据")
        } catch {
            present(error)
        }
    }

    func discoverHostDevices(silent: Bool = false) async {
        guard !hostPairedDevices.isEmpty else {
            authenticatedHostDevices = []
            return
        }
        guard !isDiscoveringHostDevices else { return }
        // A remembered device is not offline until discovery has actually
        // completed. Clearing a stale failure before a new pass lets the UI
        // present an honest “recovering” state rather than briefly alarming
        // the owner every time the app wakes or Wi-Fi changes.
        hostDiscoveryErrorMessage = nil
        isDiscoveringHostDevices = true
        defer {
            isDiscoveringHostDevices = false
            hasCompletedInitialHostDiscovery = true
        }

        do {
            let discovered = try await hostLocalDiscovery.discoverAuthenticatedDevices()
            let changedIDs = Set(discovered.map(\.id)) != Set(authenticatedHostDevices.map(\.id))
            authenticatedHostDevices = discovered
            for device in discovered {
                HostPairingStore.markSeen(
                    phoneID: device.id,
                    at: device.authenticatedAt,
                    defaults: preferences
                )
            }
            hostPairedDevices = HostPairingStore.loadDevices(defaults: preferences)
            hostDiscoveryErrorMessage = discovered.isEmpty
                ? "同一局域网内暂时没有发现这台手机"
                : nil
            if let firstOnline = discovered.first,
               selection == .guide || selection == nil {
                selection = .hostDevice(firstOnline.id)
            }
            if let firstUsableHost = discovered.first(where: hasUsableHostControl),
               autoStartPending {
                // A Host that can already show and control the device wins
                // over the launcher fallback. This avoids opening scrcpy in
                // parallel with the long-term encrypted session.
                selection = .hostDevice(firstUsableHost.id)
                autoStartPending = false
            }
            if !silent || changedIDs {
                if discovered.isEmpty {
                    addLog(.info, "已配对手机 Host 当前不在局域网内")
                } else {
                    addLog(.success, "已自动发现并认证 \(discovered.count) 台手机 Host")
                }
            }
        } catch {
            authenticatedHostDevices = []
            hostDiscoveryErrorMessage = error.localizedDescription
            if !silent {
                addLog(.warning, "手机 Host 自动发现失败：\(error.localizedDescription)")
            }
        }
    }

    func performHostAction(_ action: HostRemoteAction, on deviceID: String) async {
        guard let device = authenticatedHostDevices.first(where: { $0.id == deviceID }) else {
            present(HostDiscoveryError.connectionFailed("设备当前不在线"))
            return
        }
        guard canPerformHostAction(action, on: deviceID) else {
            addLog(.warning, hostActionUnavailableMessage(for: action, on: device))
            return
        }
        do {
            // Sidebar / onboarding shortcuts use a one-shot authenticated
            // Host session rather than the live video session. Reuse the
            // same compatibility mapping as the control rail so left/right
            // works on the already-installed Host release as well.
            try await hostLocalDiscovery.perform(
                HostRemoteCommand.shortcut(for: action),
                on: device
            )
            addLog(.info, "已通过安全 Host 通道发送“\(action.title)”")
        } catch {
            present(error)
        }
    }

    /// Context menus, keyboard shortcuts, and the visible control rail all
    /// ask this same policy before offering an action.  This prevents a stale
    /// menu from sending normal navigation while Android is showing its
    /// protected lock surface, or a swipe while gesture injection is off.
    func canPerformHostAction(_ action: HostRemoteAction, on deviceID: String) -> Bool {
        guard let device = authenticatedHostDevices.first(where: { $0.id == deviceID }) else {
            return false
        }
        return HostControlPresentation.allows(
            action,
            hasActiveSession: true,
            commandsEnabled: device.commandsEnabled,
            gesturesEnabled: device.gesturesEnabled ?? device.commandsEnabled,
            screenLocked: device.screenLocked ?? false
        )
    }

    /// Video frames carry the freshest lock / gesture capability flags. Keep
    /// the shared Host record in sync with those frames so a menu shortcut or
    /// sidebar action cannot remain enabled for up to the next discovery pass
    /// after the owner locks the phone or Android withdraws touch injection.
    func updateAuthenticatedHostCapabilities(
        for deviceID: String,
        commandsEnabled: Bool?,
        gesturesEnabled: Bool?,
        screenLocked: Bool?
    ) {
        guard let index = authenticatedHostDevices.firstIndex(where: { $0.id == deviceID }) else {
            return
        }
        let current = authenticatedHostDevices[index]
        let updated = AuthenticatedHostDevice(
            id: current.id,
            serviceName: current.serviceName,
            host: current.host,
            port: current.port,
            accessibilityEnabled: current.accessibilityEnabled,
            commandsEnabled: commandsEnabled ?? current.commandsEnabled,
            gesturesEnabled: gesturesEnabled ?? current.gesturesEnabled,
            screenSharingEnabled: current.screenSharingEnabled,
            screenLocked: screenLocked ?? current.screenLocked,
            authenticatedAt: current.authenticatedAt
        )
        guard updated != current else { return }
        authenticatedHostDevices[index] = updated
    }

    private func hostActionUnavailableMessage(
        for action: HostRemoteAction,
        on device: AuthenticatedHostDevice
    ) -> String {
        if (device.screenLocked ?? false), !action.remainsAvailableWhileScreenLocked {
            return "手机处于锁屏安全画面，请先完成安全解锁再使用“\(action.title)”"
        }
        if action.requiresTouchGesture,
           !(device.gesturesEnabled ?? device.commandsEnabled) {
            return "手机尚未允许点击与滑动；请先开启“远程手机控制”"
        }
        return "手机尚未开放“\(action.title)”所需的远程控制权限"
    }

    func disconnectSelectedWiFi() async {
        guard let managedDevice = selectedManagedDevice,
              let device = managedDevice.wifiTransport,
              let adbService
        else { return }

        if mirrorSession != nil { stopMirror() }
        do {
            try await adbService.disconnectWiFi(address: device.serial)
            addLog(.info, "已断开 Mac 侧 Wi-Fi ADB 会话")
            selection = .device(managedDevice.id)
            await refreshDevices(silent: true)
        } catch {
            present(error)
        }
    }

    func configurePermanentTrust() async {
        guard let managedDevice = selectedManagedDevice,
              let device = managedDevice.preferredTransport,
              device.availability == .device,
              let adbService
        else {
            present(SessionError.noDevice)
            return
        }

        isConfiguringTrust = true
        defer { isConfiguringTrust = false }
        do {
            try await adbService.configurePermanentTrust(on: device.serial)
            updateKnownDevice(id: managedDevice.id) {
                $0.permanentlyTrustsThisMac = true
            }
            addLog(.success, "已长期信任这台 Mac；ADB 授权密钥不会因闲置自动过期")
        } catch {
            present(error)
        }
    }

    func forgetSelectedDevice() {
        guard let managedDevice = selectedManagedDevice else { return }
        if mirrorSession != nil { stopMirror() }
        knownDevices.removeAll { $0.id == managedDevice.id }
        selection = .guide
        addLog(.info, "已从本机设备库移除该手机")
    }

    func renameDevice(id: String, to proposedName: String) {
        let trimmed = proposedName.trimmingCharacters(in: .whitespacesAndNewlines)
        updateKnownDevice(id: id) {
            $0.customName = trimmed.isEmpty ? nil : String(trimmed.prefix(32))
        }
        addLog(.info, trimmed.isEmpty ? "已恢复设备默认名称" : "已更新设备名称")
    }

    func setConnectionPreference(_ preference: ConnectionPreference, for id: String) {
        updateKnownDevice(id: id) {
            $0.connectionPreference = preference
        }
        addLog(.info, "设备连接偏好已设为“\(preference.title)”")
    }

    func setAutomaticControl(_ enabled: Bool, for id: String) {
        updateKnownDevice(id: id) {
            $0.automaticallyStartsControl = enabled
        }
        if !enabled, selectedManagedDevice?.id == id {
            autoStartPending = false
        }
        addLog(.info, enabled ? "已开启设备上线后自动控制" : "已关闭设备上线后自动控制")
    }

    func perform(_ action: RemoteControlAction) async {
        guard let serial = mirrorSession?.device.serial ?? selectedDevice?.serial,
              let adbService
        else { return }

        do {
            try await adbService.perform(action, on: serial)
            if case .sleep = action {
                keepScreenAwake = false
            }
            addLog(.info, "已发送“\(action.title)”指令")
        } catch {
            present(error)
        }
    }

    func prepareUnlock(on serial: String) async -> String? {
        guard let adbService else { return SessionError.noDevice.localizedDescription }
        keepScreenAwake = true
        isUnlocking = true
        defer { isUnlocking = false }

        do {
            try await adbService.prepareUnlock(on: serial)
            addLog(.info, "已打开手机安全解锁界面")
            return nil
        } catch {
            let message = PrivacySanitizer.log(error.localizedDescription)
            addLog(.warning, "无法打开解锁界面：\(message)")
            return message
        }
    }

    func unlockPhone(withCredential credential: String, on serial: String) async -> String? {
        guard let adbService else { return SessionError.noDevice.localizedDescription }
        isUnlocking = true
        defer { isUnlocking = false }

        do {
            try await adbService.submitCredential(credential, on: serial)
            addLog(.success, "手机已解锁；锁屏密码未保存")
            return nil
        } catch {
            // Never include the credential in diagnostics or user feedback.
            let message = PrivacySanitizer.log(error.localizedDescription)
            addLog(.warning, "手机解锁未完成：\(message)")
            return message
        }
    }

    func copyDiagnostics() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let text = diagnostics.map {
            "[\(formatter.string(from: $0.date))] [\($0.level.rawValue.uppercased())] \($0.message)"
        }.joined(separator: "\n")

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func clearDiagnostics() {
        diagnostics.removeAll()
    }

    /// Writes a full self-service diagnostic report (environment snapshot,
    /// sanitised app log, recent unified log) to a temporary file and
    /// reveals it in Finder so the owner can attach it to a bug report.
    func exportDiagnostics() {
        let entries = diagnostics
        Task.detached(priority: .userInitiated) {
            let text = DiagnosticReportBuilder.reportText(
                environment: DiagnosticReportBuilder.environmentSnapshot(),
                entries: entries,
                osLogLines: DiagnosticReportBuilder.recentOSLogLines()
            )
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "LinkDock诊断报告-\(formatter.string(from: .now)).txt",
                    isDirectory: false
                )
            do {
                try text.write(to: destination, atomically: true, encoding: .utf8)
                await MainActor.run {
                    NSWorkspace.shared.activateFileViewerSelecting([destination])
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.addLog(.error, "诊断报告导出失败：\(error.localizedDescription)")
                }
            }
        }
    }

    func reloadPreferences() {
        let defaults = preferences
        selectedProfile = StreamProfile(
            rawValue: defaults.string(forKey: PreferenceKeys.streamProfile) ?? ""
        ) ?? .balanced
        controlInputMode = ControlInputMode(
            rawValue: defaults.string(forKey: PreferenceKeys.controlInputMode) ?? ""
        ) ?? .automatic
        audioEnabled = defaults.bool(forKey: PreferenceKeys.audioEnabled)
        clipboardSyncEnabled = defaults.bool(forKey: PreferenceKeys.clipboardSyncEnabled)
        virtualDisplayEnabled = defaults.bool(forKey: PreferenceKeys.virtualDisplayEnabled)
        uhidKeyboardEnabled = defaults.bool(forKey: PreferenceKeys.uhidKeyboardEnabled)
        if defaults.object(forKey: PreferenceKeys.keepScreenAwake) == nil {
            keepScreenAwake = true
        } else {
            keepScreenAwake = defaults.bool(forKey: PreferenceKeys.keepScreenAwake)
        }
    }

    func shutdown() {
        scanTask?.cancel()
        monitorTask?.cancel()
        inputHealthTask?.cancel()
        keepAwakeTask?.cancel()
        mirrorSession?.stop()
        hostPairingService.cancel()
        hostPairingExpiryTask?.cancel()
        cancelHostInstallation()
        RuntimeCleanup.shared.terminateAll()
    }

    private func bundledHostPackageURL() -> URL? {
        let fileManager = FileManager.default
        let launcherResources = ProcessInfo.processInfo.environment[
            "REMOTE_PHONE_BUNDLE_RESOURCES_DIR"
        ].map(URL.init(fileURLWithPath:))
        let candidates = [
            launcherResources,
            Bundle.main.resourceURL,
            URL(fileURLWithPath: fileManager.currentDirectoryPath)
                .appendingPathComponent("dist/LinkDock.app/Contents/Resources"),
        ].compactMap { $0 }

        return candidates
            .map { $0.appendingPathComponent("RemotePhoneHost.apk") }
            .first(where: { fileManager.fileExists(atPath: $0.path) })
    }

    private func initializeRuntime() async {
        toolReadiness = .checking
        do {
            let runtime = try ToolRuntime.discover()
            let adb = ADBService(runtime: runtime)
            let mirror = MirrorService(runtime: runtime)

            async let adbVersion = adb.version()
            async let scrcpyVersion = mirror.version()
            let versions = try await (adbVersion, scrcpyVersion)

            self.runtime = runtime
            RuntimeCleanup.shared.configure(runtime: runtime)
            adbService = adb
            mirrorService = mirror
            wirelessDiscovery = WirelessADBDiscovery()
            toolReadiness = .ready(
                scrcpyVersion: versions.1,
                adbVersion: versions.0
            )
            addLog(.success, "ADB 与 scrcpy 运行组件校验通过")
        } catch {
            runtime = nil
            adbService = nil
            mirrorService = nil
            wirelessDiscovery = nil
            toolReadiness = .unavailable(message: error.localizedDescription)
            addLog(.warning, error.localizedDescription)
        }
    }

    private func reconnectRememberedWiFiIfPossible(silent: Bool = false) async {
        guard let adbService else { return }
        var addresses = knownDevices.compactMap(\.lastWiFiAddress)
        if !lastWiFiAddress.isEmpty, !addresses.contains(lastWiFiAddress) {
            addresses.append(lastWiFiAddress)
        }
        guard !addresses.isEmpty else { return }

        let visibleDevices = (try? await adbService.listDevices(enrich: false)) ?? []
        for address in addresses where !visibleDevices.contains(where: {
            $0.serial == address && $0.availability == .device
        }) {
            do {
                let device = try await adbService.connectWiFi(address: address)
                remember(device: device)
                if !silent {
                    addLog(.success, "已自动连接记住的 Wi-Fi 设备")
                }
            } catch {
                // A stale address never blocks startup. Bonjour discovery may
                // replace it with the phone's new dynamic TLS port later.
                if !silent {
                    addLog(.warning, "记住的 Wi-Fi 设备暂时不可用：\(error.localizedDescription)")
                }
            }
        }
    }

    /// A Host pairing survives IP/port changes, but the optional local ADB
    /// path used for the explicit PIN sheet can reconnect a little later than
    /// the Host service after a reboot or Wi-Fi handoff. Keep attempting the
    /// remembered endpoint in the background for paired Hosts so the owner
    /// does not have to rediscover a hidden recovery action at lock time.
    private func restoreRememberedUnlockTransportIfNeeded() async {
        guard !hostPairedDevices.isEmpty,
              !hostPairedDevices.contains(where: { unlockTransport(forHostDeviceID: $0.id) != nil })
        else { return }

        await reconnectRememberedWiFiIfPossible(silent: true)
        await refreshDevices(silent: true)
    }

    private func connectDiscoveredWirelessDeviceIfPossible(
        silent: Bool
    ) async -> DeviceDescriptor? {
        guard let adbService, let wirelessDiscovery, !isDiscoveringPairedWiFi else { return nil }

        isDiscoveringPairedWiFi = true
        defer { isDiscoveringPairedWiFi = false }

        do {
            let discovered = try await wirelessDiscovery.discover()
            let endpoints = discovered.sorted { lhs, rhs in
                if lhs.serviceName == lastWirelessServiceName { return true }
                if rhs.serviceName == lastWirelessServiceName { return false }
                return lhs.serviceName < rhs.serviceName
            }

            var lastError: Error?
            for endpoint in endpoints {
                do {
                    let device = try await adbService.connectWiFi(address: endpoint.address)
                    let changedEndpoint = lastWiFiAddress != endpoint.address
                    lastWiFiAddress = endpoint.address
                    lastWirelessServiceName = endpoint.serviceName
                    remember(
                        device: device,
                        wirelessAddress: endpoint.address,
                        serviceName: endpoint.serviceName
                    )
                    if changedEndpoint || !silent {
                        addLog(.success, "已通过系统无线调试自动发现并连接配对手机")
                    }
                    return device
                } catch {
                    lastError = error
                }
            }

            if let lastError, !silent {
                addLog(.warning, "发现了无线调试服务，但连接失败：\(lastError.localizedDescription)")
            } else if endpoints.isEmpty, !silent {
                addLog(.warning, "局域网中没有发现已配对的 Android 无线调试服务")
            }
        } catch {
            if !silent {
                addLog(.warning, "无线调试自动发现失败：\(error.localizedDescription)")
            }
        }
        return nil
    }

    private func startMirror(device: DeviceDescriptor, reconnecting: Bool) async {
        guard device.availability == .device else {
            present(device.availability == .unauthorized ? SessionError.unauthorized : SessionError.offline)
            return
        }
        guard let mirrorService else {
            present(SessionError.toolsMissing("scrcpy"))
            return
        }

        reloadPreferences()
        connectionState = reconnecting ? .reconnecting(attempt: 1) : .connecting
        isStopping = false
        let resolvedInputMode = resolvedControlInputMode(for: device)

        var attempts: [MirrorConfiguration] = []
        var candidate: StreamProfile? = selectedProfile
        while let profile = candidate {
            if audioEnabled {
                attempts.append(MirrorConfiguration(
                    profile: profile,
                    controlInputMode: resolvedInputMode,
                    audioEnabled: true,
                    clipboardSyncEnabled: clipboardSyncEnabled,
                    virtualDisplayEnabled: virtualDisplayEnabled,
                    uhidKeyboardEnabled: uhidKeyboardEnabled
                ))
            }
            attempts.append(MirrorConfiguration(
                profile: profile,
                controlInputMode: resolvedInputMode,
                audioEnabled: false,
                clipboardSyncEnabled: clipboardSyncEnabled,
                virtualDisplayEnabled: virtualDisplayEnabled,
                uhidKeyboardEnabled: uhidKeyboardEnabled
            ))
            candidate = profile.fallback
        }

        var lastError: Error?
        for configuration in attempts {
            do {
                let session = try await mirrorService.start(
                    device: device,
                    configuration: configuration
                )
                mirrorSession = session
                shouldResumeControl = true
                lastBackgroundResumeAttempt = nil
                selectedProfile = configuration.profile
                connectionState = .connected
                addLog(
                    .success,
                    "投屏已启动：\(configuration.profile.title)，\(configuration.controlInputMode.title)，音频\(configuration.audioEnabled ? "开启" : "关闭")"
                )
                scheduleMirrorViewerReveal(for: session)
                maintainDeviceAwake(session)
                monitor(session)
                monitorInputCompatibility(for: session)
                return
            } catch {
                lastError = error
                addLog(.warning, "启动参数不兼容，正在降级重试：\(error.localizedDescription)")
            }
        }

        present(lastError ?? SessionError.mirrorFailed("所有兼容档位均启动失败"))
    }

    private func monitor(_ session: MirrorSession) {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            let result = await session.process.waitForExit()
            guard !Task.isCancelled else { return }
            await self?.handleMirrorExit(session: session, result: result)
        }
    }

    /// scrcpy keeps the video session alive when a vendor ROM rejects an SDK
    /// input event, so waiting for process exit would leave the user staring at
    /// a perfectly healthy but unclickable screen. Watch its bounded live log
    /// and re-create exactly one automatic session with the physical-mouse
    /// fallback when that explicit failure appears.
    private func monitorInputCompatibility(for session: MirrorSession) {
        inputHealthTask?.cancel()
        guard controlInputMode == .automatic,
              session.configuration.controlInputMode == .directTouch
        else {
            inputHealthTask = nil
            return
        }

        inputHealthTask = Task { [weak self, weak session] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled,
                      let self,
                      let session,
                      self.mirrorSession === session,
                      self.connectionState == .connected
                else { return }

                guard ControlInputRecoveryPolicy.shouldFallbackToCompatibilityMouse(
                    userPreference: self.controlInputMode,
                    activeMode: session.configuration.controlInputMode,
                    processOutput: session.process.combinedOutputSnapshot
                ) else { continue }

                await self.recoverInputCompatibility(for: session)
                return
            }
        }
    }

    private func recoverInputCompatibility(for session: MirrorSession) async {
        guard mirrorSession === session,
              controlInputMode == .automatic,
              session.configuration.controlInputMode == .directTouch
        else { return }

        updateKnownDevice(id: session.device.stableDeviceID) {
            $0.verifiedControlInputMode = .compatibilityMouse
        }
        addLog(.warning, "手机拒绝普通直点，已自动切换到兼容鼠标并重建控制画面")

        inputHealthTask?.cancel()
        inputHealthTask = nil
        monitorTask?.cancel()
        monitorTask = nil
        keepAwakeTask?.cancel()
        keepAwakeTask = nil
        mirrorSession = nil
        session.stop()
        connectionState = .connecting

        try? await Task.sleep(for: .milliseconds(260))
        guard !Task.isCancelled, !isStopping, session.device.availability == .device else { return }
        await startMirror(device: session.device, reconnecting: false)
    }

    private func handleMirrorExit(session: MirrorSession, result: ProcessResult) async {
        guard mirrorSession === session else { return }
        mirrorSession = nil
        inputHealthTask?.cancel()
        inputHealthTask = nil
        keepAwakeTask?.cancel()
        keepAwakeTask = nil

        if isStopping || result.exitCode == 0 {
            shouldResumeControl = false
            connectionState = .stopped
            return
        }

        let message = result.combinedOutput.isEmpty ? "退出码 \(result.exitCode)" : result.combinedOutput
        addLog(.warning, "投屏进程中断：\(PrivacySanitizer.log(message))")

        let delays: [Duration] = [.seconds(1), .seconds(2), .seconds(5)]
        var reconnectDevice = session.device
        for (index, delay) in delays.enumerated() {
            guard !Task.isCancelled, !isStopping else { return }
            connectionState = .reconnecting(attempt: index + 1)
            try? await Task.sleep(for: delay)
            // Re-check after sleeping: `try?` swallows the cancellation that
            // stopMirror delivers, and the stop may have arrived mid-delay.
            guard !Task.isCancelled, !isStopping else { return }

            do {
                guard let mirrorService else { return }
                if reconnectDevice.connectionMode == .wifi,
                   let discoveredDevice = await connectDiscoveredWirelessDeviceIfPossible(silent: true) {
                    reconnectDevice = discoveredDevice
                    await refreshDevices(silent: true)
                    selection = .device(discoveredDevice.stableDeviceID)
                }
                let replacement = try await mirrorService.start(
                    device: reconnectDevice,
                    configuration: session.configuration
                )
                mirrorSession = replacement
                connectionState = .connected
                addLog(.success, "投屏会话已自动恢复")
                scheduleMirrorViewerReveal(for: replacement)
                maintainDeviceAwake(replacement)
                monitor(replacement)
                monitorInputCompatibility(for: replacement)
                return
            } catch {
                addLog(.warning, "第 \(index + 1) 次重连失败：\(error.localizedDescription)")
            }
        }

        connectionState = .failed(message: "自动重连三次均失败，请检查数据线或 Wi-Fi")
        lastBackgroundResumeAttempt = .now
    }

    private func maintainDeviceAwake(_ session: MirrorSession) {
        keepAwakeTask?.cancel()
        keepAwakeTask = nil
        guard keepScreenAwake, let adbService else { return }

        keepAwakeTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled,
                      let self,
                      self.mirrorSession === session
                else { return }
                // Some vendor ROMs reject scrcpy's stay-awake setting even
                // for the ADB shell user. WAKEUP is harmless while already
                // awake and keeps the viewer usable without root privileges.
                try? await adbService.perform(.wake, on: session.device.serial)
            }
        }
    }

    /// scrcpy opens its own SDL window. Keep the management console and that
    /// window separate, but always bring the actual control surface to the
    /// foreground once it is ready. Without this, the macOS console can remain
    /// above it, which looks like an unresponsive phone screen even though the
    /// device session is healthy.
    func showMirrorViewer() {
        guard let mirrorSession, mirrorSession.process.isRunning else {
            addLog(.warning, "控制画面尚未准备好，请先开始控制")
            return
        }

        if activateMirrorViewer(mirrorSession) {
            addLog(.info, "已显示手机控制画面")
        } else {
            addLog(.warning, "控制画面仍在启动中，请稍候再点“显示手机控制画面”")
        }
    }

    private func scheduleMirrorViewerReveal(for session: MirrorSession) {
        // The child process is already alive when MirrorService returns, but
        // SDL may need a short moment to register its NSApplication/window.
        // Retry once only when the first activation cannot find it yet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self, weak session] in
            guard let self, let session, self.mirrorSession === session,
                  self.connectionState == .connected
            else { return }

            if !self.activateMirrorViewer(session) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [weak self, weak session] in
                    guard let self, let session, self.mirrorSession === session,
                          self.connectionState == .connected
                    else { return }
                    _ = self.activateMirrorViewer(session)
                }
            }
        }
    }

    @discardableResult
    private func activateMirrorViewer(_ session: MirrorSession) -> Bool {
        let processIdentifier = session.process.processIdentifier
        guard processIdentifier > 0,
              let viewer = NSRunningApplication(processIdentifier: processIdentifier)
        else { return false }

        return viewer.activate()
    }

    func reconcileSelection() {
        // A paired Host remains the durable identity. If its own screen/control
        // service is unavailable but the same phone is already reachable over
        // authorized ADB, move to that usable control surface instead of
        // showing an apparently offline workspace.
        if case let .hostDevice(id) = selection,
           hostPairedDevices.contains(where: { $0.id == id }) {
            let preferred = preferredSidebarSelection(forHostDeviceID: id)
            if preferred != selection {
                selection = preferred
            }
            return
        }

        if case let .device(id) = selection,
           knownDevices.contains(where: { $0.id == id }) {
            return
        }

        if managedDevices.count == 1, let first = managedDevices.first {
            selection = .device(first.id)
        } else if case .device = selection {
            selection = .guide
        }
    }

    private func updatePassiveConnectionState() {
        guard let selectedManagedDevice else {
            connectionState = .idle
            return
        }
        switch selectedManagedDevice.availability {
        case .device: connectionState = .idle
        case .unauthorized: connectionState = .unauthorized
        case .offline: connectionState = .offline
        case .unknown: connectionState = .failed(message: "设备返回未知状态")
        }
    }

    private func present(_ error: Error) {
        let message = PrivacySanitizer.log(error.localizedDescription)
        connectionState = .failed(message: message)
        addLog(.error, message)
    }

    private func remember(
        device: DeviceDescriptor,
        wirelessAddress: String? = nil,
        serviceName: String? = nil
    ) {
        knownDevices = KnownDeviceLibrary.merging(
            knownDevices: knownDevices,
            liveDevices: [device]
        )
        updateKnownDevice(id: device.stableDeviceID) { record in
            if let wirelessAddress { record.lastWiFiAddress = wirelessAddress }
            if let serviceName { record.wirelessServiceName = serviceName }
        }
    }

    private func updateKnownDevice(
        id: String,
        update: (inout KnownDevice) -> Void
    ) {
        guard let index = knownDevices.firstIndex(where: { $0.id == id }) else { return }
        update(&knownDevices[index])
    }

    private func synchronizePermanentTrustStatus(for liveDevices: [DeviceDescriptor]) async {
        guard let adbService else { return }
        var checkedIDs = Set<String>()
        for device in liveDevices where device.availability == .device {
            guard checkedIDs.insert(device.stableDeviceID).inserted else { continue }
            do {
                let timeout = try await adbService.authorizationTimeoutMilliseconds(on: device.serial)
                updateKnownDevice(id: device.stableDeviceID) {
                    $0.permanentlyTrustsThisMac = timeout == 0
                }
            } catch {
                // Trust status is informative and must never make discovery fail.
            }
        }
    }

    private func addLog(_ level: DiagnosticLevel, _ message: String) {
        let sanitized = PrivacySanitizer.log(message)
        // Mirror into the unified log for persistence and report export.
        AppLogger.log(level, sanitized)
        diagnostics.insert(
            DiagnosticEntry(level: level, message: sanitized),
            at: 0
        )
        if diagnostics.count > 300 {
            diagnostics.removeLast(diagnostics.count - 300)
        }
    }
}
