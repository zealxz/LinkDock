import AVFoundation
import AppKit
import CoreMedia
import Foundation
import Observation

enum H264RendererError: LocalizedError {
    case invalidParameterSets
    case formatCreationFailed(OSStatus)
    case invalidAccessUnit
    case blockBufferCreationFailed(OSStatus)
    case sampleBufferCreationFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidParameterSets: "手机没有提供有效的 H.264 SPS/PPS"
        case let .formatCreationFailed(status): "无法创建 H.264 格式（\(status)）"
        case .invalidAccessUnit: "手机返回了无效的 H.264 视频帧"
        case let .blockBufferCreationFailed(status): "无法创建视频数据缓冲区（\(status)）"
        case let .sampleBufferCreationFailed(status): "无法创建视频帧（\(status)）"
        }
    }
}

@MainActor
@Observable
final class H264SampleBufferRenderer {
    var videoSize: CGSize = .zero
    var hasFirstFrame = false
    var failureMessage: String?

    /// Fires when the renderer needs the remote encoder to produce a fresh
    /// IDR frame (e.g. after a decode error or prolonged delta-frame loss).
    var onKeyFrameNeeded: (() -> Void)?

    @ObservationIgnored let displayLayer = AVSampleBufferDisplayLayer()
    @ObservationIgnored private var formatDescription: CMVideoFormatDescription?
    @ObservationIgnored private var configuredFormat: H264FormatSignature?
    @ObservationIgnored private var consecutiveNonKeyDrops = 0
    // nonisolated(unsafe): only written once in init and read in deinit,
    // when no other reference can race with it.
    @ObservationIgnored nonisolated(unsafe) private var decodeFailureObserver: (any NSObjectProtocol)?
    /// Maximum delta frames to drop before requesting a fresh IDR.
    @ObservationIgnored private static let maxNonKeyDropsBeforeIDRRequest = 60

