import SwiftUI

struct SidebarView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                LinkDockBrandLockup()
                Spacer()
            }
            .padding(.horizontal, 20)
            .frame(height: 74)

            Divider().overlay(LinkDockPalette.border)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        sidebarSectionTitle("我的设备")
                        Spacer()
                        if model.isScanning || model.isDiscoveringHostDevices {
                            ProgressView()
                                .controlSize(.mini)
                                .padding(.trailing, 8)
                        }
                    }

                    if model.hostPairedDevices.isEmpty && model.nonHostManagedDevices.isEmpty {
                        VStack(spacing: 7) {
                            Image(systemName: "iphone.slash")
                                .font(.title3)
                                .foregroundStyle(.tertiary)
                            Text("还没有设备")
                                .font(.callout.weight(.semibold))
                            Text(model.isScanning ? "正在查找附近手机…" : "添加第一台手机")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 22)
                        .background(
                            LinkDockPalette.surface,
                            in: RoundedRectangle(
                                cornerRadius: LinkDockRadius.card,
                                style: .continuous
                            )
                        )
                        .overlay {
                            RoundedRectangle(
                                cornerRadius: LinkDockRadius.card,
                                style: .continuous
                            )
                            .stroke(
                                LinkDockPalette.border,
                                style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                            )
                        }
                    } else {
                        ForEach(model.hostPairedDevices) { device in
                            let selection = model.preferredSidebarSelection(
                                forHostDeviceID: device.id
                            )
                            SidebarNavigationRow(
                                isSelected: model.selection == selection
                            ) {
                                model.selection = selection
                            } content: {
                                HostDeviceSidebarRow(
                                    device: device,
                                    onlineDevice: model.authenticatedHostDevices.first { $0.id == device.id },
                                    linkedDevice: model.linkedManagedDevice(forHostDeviceID: device.id),
                                    isControlling: model.linkedManagedDevice(forHostDeviceID: device.id)
                                        .map(model.isActivelyControlling) ?? false,
                                    isRecovering: !model.hasCompletedInitialHostDiscovery
                                        || model.isDiscoveringHostDevices
                                )
                            }
                            .contextMenu {
                                Button("打开控制工作台") {
                                    model.selection = model.preferredSidebarSelection(
                                        forHostDeviceID: device.id
                                    )
                                }
                                if let directDevice = model.linkedManagedDevice(
                                    forHostDeviceID: device.id
                                ), directDevice.isOnline {
                                    Button(
                                        model.isActivelyControlling(directDevice)
                                            ? "显示手机控制画面"
                                            : "开始直接控制"
                                    ) {
                                        model.selection = .device(directDevice.id)
                                        if model.isActivelyControlling(directDevice) {
                                            model.showMirrorViewer()
                                        } else {
                                            Task { await model.startMirror() }
                                        }
                                    }
                                }
                                if model.authenticatedHostDevices.contains(where: { $0.id == device.id }) {
                                    Menu("快捷控制") {
                                        ForEach(HostRemoteAction.allCases) { action in
                                            Button(action.title) {
                                                Task { await model.performHostAction(action, on: device.id) }
                                            }
                                            .disabled(!model.canPerformHostAction(action, on: device.id))
                                        }
                                    }
                                }
                                Button("查看长期连接设置") {
                                    model.selection = .hostDevice(device.id)
                                }
                            }
                        }

                        ForEach(model.nonHostManagedDevices) { device in
                            let selection = SidebarSelection.device(device.id)
                            SidebarNavigationRow(
                                isSelected: model.selection == selection
                            ) {
                                model.selection = selection
                            } content: {
                                ManagedDeviceSidebarRow(device: device)
                            }
                            .contextMenu {
                                if device.isOnline {
                                    Button("开始兼容控制") {
                                        model.selection = selection
                                        Task { await model.startMirror() }
                                    }
                                }
                            }
                        }
                    }

                    SidebarNavigationRow(
                        isSelected: model.selection == .guide
                    ) {
                        model.selection = .guide
                    } content: {
                        Label("添加设备", systemImage: "plus")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(LinkDockPalette.accent)
                    }

                    sidebarSectionTitle("支持与设置")
                        .padding(.top, 14)

                    SidebarNavigationRow(
                        isSelected: model.selection == .diagnostics
                    ) {
                        model.selection = .diagnostics
                    } content: {
                        Label("诊断与日志", systemImage: "waveform.path.ecg")
                            .font(.callout.weight(.medium))
                    }

                    SettingsLink {
                        HStack(spacing: 10) {
                            Image(systemName: "gearshape")
                                .frame(width: 20)
                            Text("设置")
                                .font(.callout.weight(.medium))
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 42)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    securitySummary
                        .padding(.top, 14)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 16)
            }

            Divider().overlay(LinkDockPalette.border)

            HStack(spacing: 11) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 28, height: 28)
                    Circle()
                        .fill(LinkDockPalette.success)
                        .frame(width: 8, height: 8)
                        .overlay(
                            Circle().stroke(LinkDockPalette.surface, lineWidth: 1.5)
                        )
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("本机 · Mac")
                        .font(.caption.weight(.semibold))
                    Text("局域网安全模式")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .frame(height: 58)
            .background(
                LinkDockPalette.surface,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(LinkDockPalette.border, lineWidth: 1)
            }
            .padding(14)
        }
        .background(LinkDockPalette.sidebar)
        .navigationTitle("")
    }

    private var securitySummary: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinkDockPalette.success.opacity(0.12))
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(LinkDockPalette.success)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text("安全连接已建立")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LinkDockPalette.success)
                Text("身份与配对凭据仅保存在本机")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinkDockPalette.surface,
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(LinkDockPalette.border, lineWidth: 1)
        }
    }

    private func sidebarSectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.bottom, 3)
    }
}

