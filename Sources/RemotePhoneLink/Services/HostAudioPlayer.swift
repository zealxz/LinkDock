@preconcurrency import AVFoundation
import Foundation

/// Plays the Host's AAC-LC audio stream through AVAudioEngine.
///
/// Frames are decoded with AVAudioConverter (hardware-backed AAC) and
/// scheduled back-to-back on a player node; the engine's own queue provides
/// jitter absorption. The stream parameters are protocol constants
/// (48 kHz stereo AAC-LC), so the AudioSpecificConfig frame only signals
/// that the pipeline is live. Every failure path disables audio quietly —
/// sound is an enhancement and must never disturb the video session.
private final class AudioConverterInputState: @unchecked Sendable {
    var consumed = false
}

final class HostAudioPlayer: @unchecked Sendable {
    private let lock = NSLock()
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var converter: AVAudioConverter?
    private var compressedFormat: AVAudioFormat?
    private let outputFormat = AVAudioFormat(
        standardFormatWithSampleRate: Double(HostBinaryAudioProtocol.sampleRate),
        channels: 2
    )
    private var engineStarted = false
    private var disabled = false
    /// Buffers scheduled but not yet consumed by the player node. Bounded so
    /// a network burst adds at most ~250 ms of latency instead of drifting
    /// ever further behind live audio.
    private var pendingBuffers = 0
    private static let maximumPendingBuffers = 12

    /// Decodes and schedules one frame. Safe to call from the receive thread.
    func handleFrame(_ frame: HostBinaryAudioFrame) {
        lock.lock()
        defer { lock.unlock() }
        guard !disabled else { return }
        if frame.config {
            // Parameters are fixed by the protocol; the config frame just
            // marks stream start. (Re)build the decoder for a fresh session.
            prepareLocked()
            return
        }
        guard frame.audioData.count > 0, frame.audioData.count <= 8_192 else { return }
        if converter == nil {
            prepareLocked()
        }
        guard let converter, let compressedFormat, let outputFormat else {
            disabled = true
            return
        }

        let packet = AVAudioCompressedBuffer(
            format: compressedFormat,
            packetCapacity: 1,
            maximumPacketSize: frame.audioData.count
        )
        frame.audioData.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            packet.data.copyMemory(from: base, byteCount: frame.audioData.count)
        }
        packet.byteLength = UInt32(frame.audioData.count)
        packet.packetCount = 1
        packet.packetDescriptions?.pointee = AudioStreamPacketDescription(
            mStartOffset: 0,
            mVariableFramesInPacket: 0,
            mDataByteSize: UInt32(frame.audioData.count)
        )

        guard let pcm = AVAudioPCMBuffer(
            pcmFormat: outputFormat,
            frameCapacity: 2_048
        ) else { return }
        var conversionError: NSError?
        let inputState = AudioConverterInputState()
        let status = converter.convert(to: pcm, error: &conversionError) { _, outStatus in
            if inputState.consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            inputState.consumed = true
            outStatus.pointee = .haveData
            return packet
        }
        guard status != .error, conversionError == nil, pcm.frameLength > 0 else {
            // One bad frame is dropped; a broken decoder gets rebuilt on the
            // next config frame instead of spamming errors.
            return
        }

        if !engineStarted {
            do {
                try engine.start()
                playerNode.play()
                engineStarted = true
            } catch {
                disabled = true
                return
            }
        }
        // Drop the frame when the queue is full: a short silence keeps the
        // stream near-live, whereas unbounded queueing grows latency forever.
        guard pendingBuffers < Self.maximumPendingBuffers else { return }
        pendingBuffers += 1
        playerNode.scheduleBuffer(pcm) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.pendingBuffers -= 1
            self.lock.unlock()
        }
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        disabled = true
        if engineStarted {
            playerNode.stop()
            engine.stop()
            engineStarted = false
        }
    }

    private func prepareLocked() {
        guard converter == nil else { return }
        var description = AudioStreamBasicDescription(
            mSampleRate: Float64(HostBinaryAudioProtocol.sampleRate),
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 1_024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(HostBinaryAudioProtocol.channelCount),
            mBitsPerChannel: 0,
            mReserved: 0
        )
        guard let aacFormat = AVAudioFormat(streamDescription: &description),
              let outputFormat,
              let aacConverter = AVAudioConverter(from: aacFormat, to: outputFormat)
        else {
            disabled = true
            return
        }
        compressedFormat = aacFormat
        converter = aacConverter
        if engine.attachedNodes.contains(playerNode) == false {
            engine.attach(playerNode)
            engine.connect(playerNode, to: engine.mainMixerNode, format: outputFormat)
        }
    }
}