    init() {
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = NSColor.black.cgColor
        // Observe decode failures so we can flush and request a key frame
        // rather than leaving the layer in a permanently failed state.
        decodeFailureObserver = NotificationCenter.default.addObserver(
            forName: .AVSampleBufferDisplayLayerFailedToDecode,
            object: displayLayer,
            queue: .main
        ) { [weak self] _ in
            // Registered with `queue: .main`, so this closure always runs on
            // the main thread; assumeIsolated makes that visible to the
            // compiler instead of leaving an actor-isolation warning.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.handleDecodeFailure()
            }
        }
    }

    deinit {
        // Block-based observers are not removed automatically; without this
        // every renderer rebuild would leak an observer token.
        if let decodeFailureObserver {
            NotificationCenter.default.removeObserver(decodeFailureObserver)
        }
    }

    func configure(_ format: HostVideoFormat) {
        do {
            let signature = H264FormatSignature(format: format)
            // Android encoders commonly resend SPS/PPS immediately before an
            // IDR frame. Rebuilding the display layer for an identical format
            // removes the current image and produces a visible black flash
            // every GOP. The decoder already has these parameter sets, so a
            // byte-for-byte duplicate is deliberately a no-op.
            if configuredFormat == signature, formatDescription != nil {
                return
            }
            guard let first = Data(base64URLString: format.csd0),
                  let second = Data(base64URLString: format.csd1),
                  let parameterSets = H264Bitstream.parameterSets(
                    first: first,
                    second: second
                  )
            else { throw H264RendererError.invalidParameterSets }

            var description: CMFormatDescription?
            let status = parameterSets.sps.withUnsafeBytes { spsBuffer in
                parameterSets.pps.withUnsafeBytes { ppsBuffer in
                    guard let sps = spsBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                          let pps = ppsBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self)
                    else { return kCMFormatDescriptionError_InvalidParameter }
                    let pointers = [UnsafePointer(sps), UnsafePointer(pps)]
                    let sizes = [parameterSets.sps.count, parameterSets.pps.count]
                    return pointers.withUnsafeBufferPointer { pointerBuffer in
                        sizes.withUnsafeBufferPointer { sizeBuffer in
                            CMVideoFormatDescriptionCreateFromH264ParameterSets(
                                allocator: kCFAllocatorDefault,
                                parameterSetCount: 2,
                                parameterSetPointers: pointerBuffer.baseAddress!,
                                parameterSetSizes: sizeBuffer.baseAddress!,
                                nalUnitHeaderLength: 4,
                                formatDescriptionOut: &description
                            )
                        }
                    }
                }
            }
            guard status == noErr, let videoDescription = description else {
                throw H264RendererError.formatCreationFailed(status)
            }

            // `flush()` releases queued old-format samples while preserving a
            // decoded image until the first sample of the new format arrives.
            // This is the only format-transition path; initial setup and reset
            // still intentionally have no image.
            displayLayer.flush()
            formatDescription = videoDescription
            configuredFormat = signature
            let size = CGSize(width: format.width, height: format.height)
            if videoSize != size {
                videoSize = size
            }
            clearFailureIfNeeded()
        } catch {
            present(error)
        }
    }

    /// Returns whether the frame was valid for the current decoder. A caller
    /// can use this as a health signal without treating temporary display-layer
    /// back pressure as a failed video connection.
    @discardableResult
    func enqueue(_ frame: HostVideoFrame, encodedData: Data) -> Bool {
        guard !frame.config, let formatDescription else { return false }
        do {
            let sampleData = try H264Bitstream.lengthPrefixedAccessUnit(encodedData)
            var blockBuffer: CMBlockBuffer?
            var status = CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: sampleData.count,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: sampleData.count,
                flags: 0,
                blockBufferOut: &blockBuffer
            )
            guard status == kCMBlockBufferNoErr, let blockBuffer else {
                throw H264RendererError.blockBufferCreationFailed(status)
            }
            status = sampleData.withUnsafeBytes { bytes in
                CMBlockBufferReplaceDataBytes(
                    with: bytes.baseAddress!,
                    blockBuffer: blockBuffer,
                    offsetIntoDestination: 0,
                    dataLength: sampleData.count
                )
            }
            guard status == kCMBlockBufferNoErr else {
                throw H264RendererError.blockBufferCreationFailed(status)
            }

            var timing = CMSampleTimingInfo(
                duration: .invalid,
                presentationTimeStamp: CMTime(value: frame.ptsUs, timescale: 1_000_000),
                decodeTimeStamp: .invalid
            )
            var sampleSize = sampleData.count
            var sampleBuffer: CMSampleBuffer?
            status = CMSampleBufferCreateReady(
                allocator: kCFAllocatorDefault,
                dataBuffer: blockBuffer,
                formatDescription: formatDescription,
                sampleCount: 1,
                sampleTimingEntryCount: 1,
                sampleTimingArray: &timing,
                sampleSizeEntryCount: 1,
                sampleSizeArray: &sampleSize,
                sampleBufferOut: &sampleBuffer
            )
            guard status == noErr, let sampleBuffer else {
                throw H264RendererError.sampleBufferCreationFailed(status)
            }
            markForImmediateDisplay(sampleBuffer)

            if displayLayer.status == .failed {
                displayLayer.flush()
            }
            // A display layer can briefly become back-pressured during an
            // expose/resize event. Dropping a delta frame is preferable to
            // queueing stale video and making input feel detached from what
            // the owner sees. The next H.264 IDR frame re-synchronizes it.
            guard displayLayer.isReadyForMoreMediaData else {
                if !frame.key {
                    consecutiveNonKeyDrops += 1
                    if consecutiveNonKeyDrops >= Self.maxNonKeyDropsBeforeIDRRequest {
                        consecutiveNonKeyDrops = 0
                        onKeyFrameNeeded?()
                    }
                }
                return true
            }
            displayLayer.enqueue(sampleBuffer)
            consecutiveNonKeyDrops = 0
            // These properties are observed by the SwiftUI workspace. Do not
            // write the same values for every 30 FPS frame: redundant
            // observation invalidations can rebuild the video/gesture stack
            // while the owner is trying to click it.
            if !hasFirstFrame {
                hasFirstFrame = true
            }
            clearFailureIfNeeded()
            return true
        } catch {
            present(error)
            return false
        }
    }

    func reset() {
        displayLayer.flushAndRemoveImage()
        formatDescription = nil
        configuredFormat = nil
        videoSize = .zero
        hasFirstFrame = false
        consecutiveNonKeyDrops = 0
    }

    /// Starts a replacement socket without blanking the most recently decoded
    /// image. This is used only for automatic health recovery: clearing the
    /// layer here turns a brief Wi-Fi stall into the black flash the owner is
    /// trying to avoid. `flush()` drops old queued samples while retaining the
    /// last presentable image until the new stream catches up.
    func prepareForReconnect() {
        displayLayer.flush()
        consecutiveNonKeyDrops = 0
        clearFailureIfNeeded()
    }

    /// Called when AVSampleBufferDisplayLayer reports a decode error.
    /// Flush stale data and ask for a fresh IDR from the remote encoder.
    private func handleDecodeFailure() {
        displayLayer.flush()
        consecutiveNonKeyDrops = 0
        onKeyFrameNeeded?()
    }

    private func markForImmediateDisplay(_ sampleBuffer: CMSampleBuffer) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer,
            createIfNecessary: true
        ), CFArrayGetCount(attachments) > 0 else { return }
        let rawDictionary = CFArrayGetValueAtIndex(attachments, 0)
        let dictionary = unsafeBitCast(rawDictionary, to: CFMutableDictionary.self)
        CFDictionarySetValue(
            dictionary,
            Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
            Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
        )
    }

    private func clearFailureIfNeeded() {
        if failureMessage != nil {
            failureMessage = nil
        }
    }

    private func present(_ error: Error) {
        let message = error.localizedDescription
        if failureMessage != message {
            failureMessage = message
        }
    }
}

