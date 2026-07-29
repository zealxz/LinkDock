import AppKit
import AVFoundation
import SwiftUI

struct HostControlWorkspaceView: View {
    @Bindable var model: AppModel
    let pairedDevice: HostPairedDevice
    @Binding var columnVisibility: NavigationSplitViewVisibility
    @State private var isShowingUnlockSheet = false
    @State private var unlockSerial: String?
    @State private var unlockConnectionDescription: String?
    @State private var isRecoveringUnlockTransport = false
    @State private var unlockRecoveryMessage: String?

    var body: some View {
        Group {
            if let device = model.authenticatedHostDevices.first(where: { $0.id == pairedDevice.id }) {
                HostControlSurface(
                    device: device,
                    displayName: pairedDevice.name,
                    pairedAt: pairedDevice.pairedAt,
                    onRefresh: {
                        Task { await model.discoverHostDevices() }
                    },
                    columnVisibility: $columnVisibility,
                    canUnlockWithPIN: unlockTransport != nil,
                    isRecoveringUnlockChannel: isRecoveringUnlockTransport,
                    unlockRecoveryMessage: unlockRecoveryMessage,
                    onUnlock: beginUnlock,
                    onOpenNotifications: {
                        Task {
                            await model.performHostAction(.notifications, on: device.id)
                        }
                    },
                    onLiveCapabilitiesChange: { commands, gestures, screenLocked in
                        model.updateAuthenticatedHostCapabilities(
                            for: device.id,
                            commandsEnabled: commands,
                            gesturesEnabled: gestures,
                            screenLocked: screenLocked
                        )
                    }
                )
                // Discovery refreshes status (lock / control / screen-share)
                // frequently. Preserve the live video session for the same
                // phone instead of rebuilding the whole workspace on every
                // authenticated ping.
                .id(device.id)
            } else {
                offlineWorkspace
            }
        }
        .navigationTitle("")
        .sheet(isPresented: $isShowingUnlockSheet, onDismiss: {
            unlockSerial = nil
        }) {
            if let unlockSerial {
                UnlockPhoneSheet(
                    model: model,
                    serial: unlockSerial,
                    deviceName: pairedDevice.name,
                    connectionDescription: unlockConnectionDescription,
                    onUnlockSucceeded: {
                        // `submitCredential` has already polled Android until the
                        // keyguard is gone. Clear the retained Host lock flag
                        // immediately, then confirm it with a fresh encrypted
                        // discovery response. This prevents a correct PIN
                        // from reopening the same unlock prompt while the
                        // background Host snapshot is still catching up.
                        model.updateAuthenticatedHostCapabilities(
                            for: pairedDevice.id,
                            commandsEnabled: nil,
                            gesturesEnabled: nil,
                            screenLocked: false
                        )
                        Task {
                            try? await Task.sleep(for: .milliseconds(450))
                            await model.discoverHostDevices()
                        }
                    }
                )
            }
        }
    }

    private var unlockTransport: DeviceDescriptor? {
        model.unlockTransport(forHostDeviceID: pairedDevice.id)
    }

    private var isRestoringHostPresence: Bool {
        !model.hasCompletedInitialHostDiscovery || model.isDiscoveringHostDevices
    }

    private var offlineStatusTitle: String {
        isRestoringHostPresence ? "正在恢复连接" : "等待上线"
    }

    private var offlineStageTitle: String {
        isRestoringHostPresence
            ? "正在查找 \(pairedDevice.name)"
            : "\(pairedDevice.name) 当前离线"
    }

    private var offlineStageDetail: String {
        if isRestoringHostPresence {
            return "正在通过已保存的安全设备身份重新发现手机；无需扫码，也不会丢失配对。"
        }
        return model.hostDiscoveryErrorMessage
            ?? "设备身份已保留。手机开机并连接同一局域网后，会自动重新出现。"
    }

    /// The PIN sheet must never disappear just because a background scan
    /// briefly updates the ADB list. Capture the selected transport's serial
    /// before presenting it, and actively restore a remembered wireless or
    /// USB ADB path when the Host workspace cannot currently see one.
    private func beginUnlock() {
        unlockRecoveryMessage = nil
        guard !isRecoveringUnlockTransport else { return }

        isRecoveringUnlockTransport = true
        Task {
            let recovered = await model.recoverUnlockTransport(
                forHostDeviceID: pairedDevice.id
            )
            isRecoveringUnlockTransport = false
            guard let recovered else {
                unlockRecoveryMessage = "未找到已信任的 PIN 解锁通道。请接回曾授权的 USB 数据线，或在手机解锁后重新开启无线调试；手机端长期配对不会丢失。"
                return
            }
            unlockSerial = recovered.serial
            unlockConnectionDescription = recovered.unlockConnectionDescription
            isShowingUnlockSheet = true
        }
    }

    private var offlineWorkspace: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Circle()
                    .fill(isRestoringHostPresence ? .blue : .secondary)
                    .frame(width: 9, height: 9)

                Text(pairedDevice.name)
                    .font(.headline)
                    .lineLimit(1)

                Text("·")
                    .foregroundStyle(.tertiary)

