import AppKit
import Darwin
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var activationSignalSource: DispatchSourceSignal?
    private var terminationSignalSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureLocalLauncherSignals()
        NSApp.setActivationPolicy(.regular)
        // Restore the user's appearance choice before any window is shown so
        // there is no light/dark flash at startup.
        AppearanceMode.applyCurrent()
        if let appIcon = LinkDockBrand.appIcon {
            NSApp.applicationIconImage = appIcon
        }
        Self.bringMainWindowForward()
    }

    func applicationWillTerminate(_ notification: Notification) {
        RuntimeCleanup.shared.terminateAll()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func configureLocalLauncherSignals() {
        // The unsigned local launcher uses Terminal as its Finder-approved
        // entry point. Once the native window is up, closing that transient
        // Terminal window must not terminate the actual Mac app.
        Darwin.signal(SIGHUP, SIG_IGN)

        Darwin.signal(SIGUSR1, SIG_IGN)
        let activationSource = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        activationSource.setEventHandler {
            Task { @MainActor in
                AppDelegate.bringMainWindowForward()
            }
        }
        activationSource.resume()
        activationSignalSource = activationSource

        Darwin.signal(SIGTERM, SIG_IGN)
        let terminationSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        terminationSource.setEventHandler {
            Task { @MainActor in
                RuntimeCleanup.shared.terminateAll()
                NSApp.terminate(nil)
            }
        }
        terminationSource.resume()
        terminationSignalSource = terminationSource
    }

    @MainActor
    private static func bringMainWindowForward() {
        NSApp.activate(ignoringOtherApps: true)
        if MainWindowRegistry.shared.show() { return }
        NSApp.windows
            .filter { $0.canBecomeKey }
            .forEach { $0.makeKeyAndOrderFront(nil) }
    }
}

@main
struct RemotePhoneLinkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(PreferenceKeys.appearanceMode) private var appearanceModeRawValue
        = AppearanceMode.system.rawValue

    private var appearanceMode: AppearanceMode {
        AppearanceMode(rawValue: appearanceModeRawValue) ?? .system
    }

    var body: some Scene {
        WindowGroup(LinkDockBrand.name, id: "main") {
            ContentView(model: model)
                .background(MainWindowRegistrationView().frame(width: 0, height: 0))
                .task { await model.start() }
                .onChange(of: scenePhase) { _, newValue in
                    if newValue == .active { model.reloadPreferences() }
                }
                .onChange(of: appearanceModeRawValue) { _, _ in
                    appearanceMode.applyToApplication()
                }
                .frame(minWidth: 1_180, minHeight: 760)
        }
        .defaultSize(width: 1_500, height: 940)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandMenu("设备") {
                Button("刷新设备") {
                    Task { await model.refreshDevices() }
                }
                .keyboardShortcut("r", modifiers: [.command])

                if let host = model.selectedAuthenticatedHostDevice {
                    Divider()

                    Button("唤醒手机") {
                        Task { await model.performHostAction(.wake, on: host.id) }
                    }
                    .disabled(!model.canPerformHostAction(.wake, on: host.id))

                    Button("返回") {
                        Task { await model.performHostAction(.back, on: host.id) }
                    }
                    .keyboardShortcut("[", modifiers: [.command])
                    .disabled(!model.canPerformHostAction(.back, on: host.id))

                    Button("主页") {
                        Task { await model.performHostAction(.home, on: host.id) }
                    }
                    .keyboardShortcut("1", modifiers: [.command, .shift])
                    .disabled(!model.canPerformHostAction(.home, on: host.id))

                    Button("左滑") {
                        Task { await model.performHostAction(.swipeLeft, on: host.id) }
                    }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                    .disabled(!model.canPerformHostAction(.swipeLeft, on: host.id))

                    Button("右滑") {
                        Task { await model.performHostAction(.swipeRight, on: host.id) }
                    }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                    .disabled(!model.canPerformHostAction(.swipeRight, on: host.id))

                    Button("上滑") {
                        Task { await model.performHostAction(.swipeUp, on: host.id) }
                    }
                    .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                    .disabled(!model.canPerformHostAction(.swipeUp, on: host.id))

                    Button("下滑") {
                        Task { await model.performHostAction(.swipeDown, on: host.id) }
                    }
                    .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                    .disabled(!model.canPerformHostAction(.swipeDown, on: host.id))
                } else {
                    Button("重新连接设备") {
                        Task { await model.reconnectLastWiFi() }
                    }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.selectedManagedDevice == nil || model.connectionState.isActive)

                    Button(model.connectionState.isActive ? "停止投屏" : "开始投屏") {
                        if model.connectionState.isActive {
                            model.stopMirror()
                        } else {
                            Task { await model.startMirror() }
                        }
                    }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(model.selectedDevice == nil)

                    Divider()

                    Button("唤醒手机") {
                        Task { await model.perform(.wake) }
                    }
                    .disabled(model.selectedDevice == nil)

                    Button("返回") {
                        Task { await model.perform(.back) }
                    }
                    .keyboardShortcut("[", modifiers: [.command])
                    .disabled(model.selectedDevice == nil)

                    Button("主页") {
                        Task { await model.perform(.home) }
                    }
                    .keyboardShortcut("1", modifiers: [.command, .shift])
                    .disabled(model.selectedDevice == nil)
                }
            }
        }

        MenuBarExtra {
            MenuBarControlView(model: model)
        } label: {
            Label(
                LinkDockBrand.name,
                systemImage: hasReadyConnection
                    ? "iphone.radiowaves.left.and.right"
                    : "iphone"
            )
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(model: model)
        }
    }

    private var hasReadyConnection: Bool {
        model.connectionState == .connected
            || model.authenticatedHostDevices.contains {
                $0.screenSharingEnabled && $0.commandsEnabled
            }
    }
}
