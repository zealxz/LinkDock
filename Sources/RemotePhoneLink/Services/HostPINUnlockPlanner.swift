import Foundation

struct HostNormalizedTouchPoint: Equatable, Sendable {
    let x: Double
    let y: Double
}

/// Plans owner-authorized PIN entry using the already authenticated Host
/// gesture channel. The PIN itself is never persisted, logged, or encoded as
/// one network field: the caller sends only the corresponding keypad taps.
enum HostPINUnlockPlanner {
    static let revealSwipeStart = HostNormalizedTouchPoint(x: 0.5, y: 0.84)
    static let revealSwipeEnd = HostNormalizedTouchPoint(x: 0.5, y: 0.22)
    static let confirmationPoint = HostNormalizedTouchPoint(x: 0.79, y: 0.835)

    private static let digitPoints: [Character: HostNormalizedTouchPoint] = [
        "1": HostNormalizedTouchPoint(x: 0.255, y: 0.565),
        "2": HostNormalizedTouchPoint(x: 0.500, y: 0.565),
        "3": HostNormalizedTouchPoint(x: 0.745, y: 0.565),
        "4": HostNormalizedTouchPoint(x: 0.255, y: 0.655),
        "5": HostNormalizedTouchPoint(x: 0.500, y: 0.655),
        "6": HostNormalizedTouchPoint(x: 0.745, y: 0.655),
        "7": HostNormalizedTouchPoint(x: 0.255, y: 0.745),
        "8": HostNormalizedTouchPoint(x: 0.500, y: 0.745),
        "9": HostNormalizedTouchPoint(x: 0.745, y: 0.745),
        "0": HostNormalizedTouchPoint(x: 0.500, y: 0.835),
    ]

    static func canUnlock(
        hasActiveSession: Bool,
        commandsEnabled: Bool,
        gesturesEnabled: Bool,
        screenLocked: Bool
    ) -> Bool {
        hasActiveSession && commandsEnabled && gesturesEnabled && screenLocked
    }

    static func tapPoints(for pin: String) -> [HostNormalizedTouchPoint]? {
        guard (PINInputEncoder.minimumLength...PINInputEncoder.maximumLength)
            .contains(pin.count)
        else { return nil }

        var points: [HostNormalizedTouchPoint] = []
        points.reserveCapacity(pin.count)
        for character in pin {
            guard let point = digitPoints[character] else { return nil }
            points.append(point)
        }
        return points
    }
}
