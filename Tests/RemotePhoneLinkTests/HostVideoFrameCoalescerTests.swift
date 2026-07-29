import Foundation
import Testing
@testable import RemotePhoneLink

@MainActor
private final class FrameDeliveryRecorder {
    var presentationTimes: [Int64] = []
}

@Suite("Host 视频帧背压")
struct HostVideoFrameCoalescerTests {
    @Test("主线程尚未消费时只保留最新一帧")
    @MainActor
    func keepsNewestFrameInBurst() async {
        let coalescer = HostVideoFrameCoalescer()
        let recorder = FrameDeliveryRecorder()

        coalescer.submit(frame(1)) { delivered in
            recorder.presentationTimes.append(delivered.frame.ptsUs)
        }
        coalescer.submit(frame(2)) { delivered in
            recorder.presentationTimes.append(delivered.frame.ptsUs)
        }
        coalescer.submit(frame(3)) { delivered in
            recorder.presentationTimes.append(delivered.frame.ptsUs)
        }

        for _ in 0..<4 { await Task.yield() }
        #expect(recorder.presentationTimes == [3])
    }

    @Test("停止后不能再交付旧会话残留帧")
    @MainActor
    func discardsPendingFrameAfterStop() async {
        let coalescer = HostVideoFrameCoalescer()
        let recorder = FrameDeliveryRecorder()

        coalescer.submit(frame(9)) { delivered in
            recorder.presentationTimes.append(delivered.frame.ptsUs)
        }
        coalescer.stop()

        for _ in 0..<3 { await Task.yield() }
        #expect(recorder.presentationTimes.isEmpty)
    }

    private func frame(_ ptsUs: Int64) -> HostDecodedVideoFrame {
        HostDecodedVideoFrame(
            frame: HostVideoFrame(
                type: "videoFrame",
                ptsUs: ptsUs,
                key: false,
                config: false,
                data: "",
                commands: nil,
                gestures: nil,
                screenLocked: nil
            ),
            encodedData: Data([UInt8(ptsUs)])
        )
    }
}
