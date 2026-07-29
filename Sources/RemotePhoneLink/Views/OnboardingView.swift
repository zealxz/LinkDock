import SwiftUI

struct OnboardingView: View {
    @Bindable var model: AppModel
    @State private var isShowingHostPairing = false
    @State private var isShowingHostInstaller = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                RuntimeStatusCard(model: model)

                if !model.nonHostManagedDevices.isEmpty {
                    rememberedDevicesCard
                }

                longTermHostCard

                sectionHeading(
                    "兼容连接",
                    caption: "适用于旧设备、维护操作或首次初始化"
                )

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)],
                    alignment: .leading,
                    spacing: 16
                ) {
                    usbCard
                    wirelessCard
                }

                firstConnectionCard
            }
            .padding(30)
            .frame(maxWidth: 1060, alignment: .leading)
        }
        .background(YQColor.canvas)
        .navigationTitle("")
        .sheet(isPresented: $isShowingHostPairing) {
            HostPairingSheet(model: model)
        }
        .sheet(isPresented: $isShowingHostInstaller) {
            HostInstallerSheet(model: model)
        }
        .task {
            if model.consumeAutomaticHostPairingRequest() {
                isShowingHostPairing = true
            }
        }
    }

    private var longTermHostCard: some View {
        SectionCard(title: "长期无线连接", systemImage: "qrcode.viewfinder") {
            HStack(alignment: .center, spacing: 22) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(YQColor.primary.opacity(0.12))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(YQColor.primary.opacity(0.20), lineWidth: 1)
                        }
                    Image(systemName: "iphone.and.arrow.forward")
                        .font(.system(size: 29, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(YQColor.primary)
                }
                .frame(width: 68, height: 68)
                .shadow(color: YQColor.primary.opacity(0.10), radius: 12, y: 5)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("扫码一次，之后自动发现")
                            .font(.title3.weight(.semibold))
                        Text("推荐")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(YQColor.success)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                YQColor.success.opacity(0.12),
                                in: Capsule()
                            )
                    }
                    Text("LinkDock通过设备身份而不是固定 IP 记住手机。重启或地址变化后，只要手机端服务在线，Mac 会在同一局域网自动恢复。")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if model.hostPairedDevices.isEmpty {
                        Label("配对密钥只保存在 Mac 钥匙串和手机安全存储", systemImage: "lock.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Label(
                            "已安全配对 \(model.hostPairedDevices.count) 台 · \(model.authenticatedHostDevices.count) 台在线",
                            systemImage: "checkmark.circle.fill"
                        )
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 8) {
                    if let primaryDevice = model.hostPairedDevices.first {
                        Button("打开 \(primaryDevice.name)") {
                            // The app has one durable Host workspace. Moving
                            // there rather than opening a second video sheet
                            // prevents duplicate sessions and keeps recovery,
                            // PIN unlock, and control state in one place.
                            model.selection = .hostDevice(primaryDevice.id)
                        }
                        .buttonStyle(LinkDockIconButtonStyle(isProminent: true))
                        .controlSize(.large)

                        Button("添加另一台手机") {
                            isShowingHostPairing = true
                        }
                        .buttonStyle(LinkDockIconButtonStyle())
                    } else {
                        Button {
                            isShowingHostPairing = true
                        } label: {
                            Label("添加手机", systemImage: "plus")
                        }
                        .buttonStyle(LinkDockIconButtonStyle(isProminent: true))
                        .controlSize(.large)
                    }

                    Button("安装 / 更新手机端") {
                        isShowingHostInstaller = true
                    }
                    .buttonStyle(LinkDockIconButtonStyle())
                }
            }

            if !model.hostPairedDevices.isEmpty {
                Divider()

                ForEach(model.hostPairedDevices) { device in
                    let onlineDevice = model.authenticatedHostDevices.first { $0.id == device.id }
                    let isOnline = onlineDevice != nil
                    HStack(spacing: 10) {
                        Circle()
                            .fill(isOnline ? Color.green : Color.secondary)
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.name)
                                .font(.callout.weight(.semibold))
                            Text(hostStatusText(onlineDevice))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let onlineDevice, onlineDevice.commandsEnabled {
                            Menu("快捷控制") {
                                ForEach(HostRemoteAction.allCases) { action in
                                    Button {
                                        Task {
                                            await model.performHostAction(action, on: device.id)
                                        }
                                    } label: {
                                        Label(action.title, systemImage: action.systemImage)
                                    }
                                    .disabled(!model.canPerformHostAction(action, on: device.id))
                                }
                            }
                            .menuStyle(.borderlessButton)
                        }
                        Button("打开工作台") {
                            model.selection = .hostDevice(device.id)
                        }
                        .buttonStyle(LinkDockIconButtonStyle(isProminent: true))
                        .help(onlineDevice == nil
                            ? "设备离线时也可查看自动恢复状态"
                            : "打开画面、控制与设备状态工作台")
                        Button("移除", role: .destructive) {
                            model.forgetHostPairedDevice(id: device.id)
                        }
                        .buttonStyle(.borderless)
                    }
                }

                HStack {
                    Spacer()
                    Button(model.isDiscoveringHostDevices ? "正在查找…" : "立即查找已配对手机") {
                        Task { await model.discoverHostDevices() }
                    }
                    .disabled(model.isDiscoveringHostDevices)
                }
            }
        }
    }

    private func hostStatusText(_ device: AuthenticatedHostDevice?) -> String {
        guard let device else { return "已记住 · 等待手机上线" }
        if device.screenSharingEnabled, device.commandsEnabled {
            return "局域网在线 · 画面与控制已就绪"
        }
        if device.screenSharingEnabled {
            return "局域网在线 · 等待控制权限"
        }
        return "局域网在线 · 等待屏幕共享"
    }

    private var header: some View {
        ZStack(alignment: .bottomTrailing) {
            HStack(alignment: .center, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("连接你的 Android")
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                        Label("本地加密", systemImage: "lock.shield.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(YQColor.success)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                YQColor.success.opacity(0.11),
                                in: Capsule()
                            )
                    }
                    Text("添加一次，LinkDock会记住设备并在可信局域网自动恢复。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 18)

                ZStack {
                    Circle()
                        .fill(YQColor.primary.opacity(0.10))
                    Image(systemName: "iphone.and.arrow.forward")
                        .font(.system(size: 30, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(YQColor.primary)
                }
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
            }
            .padding(26)

            Circle()
                .fill(YQColor.primary.opacity(0.08))
                .frame(width: 220, height: 220)
                .offset(x: 52, y: 58)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .background(
            YQColor.stageGradient,
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(YQColor.border, lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.bottom, 2)
    }

    private var rememberedDevicesCard: some View {
        SectionCard(title: "本机设备库", systemImage: "person.crop.rectangle.stack") {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("已记住 \(model.nonHostManagedDevices.count) 台兼容设备")
                        .font(.headline)
                    Text("设备离线时也会保留，重新出现后自动合并连接。")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let first = model.nonHostManagedDevices.first {
                    Button("打开设备") {
                        model.selection = .device(first.id)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var usbCard: some View {
        SectionCard(title: "USB 添加", systemImage: "cable.connector") {
            Label("旧设备与兼容功能备用", systemImage: "bolt.fill")
                .foregroundStyle(.green)
            Text("连接数据线并确认一次 USB 调试授权。适合旧版 Android、scrcpy 兼容控制，或初始化传统无线调试。")
                .foregroundStyle(.secondary)

            Button(model.isScanning ? "正在查找…" : "查找 USB 手机") {
                Task { await model.refreshDevices() }
            }
            .buttonStyle(LinkDockIconButtonStyle())
            .disabled(model.isScanning)
        }
    }

    private var wirelessCard: some View {
        SectionCard(title: "Wi-Fi 添加", systemImage: "wifi") {
            Label("同一局域网的兼容通道", systemImage: "network")
                .foregroundStyle(.blue)
            Text("已完成 Android 系统无线调试配对时，可直接发现动态端口并恢复连接；长期可信连接不依赖这一项。")
                .foregroundStyle(.secondary)

            Button(model.isDiscoveringPairedWiFi ? "正在发现…" : "查找已配对手机") {
                Task { await model.discoverPairedWiFi() }
            }
            .buttonStyle(LinkDockIconButtonStyle())
            .disabled(model.connectionState.isActive || model.isDiscoveringPairedWiFi)
        }
    }

    private var firstConnectionCard: some View {
        SectionCard(title: "仅兼容模式需要的首次设置", systemImage: "checklist") {
            Label(
                model.hostPairedDevices.isEmpty
                    ? "推荐先使用上方的“长期无线连接”；下面是兼容模式的备用步骤。"
                    : "你已使用长期可信连接，无需完成下面步骤；它们只为旧设备或兼容控制保留。",
                systemImage: model.hostPairedDevices.isEmpty
                    ? "info.circle"
                    : "checkmark.shield.fill"
            )
            .font(.callout)
            .foregroundStyle(model.hostPairedDevices.isEmpty ? Color.secondary : .green)

            StepRow(number: 1, title: "打开开发者选项", detail: "设置 → 关于手机 → 连续点击版本号 7 次。")
            StepRow(number: 2, title: "打开 USB 调试", detail: "开发者选项 → USB 调试；连接后勾选始终允许此电脑。")
            StepRow(number: 3, title: "配置无线控制", detail: "进入设备主页，点击“配置并记住 Wi-Fi”。")

            Divider()

            Text("不安装LinkDock手机端时，Android 11 及以上可保存无线调试配对密钥；旧系统仍可通过 USB 初始化 Wi‑Fi。所有设备资料只保存在本机。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func sectionHeading(_ title: String, caption: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title3.weight(.semibold))
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }
}

private struct RuntimeStatusCard: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: statusImage)
                .foregroundStyle(statusColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.toolReadiness.title)
                    .font(.subheadline.weight(.semibold))
                if case let .unavailable(message) = model.toolReadiness {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            if case .unavailable = model.toolReadiness {
                Button("重新检查") {
                    Task { await model.recheckTools() }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            YQColor.surfaceRaised,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(YQColor.border, lineWidth: 1)
        }
    }

    private var statusImage: String {
        switch model.toolReadiness {
        case .checking: "hourglass"
        case .ready: "checkmark.seal.fill"
        case .unavailable: "exclamationmark.triangle.fill"
        }
    }

    private var statusColor: Color {
        switch model.toolReadiness {
        case .checking: .secondary
        case .ready: .green
        case .unavailable: .orange
        }
    }
}

private struct StepRow: View {
    let number: Int
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(String(number))
                .font(.caption.bold())
                .frame(width: 24, height: 24)
                .background(.tint, in: Circle())
                .foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
