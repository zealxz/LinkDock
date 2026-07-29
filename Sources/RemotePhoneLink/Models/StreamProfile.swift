import Foundation

enum StreamProfile: String, CaseIterable, Codable, Identifiable, Sendable {
    case smooth
    case balanced
    case clear

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smooth: "流畅"
        case .balanced: "均衡"
        case .clear: "清晰"
        }
    }

    var maxSize: Int {
        switch self {
        case .smooth: 1024
        case .balanced: 1280
        case .clear: 1920
        }
    }

    var maxFPS: Int {
        switch self {
        case .smooth, .balanced: 30
        case .clear: 60
        }
    }

    var bitRate: String {
        switch self {
        case .smooth: "2M"
        case .balanced: "4M"
        case .clear: "8M"
        }
    }

    var summary: String { "最长边 \(maxSize) · \(maxFPS) FPS · \(bitRate)" }

    var fallback: StreamProfile? {
        switch self {
        case .clear: .balanced
        case .balanced: .smooth
        case .smooth: nil
        }
    }
}
