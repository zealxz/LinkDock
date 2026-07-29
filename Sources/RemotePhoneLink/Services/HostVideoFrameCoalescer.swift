import Foundation

/// Delivers at most one decoded video frame to the main actor at a time.
///
/// The encrypted channel can receive 30 FPS while AppKit is temporarily busy
/// resizing, exposing, or handling a pointer gesture. Scheduling one main
/// actor task for every encoded frame creates a growing UI backlog: the
/// owner sees stale video and SwiftUI repeatedly rebuilds the interaction
/// surface. Keep only the newest frame while one delivery is pending so the
/// next rendered image always catches up instead of replaying old frames.
///
/// Performance note: the caller is expected to perform CPU-intensive work
/// (Base64 decoding, Annex-B conversion) on the receiving thread *before*
/// submitting to the coalescer. The `encodedData` field should already
/// contain the ready-to-enqueue H.264 access unit so the MainActor delivery
/// only needs to create and submit a CMSampleBuffer.
struct HostDecodedVideoFrame: Sendable {
    let frame: HostVideoFrame
    /// H.264 access unit data already decoded from base64 and converted to
    /// length-prefixed format on the receiving thread. The MainActor handler
    /// can feed this directly to the renderer without further CPU work.
    let encodedData: Data
}

final class HostVideoFrameCoalescer: @unchecked Sendable {
    typealias Delivery = @MainActor @Sendable (HostDecodedVideoFrame) -> Void

    private let lock = NSLock()
    /// Frames the decoder cannot survive losing (SPS/PPS config and IDR
    /// keyframes), delivered in arrival order before any coalesced delta.
    /// Dropping one of these leaves the renderer decoding deltas against a
    /// missing reference until the next keyframe — seconds of corruption.
    private var pendingCritical: [HostDecodedVideoFrame] = []
    private var latest: HostDecodedVideoFrame?
    private var deliveryScheduled = false
    private var stopped = false

    func stop() {
        lock.withLock {
            pendingCritical.removeAll()
            latest = nil
            stopped = true
        }
    }

    func submit(_ candidate: HostDecodedVideoFrame, deliver: @escaping Delivery) {
        let shouldSchedule = lock.withLock { () -> Bool in
            guard !stopped else { return false }
            if candidate.frame.config || candidate.frame.key {
                // A fresh IDR fully refreshes the picture, so any older
                // queued keyframe (and pending delta) is now redundant;
                // config frames are kept because SPS/PPS must reach the
                // decoder in order.
                if candidate.frame.key && !candidate.frame.config {
                    pendingCritical.removeAll { !$0.frame.config }
                    latest = nil
                }
                pendingCritical.append(candidate)
            } else {
                // Delta frames are safe to coalesce: the newest one always
                // supersedes the previous one for display purposes.
                latest = candidate
            }
            guard !deliveryScheduled else { return false }
            deliveryScheduled = true
            return true
        }
        guard shouldSchedule else { return }
        scheduleOne(deliver: deliver)
    }

    private func scheduleOne(deliver: @escaping Delivery) {
        Task { @MainActor [weak self] in
            guard let self, let candidate = self.takeLatest() else { return }
            deliver(candidate)
            if self.shouldContinueDelivering() {
                // Re-enqueue instead of draining in a tight main-actor loop.
                // This gives pointer and window events a turn between frames.
                self.scheduleOne(deliver: deliver)
            }
        }
    }

    private func takeLatest() -> HostDecodedVideoFrame? {
        lock.withLock {
            guard !stopped else {
                deliveryScheduled = false
                return nil
            }
            if !pendingCritical.isEmpty {
                return pendingCritical.removeFirst()
            }
            guard let latest else {
                deliveryScheduled = false
                return nil
            }
            self.latest = nil
            return latest
        }
    }

    private func shouldContinueDelivering() -> Bool {
        lock.withLock {
            guard !stopped else {
                deliveryScheduled = false
                return false
            }
            guard !pendingCritical.isEmpty || latest != nil else {
                deliveryScheduled = false
                return false
            }
            return true
        }
    }
}
