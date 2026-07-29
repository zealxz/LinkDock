import Foundation

// Minimal protocol DTOs used only by the standalone swiftc self-test target.
// The app target gets the real definitions from HostVideoSession.swift.
struct HostVideoFormat {
    let type: String
    let width: Int
    let height: Int
    let csd0: String
    let csd1: String
}

struct HostVideoFrame: Sendable {
    let type: String
    let ptsUs: Int64
    let key: Bool
    let config: Bool
    let data: String
    let commands: Bool?
    let gestures: Bool?
    let screenLocked: Bool?
}
