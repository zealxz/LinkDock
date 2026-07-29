import SwiftUI

/// A standalone device library view that displays all remembered and
/// discovered devices using the YQDeviceCard component. Designed to
/// occupy the second column in the wide (>=1440) layout, or be embedded
/// within the combined sidebar in narrower configurations.
struct DeviceLibraryView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("我的设备")
                    .font(YQFont.h3)
                    .foregroundStyle(YQColor.textPrimary)
                Spacer()
                refreshButton
            }
            .padding(.horizontal, YQSpacing.md)
            .padding(.vertical, YQSpacing.sm)

            Divider().overlay(YQColor.border)

            // Device list
            ScrollView {
                VStack(spacing: YQSpacing.xs) {
                    // Host paired devices
                    ForEach(model.hostPairedDevices, id: \.id) { device in
                        let onlineDevice = model.authenticatedHostDevices.first {
                            $0.id == device.id
                        }
                        YQDeviceCard(
                            name: device.name,
                            status: hostDeviceStatus(device, online: onlineDevice),
                            connectionType: onlineDevice != nil ? "局域网" : nil,
                            isSelected: model.selection == .hostDevice(device.id)
                        ) {
                            let selection = model.preferredSidebarSelection(
                                forHostDeviceID: device.id
                            )
                            model.selection = selection
                        }
                    }

                    // ADB/scrcpy managed devices (non-host)
                    ForEach(model.nonHostManagedDevices, id: \.id) { device in
                        YQDeviceCard(
                            name: device.displayName,
                            status: managedDeviceStatus(device),
                            connectionType: device.isOnline
                                ? (device.preferredTransport?.connectionMode == .wifi
                                    ? "局域网" : "USB")
                                : nil,
                            subtitle: device.known.model,
                            isSelected: model.selection == .device(device.id)
                        ) {
                            model.selection = .device(device.id)
                        }
                    }

                    // Add device card
                    YQAddDeviceCard {
                        model.selection = .guide
                    }
                    .padding(.top, YQSpacing.xs)
                }
                .padding(YQSpacing.sm)
            }
        }
        .background(YQColor.canvas)
    }

    // MARK: - Subviews

    private var refreshButton: some View {
        Button {
            Task {
                await model.refreshDevices()
                await model.discoverHostDevices()
            }
        } label: {
            if model.isScanning || model.isDiscoveringHostDevices {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .medium))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(YQColor.primary)
        .disabled(model.isScanning || model.isDiscoveringHostDevices)
        .help("刷新设备列表")
    }

    // MARK: - Status Mapping

    private func hostDeviceStatus(
        _ device: HostPairedDevice,
        online: AuthenticatedHostDevice?
    ) -> YQDeviceStatus {
        guard let online else {
            if !model.hasCompletedInitialHostDiscovery {
                return .recovering
            }
            return .offline
        }
        if online.screenLocked == true {
            return .locked
        }
        if online.screenSharingEnabled && online.commandsEnabled {
            return .online
        }
        if online.screenSharingEnabled {
            return .viewOnly
        }
        return .recovering
    }

    private func managedDeviceStatus(_ device: ManagedDevice) -> YQDeviceStatus {
        switch device.availability {
        case .device:
            return .online
        case .unauthorized:
            return .unauthorized
        case .offline:
            return .offline
        case .unknown:
            return .offline
        }
    }
}
