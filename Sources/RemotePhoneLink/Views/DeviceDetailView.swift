import SwiftUI

struct DeviceDetailView: View {
    @Bindable var model: AppModel
    let device: ManagedDevice

    @State private var isShowingUnlockSheet = false
    @State private var isShowingRenameSheet = false
    @State private var isConfirmingForget = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                hero

                if case let .failed(message) = model.connectionState {
                    connectionIssueBanner(message: message)
                }

                if device.availability == .unauthorized {
                    authorizationCard
                } else if device.isOnline {
                    dashboard
                } else {
                    offlineCard
                }
            }
            .padding(30)
            .frame(maxWidth: 1080, alignment: .leading)
        }
        .background(LinkDockPalette.window)
        .navigationTitle("")
        .sheet(isPresented: $isShowingUnlockSheet) {
            if let transport = device.preferredTransport {
                UnlockPhoneSheet(
                    model: model,
                    serial: transport.serial,
                    deviceName: device.displayName,
                    connectionDescription: transport.connectionMode == .wifi
                        ? "已信任的 Wi‑Fi 调试通道"
                        : "已信任的 USB 调试通道"
                )
            }
        }
        .sheet(isPresented: $isShowingRenameSheet) {
            RenameDeviceSheet(
                currentName: device.known.customName ?? device.displayName,
                modelName: device.known.model
            ) { newName in
                model.renameDevice(id: device.id, to: newName)
            }
        }
        .confirmationDialog(
            "从这台 Mac 移除 \(device.displayName)？",
            isPresented: $isConfirmingForget
        ) {
            Button("移除本机记录", role: .destructive) {
                model.forgetSelectedDevice()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只会删除本地设备记录，不会清除手机内容。")
        }
    }

    private var hero: some View {
        HStack(spacing: 20) {
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinkDockPalette.accent.opacity(0.12))
                    .frame(width: 72, height: 82)
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(LinkDockPalette.accent)
                Circle()
                    .fill(device.isOnline ? LinkDockPalette.success : Color.secondary)
                    .frame(width: 12, height: 12)
                    .overlay(Circle().stroke(LinkDockPalette.panel, lineWidth: 2))
                    .offset(x: -6, y: -6)
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 10) {
                    Text(device.displayName)
                        .font(.system(size: 27, weight: .bold, design: .rounded))
                    Button {
                        isShowingRenameSheet = true
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("重命名设备")
                    StatusPill(
                        title: device.isOnline ? "在线" : device.availability.title,
                        color: device.isOnline ? .green : .secondary
                    )
                }

                HStack(spacing: 12) {
                    if let modelName = device.known.model {
                        Text(modelName)
                    }
                    if let version = device.known.androidVersion {
                        Text("Android \(version)")
                    }
                    if let resolution = device.known.resolution {
                        Text(resolution)
                    }
                }
                .foregroundStyle(.secondary)

                Label(
                    device.isOnline
                        ? connectionSummary
                        : "上次在线：\(formattedLastSeen)",
                    systemImage: device.isOnline ? "bolt.horizontal.circle.fill" : "clock"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 20)

            if device.isOnline {
                VStack(alignment: .trailing, spacing: 10) {
                    if model.connectionState.isActive {
                        Button {
                            model.showMirrorViewer()
                        } label: {
                            Label("显示控制画面", systemImage: "rectangle.inset.filled")
                        }
                        .buttonStyle(LinkDockIconButtonStyle(isProminent: true))

                        Button("停止控制", role: .destructive) {
                            model.stopMirror()
                        }
                        .buttonStyle(LinkDockIconButtonStyle())
                    } else {
                        Button {
                            Task { await model.startMirror() }
                        } label: {
                            Label("开始控制", systemImage: "play.fill")
                                .frame(minWidth: 92)
                        }
                        .buttonStyle(LinkDockIconButtonStyle(isProminent: true))
                        .controlSize(.large)
                    }

                    Text(model.connectionState.title)
                        .font(.caption)
                        .foregroundStyle(stateColor)

                    if model.connectionState.isActive,
                       model.connectionState != .connected {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            } else {
                Button {
                    Task { await model.reconnectLastWiFi() }
                } label: {
                    Label("重新连接", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(LinkDockIconButtonStyle(isProminent: true))
                .controlSize(.large)
                .disabled(model.connectionState.isActive)
            }
        }
        .padding(22)
        .background(
            LinkDockPalette.panel,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(LinkDockPalette.border, lineWidth: 1)
        }
    }

    private var dashboard: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 330), spacing: 16, alignment: .top)],
            alignment: .leading,
            spacing: 16
        ) {
            quickControlsCard
            connectionCard
            qualityCard
            securityCard
        }
    }

    private func connectionIssueBanner(message: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("连接没有完成")
                    .font(.headline)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
            Button("重试") {
                Task {
                    await model.refreshDevices(silent: true)
                    if model.canStartMirror {
                        await model.startMirror()
                    } else {
                        await model.reconnectLastWiFi()
                    }
                }
            }
            .buttonStyle(LinkDockIconButtonStyle(isProminent: true))
        }
        .padding(16)
        .background(
            LinkDockPalette.warning.opacity(0.1),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.orange.opacity(0.25), lineWidth: 0.5)
        }
    }

    private var quickControlsCard: some View {
        SectionCard(title: "快捷控制", systemImage: "cursorarrow.motionlines") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                ForEach(RemoteControlAction.allCases) { action in
                    Button {
                        Task { await model.perform(action) }
                    } label: {
                        Label(action.title, systemImage: action.systemImage)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }

            Divider()

            if model.connectionState == .connected {
                Button {
                    model.showMirrorViewer()
                } label: {
                    Label("显示手机控制画面", systemImage: "rectangle.inset.filled")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(LinkDockIconButtonStyle(isProminent: true))

                Text("控制画面会在独立窗口中打开；看到画面后请直接在该窗口点击、拖动或滚动。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                isShowingUnlockSheet = true
            } label: {
                Label("唤醒并安全解锁手机", systemImage: "lock.open.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(LinkDockIconButtonStyle(isProminent: true))

            Text("快捷按钮可随时使用；点击、拖动、滚轮和键盘输入请直接在独立控制窗口操作。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var connectionCard: some View {
        SectionCard(title: "连接与自动恢复", systemImage: "antenna.radiowaves.left.and.right") {
            Picker("连接策略", selection: connectionPreferenceBinding) {
                ForEach(ConnectionPreference.allCases) { preference in
                    Label(preference.title, systemImage: preference.systemImage)
                        .tag(preference)
                }
            }
            .pickerStyle(.menu)

            Text(device.known.effectiveConnectionPreference.summary)
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle("设备上线后自动开始控制", isOn: automaticControlBinding)

            if model.connectionState == .connected {
                Text("连接策略会在下一次启动或重连时生效。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack(spacing: 8) {
                ConnectionBadge(
                    title: "USB",
                    systemImage: "cable.connector",
                    isActive: device.hasAuthorizedUSB
                )
                ConnectionBadge(
                    title: "Wi-Fi",
                    systemImage: "wifi",
                    isActive: device.hasAuthorizedWiFi
                )
            }

            if device.hasAuthorizedWiFi {
                Label("无线连接已记住，动态端口变化时会自动重新发现。", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else if device.hasAuthorizedUSB {
                Text("完成一次无线连接后即可拔下数据线；以后应用会优先使用 Wi-Fi。")
                    .foregroundStyle(.secondary)
            }

            if let activeMode = model.activeConnectionMode {
                Label("当前控制通道：\(activeMode.title)", systemImage: activeMode.systemImage)
                    .font(.callout.weight(.semibold))
            }

            if device.hasAuthorizedUSB {
                Button(model.isConfiguringWiFi ? "正在配置…" : "配置并记住 Wi-Fi") {
                    Task { await model.configureWiFi() }
                }
                .disabled(model.isConfiguringWiFi || model.connectionState.isActive)
            }

            if device.hasAuthorizedWiFi {
                Button("断开本次 Wi-Fi 连接", role: .destructive) {
                    Task { await model.disconnectSelectedWiFi() }
                }
            }

            if device.wifiTransport?.usesLegacyWiFi == true {
                Label("当前是旧版 5555 连接，手机重启后可能失效。", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var qualityCard: some View {
        SectionCard(title: "画面与体验", systemImage: "display") {
            Picker("画质", selection: $model.selectedProfile) {
                ForEach(StreamProfile.allCases) { profile in
                    Text(profile.title).tag(profile)
                }
            }
            .pickerStyle(.segmented)

            Text(model.selectedProfile.summary)
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle("转发手机音频", isOn: $model.audioEnabled)
            Toggle("保持手机亮屏", isOn: $model.keepScreenAwake)
            Toggle("同步剪贴板", isOn: $model.clipboardSyncEnabled)

            Divider()

            Picker("点击方式", selection: controlInputModeBinding) {
                ForEach(ControlInputMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.menu)

            Text(controlInputExplanation)
                .font(.caption)
                .foregroundStyle(.secondary)

            if model.resolvedControlInputMode(for: device) == .compatibilityMouse {
                Label("兼容鼠标已启用；光标会进入手机。按一下 ⌥ Option 可在手机控制与 Mac 光标之间切换。", systemImage: "computermouse.fill")
                    .font(.caption)
                    .foregroundStyle(.green)

                if model.controlInputMode == .automatic,
                   device.known.verifiedControlInputMode == .compatibilityMouse {
                    Button("重新检测普通直点") {
                        model.retryAutomaticDirectTouch(for: device)
                    }
                    .font(.caption)
                }
            }

            if model.clipboardSyncEnabled {
                Label("不要通过剪贴板同步密码或密钥。", systemImage: "exclamationmark.shield")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var controlInputModeBinding: Binding<ControlInputMode> {
        Binding(
            get: { model.controlInputMode },
            set: { model.setControlInputMode($0) }
        )
    }

    private var controlInputExplanation: String {
        let resolved = model.resolvedControlInputMode(for: device)
        if model.controlInputMode == .automatic,
           resolved == .compatibilityMouse,
           device.known.verifiedControlInputMode == .compatibilityMouse {
            return "这台手机曾明确拒绝普通直点，应用已为它记住兼容鼠标；可以随时重新检测。"
        }
        return model.controlInputMode.summary
    }

    private var securityCard: some View {
        SectionCard(title: "信任与安全", systemImage: "checkmark.shield") {
            if device.known.permanentlyTrustsThisMac {
                Label("这台 Mac 已被手机长期信任", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Text("调试授权不会再因长时间未连接而自动过期；设备信息仅保存在这台 Mac。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("将这台私人 Mac 设为长期可信，避免 Android 默认的调试授权闲置超时。")
                    .foregroundStyle(.secondary)
                Button(model.isConfiguringTrust ? "正在设置…" : "长期信任这台 Mac") {
                    Task { await model.configurePermanentTrust() }
                }
                .disabled(model.isConfiguringTrust)
            }

            Divider()

            Label("密码画面为什么会黑？", systemImage: "eye.slash")
                .font(.subheadline.weight(.semibold))
            Text("锁屏密码层可能被 Android 或厂商系统禁止录屏，因此控制窗口会暂时变黑。这不是断线。使用“唤醒并安全解锁手机”可在 Mac 的安全输入框中提交英文字母或数字锁屏密码；密码不会保存或写入日志。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("从本机移除此设备", role: .destructive) {
                isConfirmingForget = true
            }
        }
    }

    private var authorizationCard: some View {
        SectionCard(title: "等待手机确认", systemImage: "exclamationmark.triangle.fill") {
            Text("请保持手机解锁，并在“允许 USB 调试”弹窗中勾选“始终允许使用这台计算机”，然后点击重新扫描。")
                .foregroundStyle(.secondary)
            Button("我已允许，重新扫描") {
                Task { await model.refreshDevices() }
            }
            .buttonStyle(LinkDockIconButtonStyle(isProminent: true))
        }
    }

    private var offlineCard: some View {
        SectionCard(title: "设备已保存在我的设备中", systemImage: "iphone.and.arrow.forward") {
            Text("应用没有忘记这台手机。它会定期查找已配对的无线调试服务；你也可以现在重新连接，或插入 USB 数据线作为自动回退。")
                .foregroundStyle(.secondary)

            if device.known.effectiveAutomaticallyStartsControl {
                Label("自动恢复已开启；设备重新上线后会继续控制。", systemImage: "arrow.clockwise.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Label("自动控制已关闭；重新上线后只恢复设备连接。", systemImage: "pause.circle")
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("立即重新连接") {
                    Task { await model.reconnectLastWiFi() }
                }
                .buttonStyle(LinkDockIconButtonStyle(isProminent: true))
                .disabled(model.connectionState.isActive)

                Button("刷新 USB") {
                    Task { await model.refreshDevices() }
                }
                .disabled(model.isScanning)
            }

            Divider()

            Button("从本机移除此设备", role: .destructive) {
                isConfirmingForget = true
            }
        }
    }

    private var formattedLastSeen: String {
        device.known.lastSeenAt.formatted(date: .abbreviated, time: .shortened)
    }

    private var connectionSummary: String {
        if let activeMode = model.activeConnectionMode {
            return "控制会话：\(activeMode.title) · 可用 \(device.activeConnectionTitle)"
        }
        return "可用连接：\(device.activeConnectionTitle)"
    }

    private var connectionPreferenceBinding: Binding<ConnectionPreference> {
        Binding(
            get: { device.known.effectiveConnectionPreference },
            set: { model.setConnectionPreference($0, for: device.id) }
        )
    }

    private var automaticControlBinding: Binding<Bool> {
        Binding(
            get: { device.known.effectiveAutomaticallyStartsControl },
            set: { model.setAutomaticControl($0, for: device.id) }
        )
    }

    private var stateColor: Color {
        switch model.connectionState {
        case .connected: .green
        case .failed: .red
        case .unauthorized: .orange
        default: .secondary
        }
    }
}
