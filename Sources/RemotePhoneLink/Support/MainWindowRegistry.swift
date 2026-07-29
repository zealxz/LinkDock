import AppKit
import SwiftUI

/// Keeps the management window reusable after its close button is pressed.
/// The local launcher can then reveal the same window via SIGUSR1 instead of
/// starting a second app process or losing the menu-bar session.
@MainActor
final class MainWindowRegistry {
    static let shared = MainWindowRegistry()

    private var mainWindow: NSWindow?

    private init() {}

    func register(_ window: NSWindow) {
        guard mainWindow !== window else { return }
        window.isReleasedWhenClosed = false
        mainWindow = window
    }

    @discardableResult
    func show() -> Bool {
        guard let mainWindow else { return false }
        mainWindow.makeKeyAndOrderFront(nil)
        return true
    }

    /// Uses the system's native full-screen transition rather than resizing
    /// the window manually. The control workspace pairs this with SwiftUI's
    /// detail-only split view so a portrait phone gets the maximum usable
    /// canvas without losing a clear, reversible exit action.
    func setFullScreen(_ isFullScreen: Bool) {
        guard let mainWindow else { return }
        let currentlyFullScreen = mainWindow.styleMask.contains(.fullScreen)
        guard currentlyFullScreen != isFullScreen else { return }
        mainWindow.toggleFullScreen(nil)
    }
}

struct MainWindowRegistrationView: NSViewRepresentable {
    func makeNSView(context: Context) -> RegistrationNSView {
        RegistrationNSView()
    }

    func updateNSView(_ nsView: RegistrationNSView, context: Context) {}
}

final class RegistrationNSView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        Task { @MainActor in
            MainWindowRegistry.shared.register(window)
        }
    }
}