                Text(offlineStatusTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Spacer()

                Label("设备身份已保留", systemImage: "checkmark.shield.fill")
                    .font(.caption)
                    .foregroundStyle(.green)

                Button(action: beginUnlock) {
                    Label(
                        unlockTransport == nil ? "恢复解锁通道" : "安全解锁",
                        systemImage: "lock.open.fill"
                    )
                }
                .buttonStyle(.bordered)
                .help(unlockTransport == nil
                    ? "重新连接已信任的 Wi-Fi 或 USB PIN 解锁通道"
                    : "通过已信任的本地通道输入锁屏 PIN")
                .disabled(isRecoveringUnlockTransport)

                Button {
                    Task { await model.discoverHostDevices() }
                } label: {
                    Label("重新发现", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                }
                .help("重新发现设备")
                .disabled(model.isDiscoveringHostDevices)
            }
            .padding(.horizontal, 22)
            .frame(height: 72)
            .background(LinkDockPalette.chrome)

            Divider().overlay(LinkDockPalette.border)

            HStack(spacing: 0) {
                offlineControlRail
                    .frame(width: 90)

                offlineStage

                Divider().overlay(LinkDockPalette.border)

                offlineInspector
                    .frame(width: 286)
            }
        }
        .background(LinkDockPalette.window)
    }

    private var offlineControlRail: some View {
        VStack(spacing: 8) {
            ForEach(HostRemoteAction.allCases) { action in
                VStack(spacing: 5) {
                    Image(systemName: action.systemImage)
                        .font(.system(size: 16, weight: .medium))
                        .frame(height: 20)
                    Text(action.title)
                        .font(.system(size: 9.5, weight: .medium))
                        .lineLimit(1)
                }
                .frame(width: 52, height: 46)
                .foregroundStyle(.tertiary)
                .help("设备上线后可用：\(action.title)")
            }

            Spacer()

            Image(systemName: "ellipsis.circle")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 52, height: 46)
        }
        .padding(.vertical, 12)
        .background(
            LinkDockPalette.surface,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(LinkDockPalette.border, lineWidth: 1)
        }
        .shadow(color: LinkDockPalette.shadow, radius: 14, y: 5)
        .padding(.horizontal, 9)
        .padding(.vertical, 16)
        .background(LinkDockPalette.stage)
    }

    private var offlineStage: some View {
        ZStack {
            LinkDockPalette.stageBackground

            VStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinkDockPalette.selected)
                        .frame(width: 104, height: 122)
                    Image(systemName: "iphone.slash")
                        .font(.system(size: 43, weight: .light))
                        .foregroundStyle(LinkDockPalette.accent)
                }

                Text(offlineStageTitle)
                    .font(.title2.bold())
                    .foregroundStyle(.primary)

                Text(offlineStageDetail)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 430)

                Button {
                    Task { await model.discoverHostDevices() }
                } label: {
                    Label(
                        model.isDiscoveringHostDevices ? "正在查找…" : "立即查找",
                        systemImage: "arrow.clockwise"
                    )
                    .frame(minWidth: 118)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.isDiscoveringHostDevices)

                Label("已安全配对 · 无需重新扫码", systemImage: "checkmark.shield.fill")
                    .font(.caption)
                    .foregroundStyle(LinkDockPalette.success)
            }
            .padding(38)
            .background(
                LinkDockPalette.surface,
                in: RoundedRectangle(cornerRadius: LinkDockRadius.panel)
            )
            .overlay {
                RoundedRectangle(cornerRadius: LinkDockRadius.panel)
                    .stroke(LinkDockPalette.border, lineWidth: 1)
            }
            .shadow(color: LinkDockPalette.shadow, radius: 20, y: 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var offlineInspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                offlineInspectorSection("设备信息") {
                    HStack(spacing: 12) {
                        Image(systemName: "iphone.gen3")
                            .font(.system(size: 29, weight: .light))
                            .foregroundStyle(.tint)
                            .frame(width: 46, height: 58)
                            .background(.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))

                        VStack(alignment: .leading, spacing: 3) {
                            Text(pairedDevice.name)
                                .font(.headline)
                                .lineLimit(2)
                            Label(
                                isRestoringHostPresence
                                    ? "正在恢复局域网连接"
                                    : "已记住 · 当前离线",
                                systemImage: "circle.fill"
                            )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("设备 · …\(pairedDevice.id.suffix(6))")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                offlineInspectorSection("连接状态") {
                    InspectorStatusRow(
                        title: "局域网",
                        detail: isRestoringHostPresence ? "正在安全发现" : "等待设备上线",
                        systemImage: "wifi",
                        isReady: false
                    )
                    InspectorStatusRow(
                        title: "屏幕共享",
                        detail: "上线后在手机确认",
                        systemImage: "rectangle.inset.filled",
                        isReady: false
                    )
                    InspectorStatusRow(
                        title: "控制权限",
                        detail: "授权记录仍保留",
                        systemImage: "cursorarrow.motionlines",
                        isReady: true
                    )
                    InspectorStatusRow(
                        title: "安全解锁",
                        detail: unlockTransport == nil
                            ? (isRecoveringUnlockTransport
                                ? "正在恢复已信任通道"
                                : "可恢复已信任的 Wi‑Fi 或 USB 通道")
                            : "可输入数字 PIN",
                        systemImage: "lock.open.fill",
                        isReady: unlockTransport != nil
                    )
                    Button(
                        unlockTransport == nil
                            ? "恢复 PIN 解锁通道"
                            : "输入 PIN 安全解锁",
                        action: beginUnlock
                    )
                    .buttonStyle(.bordered)
                    .disabled(isRecoveringUnlockTransport)
                    if let unlockRecoveryMessage {
                        Text(unlockRecoveryMessage)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                offlineInspectorSection("自动恢复") {
                    Label("打开手机端“LinkDock”", systemImage: "1.circle.fill")
                    Label("保持手机与 Mac 在同一网络", systemImage: "2.circle.fill")
                    Label("设备上线后工作台会自动恢复", systemImage: "3.circle.fill")

                    Text("配对日期：\(pairedDevice.pairedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                offlineInspectorSection("信任与安全") {
                    Label("此 Mac 已受信任", systemImage: "checkmark.shield.fill")
                        .foregroundStyle(.green)
                    Text("本地凭据已保存。IP 与端口变化不会改变设备身份，也不需要重新扫码。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button {
                    Task { await model.discoverHostDevices() }
                } label: {
                    Text(model.isDiscoveringHostDevices ? "正在重新发现…" : "重新发现设备")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isDiscoveringHostDevices)
            }
            .padding(18)
        }
        .background(LinkDockPalette.panel)
    }

    @ViewBuilder
    private func offlineInspectorSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinkDockPalette.surface,
            in: RoundedRectangle(cornerRadius: LinkDockRadius.card, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: LinkDockRadius.card, style: .continuous)
                .stroke(LinkDockPalette.border, lineWidth: 1)
        }
        .shadow(color: LinkDockPalette.shadow, radius: 9, y: 4)
    }
}

struct HostVideoSheet: View {
    let device: AuthenticatedHostDevice

    @Environment(\.dismiss) private var dismiss
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        HostControlSurface(
            device: device,
            displayName: "Android 手机",
            pairedAt: device.authenticatedAt,
            onRefresh: {},
            columnVisibility: $columnVisibility,
            closeAction: { dismiss() }
        )
        .frame(minWidth: 900, idealWidth: 1080, minHeight: 680, idealHeight: 760)
    }
}

private struct HostControlSurface: View {
    let device: AuthenticatedHostDevice
    let displayName: String
    let pairedAt: Date
    let onRefresh: () -> Void
    @Binding var columnVisibility: NavigationSplitViewVisibility
    var closeAction: (() -> Void)?
    var canUnlockWithPIN = false
    var isRecoveringUnlockChannel = false
    var unlockRecoveryMessage: String?
    var onUnlock: (() -> Void)? = nil
    var onOpenNotifications: (() -> Void)? = nil
    var onLiveCapabilitiesChange: ((Bool?, Bool?, Bool?) -> Void)? = nil

