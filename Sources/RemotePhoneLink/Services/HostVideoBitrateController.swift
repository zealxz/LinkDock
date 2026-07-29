import Foundation

/// A bitrate adjustment decision produced by `HostVideoBitrateController`.
enum HostBitrateDecision: Equatable, Sendable {
    case none
    case adjust(bitsPerSecond: Int)
}

/// AIMD (additive-increase / multiplicative-decrease) bitrate governor for
/// the encrypted video channel.
///
/// Congestion signal: the *transit-delay gradient*. Every frame carries the
/// phone encoder's PTS; on a healthy link `arrivalTime - PTS` stays near the
/// session's observed floor. When Wi-Fi degrades, TCP buffering makes that
/// offset grow by hundreds of milliseconds well before frames are actually
/// lost. Using the per-period *minimum* offset filters render jitter, and a
/// static screen (no frames) simply produces no decision — unlike a
/// frame-rate signal, which would misread idle screens as congestion.
///
/// The two clocks never need to agree: only the change of the offset
/// relative to the session baseline matters, and a slow baseline leak
/// absorbs clock drift.
final class HostVideoBitrateController: @unchecked Sendable {
    struct Policy {
        static let initialBitrate = 4_000_000
        static let minimumBitrate = 800_000
        static let maximumBitrate = 8_000_000
        /// Delay growth (seconds) over the baseline that indicates congestion.
        static let congestionGradient: TimeInterval = 0.35
        /// Delay growth below this is considered a healthy link.
        static let healthyGradient: TimeInterval = 0.10
        static let decreaseFactor = 0.6
        static let increaseStep = 500_000
        /// Minimum spacing between consecutive decreases / increases.
        static let decreaseCooldown: TimeInterval = 4
        static let increaseCooldown: TimeInterval = 6
        /// Per-evaluation upward baseline leak so clock drift between the
        /// phone and the Mac cannot masquerade as permanent congestion.
        static let baselineLeak: TimeInterval = 0.01
    }

    private let lock = NSLock()
    private var referenceArrival: Date?
    private var referencePtsUs: Int64 = 0
    private var periodMinimumOffset: TimeInterval?
    private var baselineOffset: TimeInterval?
    private var lastChangeAt: Date?
    private(set) var currentBitrate = Policy.initialBitrate

    /// Records one arrived video frame. Safe to call from the receive thread.
    func recordFrame(ptsUs: Int64, now: Date = .now) {
        lock.withLock {
            guard let referenceArrival else {
                self.referenceArrival = now
                referencePtsUs = ptsUs
                return
            }
            let mediaElapsed = TimeInterval(ptsUs - referencePtsUs) / 1_000_000
            let offset = now.timeIntervalSince(referenceArrival) - mediaElapsed
            if let current = periodMinimumOffset {
                periodMinimumOffset = min(current, offset)
            } else {
                periodMinimumOffset = offset
            }
        }
    }

    /// Evaluates one control period. Call at a fixed low frequency (about
    /// every 2 seconds); returns at most one bitrate adjustment.
    func evaluate(now: Date = .now) -> HostBitrateDecision {
        lock.withLock {
            guard let periodMinimum = periodMinimumOffset else { return .none }
            periodMinimumOffset = nil

            guard let baseline = baselineOffset else {
                // First observed period only establishes the baseline.
                baselineOffset = periodMinimum
                return .none
            }
            baselineOffset = min(baseline, periodMinimum) + Policy.baselineLeak
            let gradient = periodMinimum - baseline

            if gradient > Policy.congestionGradient,
               currentBitrate > Policy.minimumBitrate,
               cooldownSatisfied(now: now, interval: Policy.decreaseCooldown) {
                currentBitrate = max(
                    Policy.minimumBitrate,
                    Int(Double(currentBitrate) * Policy.decreaseFactor)
                )
                lastChangeAt = now
                return .adjust(bitsPerSecond: currentBitrate)
            }

            if gradient < Policy.healthyGradient,
               currentBitrate < Policy.maximumBitrate,
               cooldownSatisfied(now: now, interval: Policy.increaseCooldown) {
                currentBitrate = min(
                    Policy.maximumBitrate,
                    currentBitrate + Policy.increaseStep
                )
                lastChangeAt = now
                return .adjust(bitsPerSecond: currentBitrate)
            }
            return .none
        }
    }

    private func cooldownSatisfied(now: Date, interval: TimeInterval) -> Bool {
        guard let lastChangeAt else { return true }
        return now.timeIntervalSince(lastChangeAt) >= interval
    }
}