struct H264FormatSignature: Hashable, Sendable {
    let width: Int
    let height: Int
    let csd0: String
    let csd1: String

    init(format: HostVideoFormat) {
        width = format.width
        height = format.height
        csd0 = format.csd0
        csd1 = format.csd1
    }
}

enum H264Bitstream {
    static func parameterSets(first: Data, second: Data) -> (sps: Data, pps: Data)? {
        if first.first == 1, let sets = avcCParameterSets(first) {
            return sets
        }
        let units = annexBNALUnits(first) + annexBNALUnits(second)
        let rawUnits = units.isEmpty ? [first, second].filter { !$0.isEmpty } : units
        guard let sps = rawUnits.first(where: { nalType($0) == 7 }),
              let pps = rawUnits.first(where: { nalType($0) == 8 })
        else { return nil }
        return (sps, pps)
    }

    static func lengthPrefixedAccessUnit(_ data: Data) throws -> Data {
        let units = annexBNALUnits(data)
        if !units.isEmpty {
            var output = Data()
            for unit in units where !unit.isEmpty {
                guard unit.count <= Int(UInt32.max) else {
                    throw H264RendererError.invalidAccessUnit
                }
                var length = UInt32(unit.count).bigEndian
                withUnsafeBytes(of: &length) { output.append(contentsOf: $0) }
                output.append(unit)
            }
            return output
        }
        if isValidLengthPrefixed(data) { return data }
        guard !data.isEmpty, data.count <= Int(UInt32.max) else {
            throw H264RendererError.invalidAccessUnit
        }
        var output = Data()
        var length = UInt32(data.count).bigEndian
        withUnsafeBytes(of: &length) { output.append(contentsOf: $0) }
        output.append(data)
        return output
    }

    private static func annexBNALUnits(_ data: Data) -> [Data] {
        guard data.count >= 4 else { return [] }
        let bytes = [UInt8](data)
        var starts: [(index: Int, length: Int)] = []
        var index = 0
        while index + 3 < bytes.count {
            if bytes[index] == 0, bytes[index + 1] == 0 {
                if bytes[index + 2] == 1 {
                    starts.append((index, 3))
                    index += 3
                    continue
                }
                if bytes[index + 2] == 0, bytes[index + 3] == 1 {
                    starts.append((index, 4))
                    index += 4
                    continue
                }
            }
            index += 1
        }
        guard !starts.isEmpty else { return [] }
        return starts.enumerated().compactMap { position, start in
            let contentStart = start.index + start.length
            let contentEnd = position + 1 < starts.count
                ? starts[position + 1].index
                : bytes.count
            guard contentStart < contentEnd else { return nil }
            return Data(bytes[contentStart..<contentEnd])
        }
    }

    private static func avcCParameterSets(_ data: Data) -> (sps: Data, pps: Data)? {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { return nil }
        var index = 6
        let spsCount = Int(bytes[5] & 0x1F)
        var sps: Data?
        for _ in 0..<spsCount {
            guard index + 2 <= bytes.count else { return nil }
            let length = Int(bytes[index]) << 8 | Int(bytes[index + 1])
            index += 2
            guard index + length <= bytes.count else { return nil }
            if sps == nil { sps = Data(bytes[index..<(index + length)]) }
            index += length
        }
        guard index < bytes.count else { return nil }
        let ppsCount = Int(bytes[index])
        index += 1
        var pps: Data?
        for _ in 0..<ppsCount {
            guard index + 2 <= bytes.count else { return nil }
            let length = Int(bytes[index]) << 8 | Int(bytes[index + 1])
            index += 2
            guard index + length <= bytes.count else { return nil }
            if pps == nil { pps = Data(bytes[index..<(index + length)]) }
            index += length
        }
        guard let sps, let pps else { return nil }
        return (sps, pps)
    }

    private static func isValidLengthPrefixed(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        var index = 0
        var unitCount = 0
        while index + 4 <= bytes.count {
            let length = Int(bytes[index]) << 24
                | Int(bytes[index + 1]) << 16
                | Int(bytes[index + 2]) << 8
                | Int(bytes[index + 3])
            index += 4
            guard length > 0, index + length <= bytes.count else { return false }
            index += length
            unitCount += 1
        }
        return unitCount > 0 && index == bytes.count
    }

    private static func nalType(_ data: Data) -> UInt8? {
        data.first.map { $0 & 0x1F }
    }
}
