import Foundation

/// Bounded recovery policy for the encrypted video channel.
///
/// The Host service and MediaProjection live in different Android services.
/// When Android stops MediaProjection (for example after a network handoff or
/// an OEM memory cleanup), the encrypted socket can remain open with its last
/// image still visible. Treat a lack of frames as a real health signal rather
/// than leaving the owner looking at a frozen screen indefinitely.
struct HostVideoRecoveryPolicy {
    static let firstFrameTimeout: TimeInterval = 6
    static let stalledFrameTimeout: TimeInterval = 4
    static let retryDelays: [TimeInterval] = [0.5, 1, 2, 4, 8]
    /// After a successful recovery, suppress further reconnect attempts for
    /// this many seconds to avoid oscillation during brief Wi-Fi handoffs.
    static let cooldownAfterRecovery: TimeInterval = 10
    /// If this many recoveries happen within `frequentRecoveryWindow`,
    /// the connection is considered unstable.
    static let frequentRecoveryThreshold = 3
    static let frequentRecoveryWindow: TimeInterval = 60
}

enum HostVideoRecoveryEvent: Equatable {
    case none
    case retry(attempt: Int, delay: TimeInterval)
    case exhausted
}

/// Thread-safe health state deliberately kept outside SwiftUI observation.
/// Video frames arrive up to 30 times per second; recording their arrival must
/// not invalidate the entire control workspace for every frame.
final class HostVideoHealthMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var isActive = false
    private var startedAt: Date?
    private var lastFrameAt: Date?
    private var lastHeartbeatAt: Date?
    private var retryCount = 0
    private var recoveryIssued = false
    private var isExhausted = false
    private var lastRecoveryAt: Date?
    private var recentRecoveryTimestamps: [Date] = []
    /// Becomes true when the connection is unstable (too many recoveries in
    /// a short window). The caller can use this to surface a user-facing hint.
    private(set) var isUnstable = false

    /// Starts timing a connection attempt. Manual reconnects reset the bounded
    /// retry budget; an automatic retry keeps its current budget.
    func beginSession(resetRetries: Bool, now: Date = .now) {
        lock.withLock {
            isActive = true
            startedAt = now
            lastFrameAt = nil
            recoveryIssued = false
            if resetRetries {
                retryCount = 0
                isExhausted = false
            }
        }
    }

    func recordFrame(now: Date = .now) {
        lock.withLock {
            guard isActive else { return }
            lastFrameAt = now
            // A running stream has recovered. A later independent stall gets
            // a fresh, bounded recovery budget instead of inheriting an old
            // transient Wi-Fi failure.
            retryCount = 0
            recoveryIssued = false
            isExhausted = false
        }
    }

    /// Records a heartbeat arrival from the Android Host. Heartbeats keep
    /// the health timer alive even when the screen is static (no video frames).
    func recordHeartbeat(now: Date = .now) {
        lock.withLock {
            guard isActive else { return }
            lastHeartbeatAt = now
            // Treat a heartbeat as proof of liveness, same as a frame.
            retryCount = 0
            recoveryIssued = false
            isExhausted = false
        }
    }

    func stop() {
        lock.withLock {
            isActive = false
            startedAt = nil
            lastFrameAt = nil
            lastHeartbeatAt = nil
            recoveryIssued = false
        }
    }

    /// Returns at most one recovery action per stalled attempt. Call this from
    /// a low-frequency watchdog; it is intentionally side-effectful so two
    /// concurrent ticks cannot launch duplicate reconnects.
    func nextRecovery(now: Date = .now) -> HostVideoRecoveryEvent {
        lock.withLock {
            guard isActive, !isExhausted, !recoveryIssued,
                  let startedAt
            else { return .none }

            // Honour cooldown after a successful recovery to avoid oscillation.
            if let lastRecoveryAt,
               now.timeIntervalSince(lastRecoveryAt) < HostVideoRecoveryPolicy.cooldownAfterRecovery {
                return .none
            }

            // Use the most recent liveness signal (frame or heartbeat).
            let latestSignal: Date? = [lastFrameAt, lastHeartbeatAt]
                .compactMap { $0 }
                .max()
            let reference = latestSignal ?? startedAt
            let timeout = latestSignal == nil
                ? HostVideoRecoveryPolicy.firstFrameTimeout
                : HostVideoRecoveryPolicy.stalledFrameTimeout
            guard now.timeIntervalSince(reference) >= timeout else {
                return .none
            }

            guard retryCount < HostVideoRecoveryPolicy.retryDelays.count else {
                isExhausted = true
                return .exhausted
            }

            retryCount += 1
            recoveryIssued = true
            lastRecoveryAt = now

            // Track frequent recoveries to detect unstable connections.
            recentRecoveryTimestamps.append(now)
            recentRecoveryTimestamps.removeAll {
                now.timeIntervalSince($0) > HostVideoRecoveryPolicy.frequentRecoveryWindow
            }
            if recentRecoveryTimestamps.count >= HostVideoRecoveryPolicy.frequentRecoveryThreshold {
                isUnstable = true
            }

            return .retry(
                attempt: retryCount,
                delay: HostVideoRecoveryPolicy.retryDelays[retryCount - 1]
            )
        }
    }
}
