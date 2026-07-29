import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        GeometryReader { geometry in
            let isWide = geometry.size.width >= 1440

            if isWide {
                // Wide layout: Navigation | Device List | Workspace | Inspector
                // The inspector is part of the workspace (HostVideoSheet)
                HStack(spacing: 0) {
                    // Global navigation column
                    SidebarView(model: model)
                        .frame(width: 210)

                    Divider().overlay(YQColor.border)

                    // Device library column
                    DeviceLibraryView(model: model)
                        .frame(width: 300)

                    Divider().overlay(YQColor.border)

                    // Main content area (workspace + built-in inspector)
                    DetailRootView(model: model, columnVisibility: $columnVisibility)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(YQColor.canvas)
                .tint(LinkDockPalette.accent)
            } else {
                // Medium/Compact: Combined sidebar + detail
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    SidebarView(model: model)
                        .navigationSplitViewColumnWidth(min: 230, ideal: 276, max: 310)
                } detail: {
                    DetailRootView(model: model, columnVisibility: $columnVisibility)
                }
                .background(LinkDockPalette.window)
                .tint(LinkDockPalette.accent)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task {
                        await model.refreshDevices()
                        await model.discoverHostDevices()
                    }
                } label: {
                    Label("刷新设备", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                }
                .help("刷新设备")
                .disabled(model.isScanning || model.isDiscoveringHostDevices)

                if model.selectedHostPairedDevice == nil, model.connectionState.isActive {
                    Button(role: .destructive) {
                        model.stopMirror()
                    } label: {
                        Label("停止控制", systemImage: "stop.fill")
                            .labelStyle(.iconOnly)
                    }
                    .help("停止控制")
                } else if model.selectedHostPairedDevice == nil,
                          model.selectedManagedDevice != nil {
                    Button {
                        Task { await model.startMirror() }
                    } label: {
                        Label("开始控制", systemImage: "play.fill")
                            .labelStyle(.iconOnly)
                    }
                    .help("开始控制")
                    .disabled(!model.canStartMirror)
                }
            }

            ToolbarItem(placement: .secondaryAction) {
                SettingsLink {
                    Label("设置", systemImage: "gearshape")
                        .labelStyle(.iconOnly)
                }
                .help("设置")
            }
        }
    }
}

private struct DetailRootView: View {
    @Bindable var model: AppModel
    @Binding var columnVisibility: NavigationSplitViewVisibility

    var body: some View {
        switch model.selection {
        case .guide, .none:
            OnboardingView(model: model)
        case let .hostDevice(id):
            if let device = model.hostPairedDevices.first(where: { $0.id == id }) {
                HostControlWorkspaceView(
                    model: model,
                    pairedDevice: device,
                    columnVisibility: $columnVisibility
                )
            } else {
                ContentUnavailableView(
                    "设备记录不存在",
                    systemImage: "iphone.slash",
                    description: Text("请返回连接中心重新添加设备。")
                )
            }
        case let .device(id):
            if let device = model.managedDevices.first(where: { $0.id == id }) {
                DeviceDetailView(model: model, device: device)
            } else {
                ContentUnavailableView(
                    "设备记录不存在",
                    systemImage: "iphone.slash",
                    description: Text("请返回连接中心重新添加设备。")
                )
            }
        case .diagnostics:
            DiagnosticsView(model: model)
        }
    }
}