    @State private var renderer = H264SampleBufferRenderer()
    @State private var session: HostVideoSession?
    @State private var isConnecting = true
    @State private var failureMessage: String?
    @State private var isRequestingControlSettings = false
    @State private var controlSetupMessage: String?
    @State private var isRequestingScreenShare = false
    @State private var screenShareSetupMessage: String?
    @State private var handoffRefreshTask: Task<Void, Never>?
    @State private var actionFeedbackTask: Task<Void, Never>?
    @State private var liveCommandsEnabled: Bool?
    @State private var liveGesturesEnabled: Bool?
    @State private var liveScreenLocked: Bool?
    @State private var deliveredActionMessage: String?
    @State private var deliveredActionWasRejected = false
    @State private var isImmersiveMode = false
    @State private var videoSessionGeneration = 0
    @State private var frameCoalescer = HostVideoFrameCoalescer()
    @State private var videoHealthMonitor = HostVideoHealthMonitor()
    @State private var videoBitrateController = HostVideoBitrateController()
    @State private var hostAudioPlayer = HostAudioPlayer()
    @AppStorage(PreferenceKeys.audioEnabled) private var hostAudioEnabled = false
    @State private var videoHealthTask: Task<Void, Never>?
    @State private var recoveryMessage: String?
    @State private var hoveredRailAction: HostRemoteAction?
    @State private var hostUnlockPIN = ""
    @State private var isSubmittingHostPIN = false
    @State private var hostUnlockMessage: String?
    @State private var launchPackageName = ""
    @State private var isLaunchingApp = false
    @FocusState private var isHostPINFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            workspaceHeader
            Divider().overlay(LinkDockPalette.border)
            HStack(spacing: 0) {
                viewerWorkspace
                if !isImmersiveMode {
                    Divider().overlay(LinkDockPalette.border)
                    inspector
                        .frame(width: 314)
                }
            }
        }
        .background(LinkDockPalette.window)
        .task(id: device.id) {
            liveCommandsEnabled = device.commandsEnabled
            liveGesturesEnabled = device.gesturesEnabled
            liveScreenLocked = device.screenLocked
        }
        .task(id: videoConnectionIdentity) { await startVideo() }
        .onChange(of: device.commandsEnabled) { _, value in
            liveCommandsEnabled = value
        }
        .onChange(of: device.gesturesEnabled) { _, value in
            liveGesturesEnabled = value
        }
        .onChange(of: device.screenLocked) { _, value in
            liveScreenLocked = value
        }
        .onChange(of: isScreenLocked) { _, locked in
            guard !locked else { return }
            hostUnlockPIN.removeAll(keepingCapacity: false)
            hostUnlockMessage = nil
            isHostPINFocused = false
        }
        .onDisappear {
            hostUnlockPIN.removeAll(keepingCapacity: false)
            stopVideo()
            handoffRefreshTask?.cancel()
            handoffRefreshTask = nil
            actionFeedbackTask?.cancel()
            actionFeedbackTask = nil
            if isImmersiveMode {
                columnVisibility = .all
            }
        }
    }

    private var workspaceHeader: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 9) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                        .shadow(color: statusColor.opacity(0.28), radius: 4)

                    Text(displayName)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)

                    StatusPill(title: statusText, color: statusColor)
                }

                HStack(spacing: 7) {
                    Text(renderer.videoSize == .zero
                        ? "正在读取画面参数"
                        : "\(Int(renderer.videoSize.width)) × \(Int(renderer.videoSize.height))")
                    Text("·")
                    Label("安全局域网", systemImage: "wifi")
                    Text("·")
                    Label("端到端认证", systemImage: "checkmark.shield.fill")
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            }

            Spacer()

            Label("安全连接", systemImage: "lock.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(LinkDockPalette.success)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(
                    LinkDockPalette.success.opacity(0.09),
                    in: Capsule()
                )

            Button {
                Task { await sendClipboardToPhone() }
            } label: {
                Label("发送剪贴板", systemImage: "doc.on.clipboard.fill")
            }
            .buttonStyle(LinkDockIconButtonStyle())
            .keyboardShortcut("v", modifiers: [.command, .shift])
            .help("把 Mac 剪贴板里的文本发送到手机剪贴板（手机需安装 Host 0.4.0+，⇧⌘V）")
            .disabled(session == nil)

            Button {
                toggleImmersiveMode()
            } label: {
                Label(
                    isImmersiveMode ? "退出专注" : "专注查看",
                    systemImage: isImmersiveMode
                        ? "rectangle.3.group.fill"
                        : "rectangle.inset.filled.and.person.filled"
                )
            }
            .buttonStyle(LinkDockIconButtonStyle())
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .help("隐藏设备栏与状态检查器，并切换到 macOS 全屏显示")

            Button {
                Task { await startVideo() }
                onRefresh()
            } label: {
                Label("重新连接", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(LinkDockIconButtonStyle())
            .help("重新连接")
            .disabled(isConnecting)

            if let closeAction {
                Button("关闭", action: closeAction)
                    .buttonStyle(LinkDockIconButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 72)
        .background(LinkDockPalette.chrome)
    }

    private var viewerWorkspace: some View {
        HStack(spacing: 0) {
            controlRail
                .frame(width: 90)
            VStack(spacing: 0) {
                videoStage
                Divider().overlay(LinkDockPalette.border)
                HStack(spacing: 8) {
                    Label("端到端认证", systemImage: "checkmark.shield.fill")
                        .foregroundStyle(.green)
                    Text("·")
                        .foregroundStyle(.tertiary)
                    if let deliveredActionMessage {
                        Label(
                            deliveredActionMessage,
                            systemImage: deliveredActionWasRejected
                                ? "exclamationmark.triangle.fill"
                                : "checkmark.circle.fill"
                        )
                        .foregroundStyle(deliveredActionWasRejected ? .orange : .green)
                    } else {
                        Text(connectionHint)
                            .foregroundStyle(.secondary)
                    }

                    if isScreenLocked {
                        Divider()
                            .frame(height: 18)

                        secureUnlockControls
                    }

                    Spacer()
                    if isImmersiveMode {
                        Text("⌘⇧F 退出专注")
                            .foregroundStyle(.secondary)
                    }
                    if renderer.videoSize != .zero {
                        Text("\(Int(renderer.videoSize.width)) × \(Int(renderer.videoSize.height))")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .padding(.horizontal, 16)
                .frame(height: 48)
                .background(LinkDockPalette.chrome)
            }
        }
    }

    private var controlRail: some View {
        VStack(spacing: 6) {
            ForEach(HostControlRailLayout.navigationActions) { action in
                controlRailButton(for: action)
            }

            Divider()
                .overlay(LinkDockPalette.border)
                .padding(.horizontal, 12)
                .padding(.vertical, 2)

            ForEach(HostControlRailLayout.gestureActions) { action in
                controlRailButton(for: action)
            }

            Divider()
                .overlay(LinkDockPalette.border)
                .padding(.horizontal, 12)
                .padding(.vertical, 2)

            Menu {
                ForEach(HostControlRailLayout.deviceActions) { action in
                    Button {
                        send(action)
                    } label: {
                        Label(action.title, systemImage: action.systemImage)
                    }
                    .disabled(!canSend(action))
                }
            } label: {
                controlRailLabel(
                    title: "设备",
                    systemImage: "ellipsis.circle"
                )
            }
            .menuStyle(.borderlessButton)
            .help("设备操作：音量、唤醒、锁屏和通知栏")

            Spacer()

            Button {
                Task { await startVideo() }
            } label: {
                controlRailLabel(
                    title: "重连",
                    systemImage: "arrow.clockwise"
                )
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("重新建立画面通道")
            .disabled(isConnecting)
        }
        .padding(.vertical, 10)
        .background(
            LinkDockPalette.surface,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(LinkDockPalette.border, lineWidth: 1)
        }
        .shadow(color: LinkDockPalette.shadow, radius: 14, y: 5)
        .padding(.horizontal, 9)
        .padding(.vertical, 16)
        .background(LinkDockPalette.stage)
    }

    private func controlRailButton(for action: HostRemoteAction) -> some View {
        Button {
            send(action)
        } label: {
            controlRailLabel(title: action.title, systemImage: action.systemImage)
        }
        .buttonStyle(.plain)
        .foregroundStyle(
            hoveredRailAction == action ? Color.primary : Color.secondary
        )
        .background(
            hoveredRailAction == action
                ? LinkDockPalette.selected
                : Color.clear,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .foregroundStyle(
            hoveredRailAction == action
                ? LinkDockPalette.accent
                : Color.secondary
        )
        .help(controlActionHelp(for: action))
        .disabled(!canSend(action))
        .onHover { isHovering in
            hoveredRailAction = isHovering ? action : nil
        }
    }

    private func controlRailLabel(title: String, systemImage: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
                .frame(height: 20)
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .lineLimit(1)
        }
        .frame(width: 60, height: 46)
        .contentShape(Rectangle())
    }

    private var videoStage: some View {
        ZStack {
            LinkDockPalette.stageBackground

            GeometryReader { geometry in
                ZStack {
                    if let videoRect = videoRect(in: geometry.size) {
                        // Size the rendered surface to the real phone aspect
                        // ratio. Letting the AppKit layer fill the entire
                        // workspace produced a large black letterbox that made
                        // a portrait phone look like a video embedded in a
                        // broken canvas. The subtle outer plate is component
                        // chrome only; pointer math still uses the exact inner
                        // video rectangle below.
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(.black)
                            .frame(
                                width: videoRect.width + 10,
                                height: videoRect.height + 10
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(Color.black.opacity(0.17), lineWidth: 1)
                            }
                            .shadow(color: .black.opacity(0.20), radius: 26, y: 12)
                            .position(x: videoRect.midX, y: videoRect.midY)

                        HostSampleBufferSurface(renderer: renderer)
                            .frame(width: videoRect.width, height: videoRect.height)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .position(x: videoRect.midX, y: videoRect.midY)
                            // AVSampleBufferDisplayLayer is only a renderer.
                            // It must never win AppKit hit testing over the
                            // interaction surface placed above it.
                            .allowsHitTesting(false)

                        if canDirectlyManipulateScreen {
                            // A SwiftUI transparent gesture can be skipped by
                            // AppKit when it sits next to an NSView-backed
                            // AVSampleBufferDisplayLayer. Use a real topmost
                            // NSView as the pointer surface so every physical
                            // click/drag reaches the encrypted control session
                            // instead of merely moving the Mac cursor over a
                            // static phone image.
                            HostPointerControlSurface { start, end in
                                handlePointerGesture(
                                    start: start,
                                    end: end,
                                    videoSize: videoRect.size
                                )
                            }
                                .frame(width: videoRect.width, height: videoRect.height)
                                .position(x: videoRect.midX, y: videoRect.midY)
                                .zIndex(2)
                                .accessibilityLabel("手机画面控制区域")
                        }
                    }
                }
            }

            // One semantic phase drives both layers.  The old independent
            // condition chains could briefly stack a reconnect spinner over
            // a stale secure-screen card, or show “正在控制” while Android had
            // already withdrawn touch gestures.
            switch workspacePhase {
            case .connecting:
                connectionProgressStage(recoveryMessage ?? "正在建立加密画面通道…")
            case .failed:
                if let currentFailureMessage {
                    videoFailureStage(currentFailureMessage)
                }
            case .waitingForScreenShare:
                screenShareSetupStage
            case .waitingForFirstFrame:
                connectionProgressStage("手机已经确认，正在接收第一帧画面…")
            case .secureUnlock, .viewOnly, .shortcutControl, .directControl:
                EmptyView()
            }

            switch workspacePhase {
            case .secureUnlock:
                // Keep the phone image unobstructed. The compact PIN control
                // lives in the chrome directly below the video and the
                // inspector repeats the same action.
                EmptyView()
            case .viewOnly:
                controlPermissionNotice
            case .shortcutControl:
                gesturePermissionNotice
            case .failed, .connecting, .waitingForScreenShare,
                    .waitingForFirstFrame, .directControl:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var inspector: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    inspectorSection("设备信息") {
                        HStack(spacing: 12) {
                            Image(systemName: "iphone.gen3")
                                .font(.system(size: 29, weight: .light))
                                .foregroundStyle(LinkDockPalette.accent)
                                .frame(width: 46, height: 58)
                                .background(
                                    LinkDockPalette.accent.opacity(0.11),
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(LinkDockPalette.accent.opacity(0.34), lineWidth: 1)
                                }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(displayName)
                                    .font(.headline)
                                    .lineLimit(2)
                                Label("在线", systemImage: "circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                                Text("设备 · …\(device.id.suffix(6))")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    inspectorSection("连接状态") {
                        InspectorStatusRow(
                            title: "局域网",
                            detail: "已加密连接",
                            systemImage: "wifi",
                            isReady: true
                        )
                        InspectorStatusRow(
                            title: "屏幕共享",
                            detail: device.screenSharingEnabled ? "已开启" : "需要在手机确认",
                            systemImage: "rectangle.inset.filled",
                            isReady: device.screenSharingEnabled
                        )
                        if !device.screenSharingEnabled {
                            screenSharePermissionAction
                        }
                        InspectorStatusRow(
                            title: "控制权限",
                            detail: controlsAreEnabled ? "已开启" : "需要在手机开启",
                            systemImage: "cursorarrow.motionlines",
                            isReady: controlsAreEnabled
                        )
                        if !controlsAreEnabled {
                            controlPermissionAction
                        }
                        if controlsAreEnabled {
                            InspectorStatusRow(
                                title: "点击与滑动",
                                detail: gesturesAreEnabled ? "已开启" : "手机暂未允许手势注入",
                                systemImage: "hand.point.up.left.fill",
                                isReady: gesturesAreEnabled
                            )
                        }
                        if isScreenLocked {
                            InspectorStatusRow(
                                title: "手机状态",
                                detail: hasPINUnlockRoute
                                    ? "锁屏 / 可在 Mac 输入 PIN"
                                    : "锁屏 / 正在寻找 PIN 解锁通道",
                                systemImage: "lock.rectangle",
                                isReady: false
                            )
                            if hasPINUnlockRoute || onUnlock != nil {
                                Button(action: beginPINUnlock) {
                                    Label(unlockActionTitle, systemImage: "lock.open.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(isRecoveringUnlockChannel || isSubmittingHostPIN)
                                if !canUnlockOverHost, let unlockRecoveryMessage {
                                    Text(unlockRecoveryMessage)
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }

                    inspectorSection("快捷控制") {
                        LinkDockDirectionalPad(
                            onAction: send,
                            isEnabled: canSend
                        )
                        .frame(maxWidth: .infinity)

                        HStack(spacing: 8) {
                            inspectorShortcut(.back)
                            inspectorShortcut(.recents)
                            inspectorShortcut(isScreenLocked ? .wake : .lock)
                        }
                    }

                    inspectorSection("启动应用") {
                        TextField("例如 com.example.app", text: $launchPackageName)
                            .textFieldStyle(.roundedBorder)
                            .disabled(isLaunchingApp || isScreenLocked || session == nil)
                            .accessibilityLabel("Android 应用包名")
                        Button {
                            Task { await launchAppOnPhone() }
                        } label: {
                            Label(
                                isLaunchingApp ? "正在启动…" : "启动已安装应用",
                                systemImage: "app.badge.checkmark"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(
                            isLaunchingApp
                                || isScreenLocked
                                || session == nil
                                || !HostRemoteCommand.isValidAndroidPackageName(
                                    launchPackageName.trimmingCharacters(in: .whitespacesAndNewlines)
                                )
                        )
                        Text("只按包名启动已安装应用的标准 Launcher 页面，不接受 URI、组件名或 Shell 命令。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    inspectorSection("画面") {
                        LabeledContent("编码", value: "H.264")
                        LabeledContent("质量", value: "自动")
                        if renderer.videoSize != .zero {
                            LabeledContent(
                                "分辨率",
                                value: "\(Int(renderer.videoSize.width)) × \(Int(renderer.videoSize.height))"
                            )
                        }
                    }

                    inspectorSection("信任与安全") {
                        Label("此 Mac 已受信任", systemImage: "checkmark.shield.fill")
                            .foregroundStyle(.green)
                        Text("配对凭据只保存在双方本地，IP 或端口变化不会改变设备身份。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("锁屏密码层和受保护内容由 Android 隐藏，出现黑色画面并不代表断线。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(16)
            }

            Divider().overlay(LinkDockPalette.border)

            VStack {
                Button {
                    stopVideo()
                } label: {
                    Text("结束控制")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(LinkDockIconButtonStyle(isProminent: true))
                .disabled(session == nil)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(LinkDockPalette.panel)
        }
        .background(LinkDockPalette.panel)
    }

    private func inspectorShortcut(_ action: HostRemoteAction) -> some View {
        Button {
            send(action)
        } label: {
            VStack(spacing: 5) {
                Image(systemName: action.systemImage)
                    .font(.system(size: 14, weight: .semibold))
                Text(action.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 48)
        }
        .buttonStyle(.plain)
        .foregroundStyle(canSend(action) ? Color.primary : Color.secondary)
        .background(
            LinkDockPalette.raised,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(LinkDockPalette.border, lineWidth: 1)
        }
        .disabled(!canSend(action))
        .help(controlActionHelp(for: action))
    }

    @ViewBuilder
    private func inspectorSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinkDockPalette.surface,
            in: RoundedRectangle(cornerRadius: LinkDockRadius.card, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: LinkDockRadius.card, style: .continuous)
                .stroke(LinkDockPalette.border, lineWidth: 1)
        }
        .shadow(color: LinkDockPalette.shadow, radius: 9, y: 4)
    }

    private var currentFailureMessage: String? {
        failureMessage ?? renderer.failureMessage
    }

    private var workspacePhase: HostWorkspacePhase {
        HostControlPresentation.phase(
            isConnecting: isConnecting,
            hasFirstFrame: renderer.hasFirstFrame,
            screenSharingEnabled: device.screenSharingEnabled,
            commandsEnabled: controlsAreEnabled,
            gesturesEnabled: gesturesAreEnabled,
            screenLocked: isScreenLocked,
            isRecoveringUnlockChannel: isRecoveringUnlockChannel,
            hasFailure: currentFailureMessage != nil
        )
    }

    private var statusText: String { workspacePhase.statusText }

    private var statusColor: Color {
        switch workspacePhase {
        case .failed, .secureUnlock, .viewOnly, .shortcutControl:
            .orange
        case .directControl:
            .green
        case .connecting, .waitingForScreenShare, .waitingForFirstFrame:
            .secondary
        }
    }

    private var videoConnectionIdentity: String {
        [
            device.id,
            device.host,
            String(device.port),
            device.screenSharingEnabled ? "sharing" : "not-sharing",
        ].joined(separator: "|")
    }

    private var controlsAreEnabled: Bool {
        liveCommandsEnabled ?? device.commandsEnabled
    }

    private var gesturesAreEnabled: Bool {
        liveGesturesEnabled ?? device.gesturesEnabled ?? controlsAreEnabled
    }

    private var isScreenLocked: Bool {
        liveScreenLocked ?? device.screenLocked ?? false
    }

    private var unlockActionTitle: String {
        if isSubmittingHostPIN { return "正在安全解锁…" }
        if isRecoveringUnlockChannel { return "正在恢复解锁通道…" }
        return hasPINUnlockRoute ? "输入 PIN 安全解锁" : "恢复 PIN 解锁通道"
    }

    private var unlockActionHelp: String {
        if canUnlockOverHost {
            return "通过已认证的局域网控制通道输入数字 PIN；PIN 不会保存"
        }
        return canUnlockWithPIN
            ? "通过已信任的本地调试通道输入英文字母或数字锁屏密码；密码不会保存"
            : "重新连接已信任的 Wi-Fi 或 USB 安全解锁通道"
    }

    private var canUnlockOverHost: Bool {
        HostPINUnlockPlanner.canUnlock(
            hasActiveSession: session != nil,
            commandsEnabled: controlsAreEnabled,
            gesturesEnabled: gesturesAreEnabled,
            screenLocked: isScreenLocked
        )
    }

    private var hasPINUnlockRoute: Bool {
        canUnlockOverHost || canUnlockWithPIN
    }

    private func beginPINUnlock() {
        hostUnlockMessage = nil
        if canUnlockOverHost {
            isHostPINFocused = true
        } else {
            onUnlock?()
        }
    }

    private func submitHostPIN() {
        guard canUnlockOverHost,
              !isSubmittingHostPIN,
              let activeSession = session,
              HostPINUnlockPlanner.tapPoints(for: hostUnlockPIN) != nil
        else {
            if !canUnlockOverHost { onUnlock?() }
            return
        }

        let submittedPIN = hostUnlockPIN
        hostUnlockPIN.removeAll(keepingCapacity: false)
        hostUnlockMessage = nil
        isSubmittingHostPIN = true
        isHostPINFocused = false

        Task {
            do {
                try await activeSession.preparePINUnlock()
                try await activeSession.submitPINDigits(submittedPIN)

                var unlocked = await waitForHostUnlock()
                if !unlocked {
                    // Fixed-length Realme PINs normally validate on the final
                    // digit. Use the explicit confirmation position only
                    // after the authenticated status still reports locked.
                    try await activeSession.confirmPINUnlock()
                    unlocked = await waitForHostUnlock()
                }

                if unlocked {
                    liveScreenLocked = false
                    hostUnlockMessage = nil
                    publishLiveCapabilities()
                    presentActionFeedback("手机已解锁 · PIN 未保存")
                    onRefresh()
                } else {
                    hostUnlockMessage = SessionError.unlockFailed.localizedDescription
                    isHostPINFocused = true
                }
            } catch {
                // Never include the PIN in diagnostics or feedback.
                hostUnlockMessage = PrivacySanitizer.log(error.localizedDescription)
                isHostPINFocused = true
            }
            isSubmittingHostPIN = false
        }
    }

    private func waitForHostUnlock() async -> Bool {
        let endpoint = HostServiceEndpoint(
            serviceName: device.serviceName,
            host: device.host,
            port: device.port
        )
        for attempt in 0..<5 {
            try? await Task.sleep(for: .milliseconds(attempt == 0 ? 650 : 300))
            guard !Task.isCancelled else { return false }
            guard let status = try? await HostVideoSession.currentStatus(endpoint: endpoint) else {
                continue
            }

            liveCommandsEnabled = status.commandsEnabled
            liveGesturesEnabled = status.gesturesEnabled
            liveScreenLocked = status.screenLocked
            publishLiveCapabilities()
            if status.screenLocked == false { return true }
        }
        return false
    }

    private var canDirectlyManipulateScreen: Bool {
        HostControlPresentation.allowsDirectManipulation(
            hasActiveSession: session != nil,
            commandsEnabled: controlsAreEnabled,
            gesturesEnabled: gesturesAreEnabled,
            screenLocked: isScreenLocked
        ) && renderer.hasFirstFrame && renderer.videoSize != .zero
    }

    private func canSend(_ action: HostRemoteAction) -> Bool {
        HostControlPresentation.allows(
            action,
            hasActiveSession: session != nil,
            commandsEnabled: controlsAreEnabled,
            gesturesEnabled: gesturesAreEnabled,
            screenLocked: isScreenLocked
        )
    }

    private func controlActionHelp(for action: HostRemoteAction) -> String {
        if isScreenLocked, !action.remainsAvailableWhileScreenLocked {
            return "手机锁定时不可用；请先安全解锁"
        }
        if action.requiresTouchGesture, !gesturesAreEnabled {
            return "手机暂未允许点击与滑动；请在手机重新开启“远程手机控制”"
        }
        return action.title
    }

    private func startVideo(automaticRecovery: Bool = false) async {
        let generation = videoSessionGeneration &+ 1
        videoSessionGeneration = generation
        videoHealthTask?.cancel()
        videoHealthTask = nil
        session?.stop()
        session = nil
        failureMessage = nil
        isConnecting = true
        recoveryMessage = automaticRecovery ? "画面短暂中断，正在安全恢复…" : nil
        // Give every connection attempt a distinct coalescer. A pending frame
        // delivery from an old socket must never keep the new session's first
        // frame from being scheduled.
        frameCoalescer.stop()
        let activeFrameCoalescer = HostVideoFrameCoalescer()
        frameCoalescer = activeFrameCoalescer
        // Each connection gets a fresh AIMD governor: congestion baselines
        // from an old socket must not carry over to the new link.
        let activeBitrateController = HostVideoBitrateController()
        videoBitrateController = activeBitrateController
        // A fresh audio player per connection: the old engine may hold a
        // decoder mid-frame from the dead socket.
        hostAudioPlayer.stop()
        let activeAudioPlayer = HostAudioPlayer()
        hostAudioPlayer = activeAudioPlayer
        if automaticRecovery {
            renderer.prepareForReconnect()
        } else {
            renderer.reset()
        }

        guard device.screenSharingEnabled else {
            videoHealthMonitor.stop()
            isConnecting = false
            recoveryMessage = nil
            return
        }

        videoHealthMonitor.beginSession(resetRetries: !automaticRecovery)
        let activeHealthMonitor = videoHealthMonitor
        startVideoHealthWatchdog(
            monitor: activeHealthMonitor,
            bitrateController: activeBitrateController,
            generation: generation
        )

        let endpoint = HostServiceEndpoint(
            serviceName: device.serviceName,
            host: device.host,
            port: device.port
        )
        let renderer = renderer
        let frameCoalescer = activeFrameCoalescer
        // Give the compiler an explicit handler type; audio stays fully off
        // (not even negotiated) when the preference is disabled.
        let audioFrameHandler: HostVideoSession.AudioFrameHandler? = hostAudioEnabled
            ? { @Sendable frame in activeAudioPlayer.handleFrame(frame) }
            : nil
        do {
            let started = try await HostVideoSession.start(
                endpoint: endpoint,
                requestAudio: hostAudioEnabled,
                onFormat: { format in
                    Task { @MainActor in
                        guard generation == videoSessionGeneration else { return }
                        renderer.configure(format)
                    }
                },
                onFrame: { frame in
                    // Binary path delivers the raw access unit directly;
                    // legacy JSON frames still carry base64.
                    guard let data = frame.rawData ?? Data(base64URLString: frame.data)
                    else { return }
                    // Feed the congestion governor from the receive thread;
                    // codec-config frames carry no meaningful timestamp.
                    if !frame.config {
                        activeBitrateController.recordFrame(ptsUs: frame.ptsUs)
                    }
                    frameCoalescer.submit(
                        HostDecodedVideoFrame(frame: frame, encodedData: data)
                    ) { deliveredFrame in
                        guard generation == videoSessionGeneration else { return }
                        var capabilitiesChanged = false
                        if let commands = deliveredFrame.frame.commands,
                           liveCommandsEnabled != commands {
                            liveCommandsEnabled = commands
                            capabilitiesChanged = true
                        }
                        if let gestures = deliveredFrame.frame.gestures,
                           liveGesturesEnabled != gestures {
                            liveGesturesEnabled = gestures
                            capabilitiesChanged = true
                        }
                        if let screenLocked = deliveredFrame.frame.screenLocked,
                           liveScreenLocked != screenLocked {
                            liveScreenLocked = screenLocked
                            capabilitiesChanged = true
                        }
                        if capabilitiesChanged {
                            publishLiveCapabilities()
                        }
                        let accepted = renderer.enqueue(
                            deliveredFrame.frame,
                            encodedData: deliveredFrame.encodedData
                        )
                        if accepted {
                            activeHealthMonitor.recordFrame()
                        }
                    }
                },
                onAudioFrame: audioFrameHandler,
                onFailure: { [weak activeHealthMonitor] error in
                    Task { @MainActor in
                        guard generation == videoSessionGeneration else { return }
                        // Do not immediately show the failure to the user when
                        // the health monitor still has retry budget. The
                        // watchdog will trigger scheduleAutomaticVideoRecovery
                        // within one tick (1 s). Only surface the error when
                        // the recovery budget is fully exhausted.
                        if let monitor = activeHealthMonitor {
                            let recovery = monitor.nextRecovery()
                            switch recovery {
                            case let .retry(attempt, delay):
                                scheduleAutomaticVideoRecovery(
                                    monitor: monitor,
                                    generation: generation,
                                    attempt: attempt,
                                    delay: delay
                                )
                                return
                            case .exhausted:
                                break
                            case .none:
                                // Monitor hasn't timed out yet; the heartbeat
                                // watchdog fired before the frame timeout. Let
                                // it proceed with a recovery.
                                recoveryMessage = "连接中断，正在恢复…"
                                isConnecting = true
                                return
                            }
                        }
                        failureMessage = error.localizedDescription
                        isConnecting = false
                    }
                },
                onHeartbeat: { [weak activeHealthMonitor] screenSharing in
                    // A heartbeat with screenSharing == false means the socket
                    // is alive but MediaProjection has been revoked; letting it
                    // count as video liveness would freeze the picture forever.
                    guard screenSharing != false else { return }
                    activeHealthMonitor?.recordHeartbeat()
                }
            )
            guard generation == videoSessionGeneration else {
                started.stop()
                return
            }
            session = started
            // Route decode-failure IDR requests through the live session so
            // a corrupted stream heals without waiting for the 2 s GOP.
            renderer.onKeyFrameNeeded = { [weak started] in
                started?.requestKeyFrame()
            }
            liveCommandsEnabled = started.device.commandsEnabled
            liveGesturesEnabled = started.device.gesturesEnabled
            liveScreenLocked = started.device.screenLocked
            publishLiveCapabilities()
            isConnecting = false
            recoveryMessage = nil
        } catch {
            guard generation == videoSessionGeneration else { return }
            failureMessage = error.localizedDescription
            isConnecting = false
            recoveryMessage = nil
        }
    }

    private func stopVideo() {
        videoSessionGeneration &+= 1
        videoHealthTask?.cancel()
        videoHealthTask = nil
        videoHealthMonitor.stop()
        frameCoalescer.stop()
        hostAudioPlayer.stop()
        session?.stop()
        session = nil
        recoveryMessage = nil
    }

    private func startVideoHealthWatchdog(
        monitor: HostVideoHealthMonitor,
        bitrateController: HostVideoBitrateController,
        generation: Int
    ) {
        videoHealthTask = Task { @MainActor in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, generation == videoSessionGeneration else {
                    return
                }
                tick += 1
                // Evaluate the AIMD governor on a 2-second control period.
                if tick.isMultiple(of: 2),
                   case let .adjust(bitsPerSecond) = bitrateController.evaluate() {
                    session?.setVideoBitrate(bitsPerSecond)
                }
                switch monitor.nextRecovery() {
                case .none:
                    continue
                case let .retry(attempt, delay):
                    scheduleAutomaticVideoRecovery(
                        monitor: monitor,
                        generation: generation,
                        attempt: attempt,
                        delay: delay
                    )
                    return
                case .exhausted:
                    failureMessage = "画面连续恢复多次仍未收到新帧。请在手机确认屏幕共享仍处于开启状态，然后点“重新连接”。"
                    isConnecting = false
                    recoveryMessage = nil
                    return
                }
            }
        }
    }

    private func scheduleAutomaticVideoRecovery(
        monitor: HostVideoHealthMonitor,
        generation: Int,
        attempt: Int,
        delay: TimeInterval
    ) {
        guard generation == videoSessionGeneration else { return }
        // Stop only the stale socket. The renderer intentionally keeps its
        // last image until the replacement stream supplies a fresh frame.
        session?.stop()
        session = nil
        frameCoalescer.stop()
        failureMessage = nil
        isConnecting = true
        recoveryMessage = "画面短暂中断，正在恢复（第 \(attempt)/\(HostVideoRecoveryPolicy.retryDelays.count) 次）…"

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled,
                  generation == videoSessionGeneration,
                  monitor === videoHealthMonitor
            else { return }
            await startVideo(automaticRecovery: true)
        }
    }

    private func send(_ action: HostRemoteAction) {
        guard canSend(action), let session else { return }
        Task {
            do {
                try await session.send(action)
                await MainActor.run {
                    // Treat an acknowledged lock command conservatively: do
                    // not leave other shortcuts enabled while Android turns
                    // the secure surface on and waits for its next frame.
                    if action == .lock {
                        liveScreenLocked = true
                        publishLiveCapabilities()
                    }
                    presentActionFeedback("已送达：\(action.title)")
                }
            } catch {
                await MainActor.run {
                    presentControlError(error, wasTouchGesture: action.requiresTouchGesture)
                }
            }
        }
    }

    private func handlePointerGesture(
        start: CGPoint,
        end: CGPoint,
        videoSize: CGSize
    ) {
        guard canDirectlyManipulateScreen,
              let session,
              let normalizedStart = HostVideoGeometry.normalized(
                start,
                in: CGRect(origin: .zero, size: videoSize)
              ),
              let normalizedEnd = HostVideoGeometry.normalized(
                end,
                in: CGRect(origin: .zero, size: videoSize)
              )
        else { return }

        let distance = hypot(end.x - start.x, end.y - start.y)
        Task {
            do {
                if distance < 7 {
                    try await session.tap(x: normalizedEnd.x, y: normalizedEnd.y)
                    await MainActor.run {
                        presentActionFeedback("已送达：点击")
                    }
                } else {
                    try await session.swipe(
                        fromX: normalizedStart.x,
                        fromY: normalizedStart.y,
                        toX: normalizedEnd.x,
                        toY: normalizedEnd.y
                    )
                    await MainActor.run {
                        presentActionFeedback("已送达：滑动")
                    }
                }
            } catch {
                await MainActor.run {
                    presentControlError(error, wasTouchGesture: true)
                }
            }
        }
    }

    private func publishLiveCapabilities() {
        onLiveCapabilitiesChange?(
            liveCommandsEnabled,
            liveGesturesEnabled,
            liveScreenLocked
        )
    }

    private func connectionProgressStage(_ title: String) -> some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
                .tint(LinkDockPalette.accent)
            Text(title)
                .foregroundStyle(.primary)
        }
        .padding(26)
        .background(
            LinkDockPalette.raised,
            in: RoundedRectangle(cornerRadius: LinkDockRadius.card)
        )
        .overlay {
            RoundedRectangle(cornerRadius: LinkDockRadius.card)
                .stroke(LinkDockPalette.border, lineWidth: 1)
        }
        .shadow(color: LinkDockPalette.shadow, radius: 18, y: 7)
        .padding(28)
    }

    private var screenShareSetupStage: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.blue.opacity(0.16))
                    .frame(width: 108, height: 118)
                Image(systemName: "rectangle.inset.filled.badge.plus")
                    .font(.system(size: 42, weight: .medium))
                    .foregroundStyle(.blue)
            }

            VStack(spacing: 7) {
                Text("只差一次手机确认")
                    .font(.title3.bold())
                    .foregroundStyle(.primary)
                Text("手机已经通过加密局域网连接到这台 Mac。现在确认屏幕共享，即可开始显示画面。")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 450)
                    .fixedSize(horizontal: false, vertical: true)
            }

            readinessChecklist

            Button {
                Task { await requestScreenShare() }
            } label: {
                Label(
                    isRequestingScreenShare ? "正在发送到手机…" : "在手机开始屏幕共享",
                    systemImage: "rectangle.inset.filled.badge.plus"
                )
                .frame(minWidth: 220)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isRequestingScreenShare)

            if controlsAreEnabled,
               !isScreenLocked,
               let onOpenNotifications {
                Button(action: onOpenNotifications) {
                    Label("在手机展开通知栏", systemImage: "bell.badge.fill")
                }
                .buttonStyle(.bordered)
                .help("让手机直接显示屏幕共享确认通知")
            }

            if let screenShareSetupMessage {
                Label(screenShareSetupMessage, systemImage: "bell.badge.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .multilineTextAlignment(.center)
            }

            Button("我已在手机确认，重新检查") {
                onRefresh()
                scheduleStateRefreshes()
            }
            .buttonStyle(.bordered)

            Label("确认只会在手机的 Android 系统提示中完成。", systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(28)
        .background(
            LinkDockPalette.raised,
            in: RoundedRectangle(cornerRadius: LinkDockRadius.panel)
        )
        .overlay {
            RoundedRectangle(cornerRadius: LinkDockRadius.panel)
                .stroke(LinkDockPalette.border, lineWidth: 1)
        }
        .shadow(color: LinkDockPalette.shadow, radius: 20, y: 8)
        .padding(28)
    }

    private var readinessChecklist: some View {
        VStack(alignment: .leading, spacing: 11) {
            HostReadinessStep(
                number: 1,
                title: "找到可信手机",
                detail: "加密局域网连接已建立",
                isReady: true,
                isCurrent: false
            )
            HostReadinessStep(
                number: 2,
                title: "确认屏幕共享",
                detail: "在手机通知和 Android 提示中确认",
                isReady: false,
                isCurrent: true
            )
            HostReadinessStep(
                number: 3,
                title: "开启远程控制",
                detail: controlsAreEnabled
                    ? "远程控制已准备好"
                    : "画面出现后，可按需开启辅助功能",
                isReady: controlsAreEnabled,
                isCurrent: false
            )
        }
        .padding(16)
        .frame(maxWidth: 440, alignment: .leading)
        .background(
            LinkDockPalette.stage,
            in: RoundedRectangle(cornerRadius: 14)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(LinkDockPalette.border, lineWidth: 1)
        }
    }

    private func videoFailureStage(_ message: String) -> some View {
        VStack(spacing: 13) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 36))
                .foregroundStyle(.orange)
            Text("画面暂时不可用")
                .font(.title3.bold())
                .foregroundStyle(.primary)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 400)
                .fixedSize(horizontal: false, vertical: true)

            if !device.screenSharingEnabled {
                Button {
                    Task { await requestScreenShare() }
                } label: {
                    Label(
                        isRequestingScreenShare ? "正在发送到手机…" : "重新发送手机确认",
                        systemImage: "bell.badge.fill"
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(isRequestingScreenShare)
            }

            Button("重新连接") {
                Task { await startVideo() }
                onRefresh()
            }
            .buttonStyle(.bordered)
        }
        .padding(24)
        .background(
            LinkDockPalette.raised,
            in: RoundedRectangle(cornerRadius: LinkDockRadius.card)
        )
        .overlay {
            RoundedRectangle(cornerRadius: LinkDockRadius.card)
                .stroke(LinkDockPalette.border, lineWidth: 1)
        }
        .shadow(color: LinkDockPalette.shadow, radius: 18, y: 7)
        .padding(28)
    }

    @ViewBuilder
    private var secureUnlockControls: some View {
        if canUnlockOverHost {
            SecureField("输入 PIN", text: $hostUnlockPIN)
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .privacySensitive()
                .focused($isHostPINFocused)
                .frame(width: 112)
                .accessibilityLabel("手机锁屏 PIN")
                .accessibilityHint("输入四到十六位数字后按回车解锁")
                .accessibilityIdentifier("host-inline-unlock-pin")
                .onSubmit(submitHostPIN)
                .onChange(of: hostUnlockPIN) { _, newValue in
                    let filtered = String(
                        newValue
                            .filter { "0123456789".contains($0) }
                            .prefix(PINInputEncoder.maximumLength)
                    )
                    if filtered != newValue { hostUnlockPIN = filtered }
                }
                .disabled(isSubmittingHostPIN)

            Button(action: submitHostPIN) {
                Label(
                    isSubmittingHostPIN ? "正在解锁…" : "解锁",
                    systemImage: "lock.open.fill"
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(
                isSubmittingHostPIN
                    || hostUnlockPIN.count < PINInputEncoder.minimumLength
            )
            .accessibilityIdentifier("host-inline-unlock-submit")

            if let hostUnlockMessage {
                Text(hostUnlockMessage)
                    .foregroundStyle(LinkDockPalette.warning)
                    .lineLimit(1)
                    .help(hostUnlockMessage)
            }
        } else if onUnlock != nil {
            Button(action: beginPINUnlock) {
                Label(unlockActionTitle, systemImage: "lock.open.fill")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isRecoveringUnlockChannel)
            .help(unlockActionHelp)
            .accessibilityIdentifier("host-secure-unlock")
        }
    }

    private var controlPermissionNotice: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "cursorarrow.motionlines")
                    .foregroundStyle(.orange)
                Text("当前为仅查看模式。开启手机端“远程手机控制”后，即可点击、滑动和使用左侧快捷键。")
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                Task { await requestControlSettings() }
            } label: {
                Label(
                    isRequestingControlSettings ? "正在发送到手机…" : "在手机打开控制设置",
                    systemImage: "bell.badge.fill"
                )
            }
            .buttonStyle(.borderedProminent)
            .disabled(isRequestingControlSettings)

            if let controlSetupMessage {
                Text(controlSetupMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: 460)
        .background(
            LinkDockPalette.raised,
            in: RoundedRectangle(cornerRadius: LinkDockRadius.card)
        )
        .overlay {
            RoundedRectangle(cornerRadius: LinkDockRadius.card)
                .stroke(LinkDockPalette.border, lineWidth: 1)
        }
        .shadow(color: LinkDockPalette.shadow, radius: 18, y: 7)
        .padding(28)
    }

    private var gesturePermissionNotice: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "hand.point.up.left.fill")
                    .foregroundStyle(.orange)
                Text("当前快捷控制可用，但 Android 尚未确认点击与滑动权限。请在手机重新开启“远程手机控制”，再回来即可直接点按画面。")
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                Task { await requestControlSettings() }
            } label: {
                Label(
                    isRequestingControlSettings ? "正在发送到手机…" : "在手机打开控制设置",
                    systemImage: "bell.badge.fill"
                )
            }
            .buttonStyle(.borderedProminent)
            .disabled(isRequestingControlSettings)

            if let controlSetupMessage {
                Text(controlSetupMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: 460)
        .background(
            LinkDockPalette.raised,
            in: RoundedRectangle(cornerRadius: LinkDockRadius.card)
        )
        .overlay {
            RoundedRectangle(cornerRadius: LinkDockRadius.card)
                .stroke(LinkDockPalette.border, lineWidth: 1)
        }
        .shadow(color: LinkDockPalette.shadow, radius: 18, y: 7)
        .padding(28)
    }

    private var controlPermissionAction: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Task { await requestControlSettings() }
            } label: {
                Label(
                    isRequestingControlSettings ? "正在发送到手机…" : "在手机打开控制设置",
                    systemImage: "bell.badge.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(isRequestingControlSettings)

            Text("手机会显示一条系统通知；点按它后，在辅助功能服务列表中开启“远程手机控制”。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let controlSetupMessage {
                Label(controlSetupMessage, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var screenSharePermissionAction: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Task { await requestScreenShare() }
            } label: {
                Label(
                    isRequestingScreenShare ? "正在发送到手机…" : "在手机开始屏幕共享",
                    systemImage: "rectangle.inset.filled.badge.plus"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(isRequestingScreenShare)

            Text("手机会显示一条系统通知。点按后，仍需由你确认 Android 的录屏提示，Mac 才能显示画面。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if controlsAreEnabled,
               !isScreenLocked,
               let onOpenNotifications {
                Button(action: onOpenNotifications) {
                    Label("在手机展开通知栏", systemImage: "bell.badge.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            if let screenShareSetupMessage {
                Label(screenShareSetupMessage, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func requestControlSettings() async {
        isRequestingControlSettings = true
        controlSetupMessage = nil
        let endpoint = HostServiceEndpoint(
            serviceName: device.serviceName,
            host: device.host,
            port: device.port
        )
        do {
            try await HostVideoSession.requestControlSettings(endpoint: endpoint)
            controlSetupMessage = "已在手机通知栏准备好控制设置。"
            scheduleStateRefreshes()
        } catch {
            failureMessage = "无法在手机显示控制设置：\(error.localizedDescription)"
        }
        isRequestingControlSettings = false
    }

    private func requestScreenShare() async {
        isRequestingScreenShare = true
        screenShareSetupMessage = nil
        let endpoint = HostServiceEndpoint(
            serviceName: device.serviceName,
            host: device.host,
            port: device.port
        )
        do {
            try await HostVideoSession.requestScreenShare(endpoint: endpoint)
            screenShareSetupMessage = "已在手机通知栏准备好屏幕共享确认。"
            failureMessage = nil
            scheduleStateRefreshes()
        } catch {
            failureMessage = "无法在手机显示屏幕共享确认：\(error.localizedDescription)"
        }
        isRequestingScreenShare = false
    }

    private var connectionHint: String {
        HostControlPresentation.connectionHint(
            isConnecting: isConnecting,
            hasFirstFrame: renderer.hasFirstFrame,
            screenSharingEnabled: device.screenSharingEnabled,
            commandsEnabled: controlsAreEnabled,
            gesturesEnabled: gesturesAreEnabled,
            screenLocked: isScreenLocked,
            isRecoveringUnlockChannel: isRecoveringUnlockChannel,
            hasFailure: currentFailureMessage != nil
        )
    }

    private func scheduleStateRefreshes() {
        handoffRefreshTask?.cancel()
        handoffRefreshTask = Task { @MainActor in
            for _ in 0..<10 {
                guard !Task.isCancelled else { return }
                onRefresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func toggleImmersiveMode() {
        isImmersiveMode.toggle()
        columnVisibility = isImmersiveMode ? .detailOnly : .all
        MainWindowRegistry.shared.setFullScreen(isImmersiveMode)
    }

    private func presentControlError(_ error: Error, wasTouchGesture: Bool) {
        guard HostControlPresentation.isRecoverableControlError(error) else {
            failureMessage = error.localizedDescription
            return
        }

        // Do not keep a transparent input layer active after Android rejects
        // a command. The user should retain the live image and receive a
        // precise setup route, rather than repeatedly clicking an inert
        // surface or losing the viewer to a transport-error screen.
        liveCommandsEnabled = false
        if wasTouchGesture {
            liveGesturesEnabled = false
        }
        presentActionFeedback(
            wasTouchGesture
                ? "点击未执行：请在手机重新开启“远程手机控制”"
                : "操作未执行：请在手机重新开启“远程手机控制”",
            rejected: true
        )
        scheduleStateRefreshes()
    }

    private func presentActionFeedback(_ message: String, rejected: Bool = false) {
        actionFeedbackTask?.cancel()
        deliveredActionMessage = message
        deliveredActionWasRejected = rejected
        actionFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            deliveredActionMessage = nil
            deliveredActionWasRejected = false
        }
    }

    private func launchAppOnPhone() async {
        guard let session else { return }
        let packageName = launchPackageName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HostRemoteCommand.isValidAndroidPackageName(packageName) else {
            presentActionFeedback("请输入有效的 Android 应用包名", rejected: true)
            return
        }
        isLaunchingApp = true
        defer { isLaunchingApp = false }
        do {
            try await session.launchApp(packageName: packageName)
            presentActionFeedback("已启动：\(packageName)")
        } catch {
            presentActionFeedback(
                "启动失败：应用未安装、没有启动入口或手机仍处于锁屏",
                rejected: true
            )
        }
    }

    /// Sends the Mac's current clipboard text to the phone clipboard over
    /// the encrypted session. Only plain text is pushed and only on this
    /// explicit action — nothing is synchronised automatically.
    private func sendClipboardToPhone() async {
        guard let session else { return }
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.isEmpty
        else {
            presentActionFeedback("Mac 剪贴板没有可发送的文本", rejected: true)
            return
        }
        do {
            try await session.sendClipboardText(text)
            presentActionFeedback("已发送到手机剪贴板")
        } catch {
            presentActionFeedback(
                "手机未接受剪贴板：请确认手机端已升级到 Host 0.4.0 或稍后重试",
                rejected: true
            )
        }
    }

    private func videoRect(in container: CGSize) -> CGRect? {
        HostVideoGeometry.fittedVideoRect(
            source: renderer.videoSize,
            in: container
        )
    }
}

private extension DeviceDescriptor {
    var unlockConnectionDescription: String {
        connectionMode == .wifi
            ? "已信任的 Wi‑Fi 调试通道"
            : "已信任的 USB 调试通道"
    }
}

private struct LinkDockDirectionalPad: View {
    let onAction: (HostRemoteAction) -> Void
    let isEnabled: (HostRemoteAction) -> Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(LinkDockPalette.raised)
                .overlay {
                    Circle()
                        .stroke(LinkDockPalette.border, lineWidth: 1)
                }
                .shadow(color: LinkDockPalette.shadow, radius: 10, y: 4)

            directionButton(.swipeUp, systemImage: "chevron.up")
                .offset(y: -39)
            directionButton(.swipeDown, systemImage: "chevron.down")
                .offset(y: 39)
            directionButton(.swipeLeft, systemImage: "chevron.left")
                .offset(x: -39)
            directionButton(.swipeRight, systemImage: "chevron.right")
                .offset(x: 39)

            Button {
                onAction(.home)
            } label: {
                Text("主页")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 50, height: 50)
                    .background(
                        LinkDockPalette.surface,
                        in: Circle()
                    )
                    .overlay {
                        Circle()
                            .stroke(LinkDockPalette.border, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .foregroundStyle(
                isEnabled(.home) ? LinkDockPalette.accent : Color.secondary
            )
            .disabled(!isEnabled(.home))
            .help("回到手机主页")
        }
        .frame(width: 132, height: 132)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("手机方向控制")
    }

    private func directionButton(
        _ action: HostRemoteAction,
        systemImage: String
    ) -> some View {
        Button {
            onAction(action)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(
            isEnabled(action) ? Color.primary : Color.secondary
        )
        .disabled(!isEnabled(action))
        .help(action.title)
        .accessibilityLabel(action.title)
    }
}

private struct InspectorStatusRow: View {
    let title: String
    let detail: String
    let systemImage: String
    let isReady: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isReady ? LinkDockPalette.success : LinkDockPalette.warning)
                .frame(width: 30, height: 30)
                .background(
                    (isReady ? LinkDockPalette.success : LinkDockPalette.warning)
                        .opacity(0.09),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: isReady ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(
                    isReady ? LinkDockPalette.success : LinkDockPalette.warning
                )
        }
        .padding(.vertical, 3)
    }
}

private struct HostReadinessStep: View {
    let number: Int
    let title: String
    let detail: String
    let isReady: Bool
    let isCurrent: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                Circle()
                    .fill(markerColor.opacity(isCurrent || isReady ? 0.24 : 0.12))
                if isReady {
                    Image(systemName: "checkmark")
                        .font(.caption.bold())
                        .foregroundStyle(.green)
                } else {
                    Text(String(number))
                        .font(.caption.bold())
                        .foregroundStyle(isCurrent ? LinkDockPalette.accent : Color.secondary)
                }
            }
            .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                    if isCurrent {
                        Text("当前")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(LinkDockPalette.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.blue.opacity(0.16), in: Capsule())
                    }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)
        }
    }

    private var markerColor: Color {
        if isReady { return .green }
        if isCurrent { return LinkDockPalette.accent }
        return .secondary
    }
}

private struct HostSampleBufferSurface: NSViewRepresentable {
    let renderer: H264SampleBufferRenderer

    func makeNSView(context: Context) -> SampleBufferContainerView {
        SampleBufferContainerView(displayLayer: renderer.displayLayer)
    }

    func updateNSView(_ nsView: SampleBufferContainerView, context: Context) {
        nsView.install(renderer.displayLayer)
    }
}

private final class SampleBufferContainerView: NSView {
    private var displayLayer: AVSampleBufferDisplayLayer

    init(displayLayer: AVSampleBufferDisplayLayer) {
        self.displayLayer = displayLayer
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        displayLayer.videoGravity = .resizeAspect
        layer?.addSublayer(displayLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func install(_ layer: AVSampleBufferDisplayLayer) {
        guard displayLayer !== layer else { return }
        displayLayer.removeFromSuperlayer()
        displayLayer = layer
        displayLayer.videoGravity = .resizeAspect
        self.layer?.addSublayer(layer)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        displayLayer.frame = bounds
    }

    // NSViewRepresentable views can still win AppKit hit testing even when
    // SwiftUI applies `allowsHitTesting(false)` to their wrapper. The video
    // surface is display-only; always return nil so the SwiftUI interaction
    // plane above it receives clicks and drags deterministically.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

/// The video renderer lives in an AppKit subtree. A sibling SwiftUI
/// `DragGesture` is not consistently routed above it on macOS, which makes
/// the screen look controllable while clicks only move the local pointer. This
/// intentionally small NSView is the topmost, event-owning control plane.
private struct HostPointerControlSurface: NSViewRepresentable {
    let onGesture: (CGPoint, CGPoint) -> Void

    func makeNSView(context: Context) -> HostPointerControlView {
        let view = HostPointerControlView()
        view.onGesture = onGesture
        view.setAccessibilityElement(true)
        view.setAccessibilityLabel("手机画面控制区域")
        return view
    }

    func updateNSView(_ nsView: HostPointerControlView, context: Context) {
        nsView.onGesture = onGesture
    }
}

private final class HostPointerControlView: NSView {
    var onGesture: ((CGPoint, CGPoint) -> Void)?
    private var gestureStart: CGPoint?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        gestureStart = clampedLocation(for: event)
    }

    override func mouseUp(with event: NSEvent) {
        defer { gestureStart = nil }
        guard let start = gestureStart,
              let end = clampedLocation(for: event)
        else { return }
        onGesture?(start, end)
    }

    private func clampedLocation(for event: NSEvent) -> CGPoint? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let location = convert(event.locationInWindow, from: nil)
        return CGPoint(
            x: min(max(location.x, bounds.minX), bounds.maxX),
            y: min(max(location.y, bounds.minY), bounds.maxY)
        )
    }
}
