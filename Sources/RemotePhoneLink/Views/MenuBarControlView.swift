import AppKit
import SwiftUI

struct MenuBarControlView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage(PreferenceKeys.appearanceMode) private var appearanceModeRawValue
        = AppearanceMode.system.rawValue

    var body: some View {
        if let host = activeHost {
            Text(host.name)
            Text(hostStatusText(host))

            Divider()

            Button("打开控制工作台") {
                model.selection = model.preferredSidebarSelection(
                    forHostDeviceID: host.id
                )
                showMainWindow()
            }
            .keyboardShortcut(.return, modifiers: [.command])

            if let online = onlineHost(host) {
                Menu("快捷控制") {
                    ForEach(HostRemoteAction.allCases) { action in
                        Button(action.title) {
                            Task {
                                await model.performHostAction(action, on: online.id)
                            }
                        }
                        .disabled(!model.canPerformHostAction(action, on: online.id))
                    }
                }
            } else {
                Button("立即重新发现") {
                    Task { await model.discoverHostDevices() }
                }
                .disabled(model.isDiscoveringHostDevices)
            }
        } else if let device = activeDevice {
            Text(device.displayName)
            Text(statusText(for: device))

            Divider()

            if model.connectionState.isActive {
                Button("停止控制") {
                    model.stopMirror()
                }
            } else if device.isOnline {
                Button("开始控制") {
                    select(device)
                    Task { await model.startMirror() }
                }
                .keyboardShortcut(.return, modifiers: [.command])
            } else {
                Button("重新连接") {
                    select(device)
                    Task { await model.reconnectLastWiFi() }
                }
            }

            Button("唤醒手机") {
                select(device)
                Task { await model.perform(.wake) }
            }
            .disabled(!device.isOnline)
        } else {
            Text("还没有添加设备")
            Button("刷新设备") {
                Task { await model.refreshDevices() }
            }
        }

        Divider()

        Button("打开主窗口") {
            showMainWindow()
        }

        Menu("外观主题") {
            ForEach(AppearanceMode.allCases) { mode in
                Button {
                    appearanceModeRawValue = mode.rawValue
                    mode.applyToApplication()
                } label: {
                    if appearanceModeRawValue == mode.rawValue {
                        Label(mode.title, systemImage: "checkmark")
                    } else {
                        Text(mode.title)
                    }
                }
            }
        }

        SettingsLink {
            Text("设置…")
        }

        Divider()

        Button("退出LinkDock") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: [.command])
    }

    private var activeDevice: ManagedDevice? {
        model.selectedManagedDevice ?? model.managedDevices.first
    }

    private var activeHost: HostPairedDevice? {
        switch model.selection {
        case let .hostDevice(id):
            return model.hostPairedDevices.first(where: { $0.id == id })
        case .device:
            return nil
        case .guide, .diagnostics, .none:
            return model.hostPairedDevices.first
        }
    }

    private func onlineHost(_ host: HostPairedDevice) -> AuthenticatedHostDevice? {
        model.authenticatedHostDevices.first(where: { $0.id == host.id })
    }

    private func hostStatusText(_ host: HostPairedDevice) -> String {
        guard let online = onlineHost(host) else {
            return model.isDiscoveringHostDevices
                ? "正在恢复安全连接"
                : "已记住 · 等待自动恢复"
        }
        if online.screenLocked == true {
            return "在线 · 等待安全解锁"
        }
        if online.screenSharingEnabled, online.commandsEnabled {
            return "在线 · 画面与控制已就绪"
        }
        if online.screenSharingEnabled {
            return "在线 · 当前仅查看"
        }
        return "在线 · 等待屏幕共享"
    }

    private func statusText(for device: ManagedDevice) -> String {
        if model.connectionState == .connected,
           let mode = model.activeConnectionMode {
            return "控制中 · \(mode.title)"
        }
        if device.isOnline { return "在线 · \(device.activeConnectionTitle)" }
        return "离线 · 等待自动恢复"
    }

    private func select(_ device: ManagedDevice) {
        if model.selectedManagedDevice?.id != device.id {
            model.selection = .device(device.id)
        }
    }

    private func showMainWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
