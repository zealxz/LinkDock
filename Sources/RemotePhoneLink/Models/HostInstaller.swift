import Foundation

/// The temporary, local-only download invitation shown as a QR code when the
/// user needs to install or update the Android companion. It deliberately
/// contains no device identity or pairing secret.
struct HostInstallerInvitation: Identifiable, Sendable {
    let id: UUID
    let url: URL
    let expiresAt: Date
    let packageSize: Int
}

enum HostInstallerState {
    case idle
    case preparing
    case ready(HostInstallerInvitation)
    case failed(message: String)
}