private struct SidebarNavigationRow<Content: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let content: Content

    @State private var isHovering = false

    init(
        isSelected: Bool,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.isSelected = isSelected
        self.action = action
        self.content = content()
    }

    var body: some View {
        Button(action: action) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            isSelected
                ? YQColor.hover.opacity(1.4)
                : isHovering ? YQColor.hover : Color.clear,
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(YQColor.border, lineWidth: 1)
            }
        }
        .shadow(
            color: isSelected ? Color.black.opacity(0.04) : .clear,
            radius: 6,
            y: 2
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { isHovering = $0 }
    }
}

private struct HostDeviceSidebarRow: View {
    let device: HostPairedDevice
    let onlineDevice: AuthenticatedHostDevice?
    let linkedDevice: ManagedDevice?
    let isControlling: Bool
    let isRecovering: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(LinkDockPalette.accent)
                    .frame(width: 32, height: 38)
                    .background(
                        LinkDockPalette.accent.opacity(0.11),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )

                Circle()
                    .fill(
                        statusColor
                    )
                    .frame(width: 8, height: 8)
                    .overlay(Circle().stroke(.background, lineWidth: 1.5))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .help(
            helpText
        )
    }

    private var statusText: String {
        if let onlineDevice,
           onlineDevice.screenSharingEnabled,
           onlineDevice.commandsEnabled {
            return "在线 · 画面与控制已就绪"
        }
        if isControlling, let linkedDevice {
            return "\(linkedDevice.activeConnectionTitle) · 控制中"
        }
        if let linkedDevice, linkedDevice.isOnline {
            return "\(linkedDevice.activeConnectionTitle) 已连接 · 可直接控制"
        }
        if let onlineDevice {
            if onlineDevice.screenSharingEnabled { return "在线 · 等待控制权限" }
            return "在线 · 等待屏幕共享"
        }
        return isRecovering ? "正在恢复连接" : "已记住 · 离线"
    }

    private var statusColor: Color {
        if onlineDevice?.screenSharingEnabled == true,
           onlineDevice?.commandsEnabled == true {
            return .green
        }
        if linkedDevice?.isOnline == true { return .green }
        return isRecovering ? .blue : .secondary
    }

    private var helpText: String {
        if isControlling { return "正在通过已授权的本机连接控制手机" }
        if linkedDevice?.isOnline == true {
            return "已配对手机的 USB/Wi-Fi 直连已就绪"
        }
        if onlineDevice != nil { return "安全连接已在线，等待画面或控制权限" }
        return isRecovering ? "正在安全恢复已配对手机" : "设备已记住，等待同一局域网上线"
    }
}

private struct ManagedDeviceSidebarRow: View {
    let device: ManagedDevice

    var body: some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(LinkDockPalette.accent)
                    .frame(width: 32, height: 38)
                    .background(
                        LinkDockPalette.accent.opacity(0.11),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )

                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                    .overlay(Circle().stroke(.background, lineWidth: 1.5))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(device.displayName)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .help(device.isOnline ? "兼容通道在线" : "兼容设备已记住")
    }

    private var statusText: String {
        if device.isOnline { return "兼容 · \(device.activeConnectionTitle)" }
        if device.availability == .unauthorized { return "等待手机授权" }
        let relative = RelativeDateTimeFormatter().localizedString(
            for: device.known.lastSeenAt,
            relativeTo: .now
        )
        return "离线 · \(relative)在线"
    }

    private var statusColor: Color {
        switch device.availability {
        case .device: .green
        case .unauthorized: .orange
        case .offline, .unknown: .secondary
        }
    }
}
