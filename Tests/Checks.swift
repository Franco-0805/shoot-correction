import AVFoundation
import Foundation

@main
struct Checks {
    static func main() async throws {
        var pose = Pose(points: [.shoulder: CGPoint(x:0.25,y:0), .elbow: CGPoint(x:0.5,y:0.5), .wrist: CGPoint(x:0.75,y:0)], aspect: 2)
        precondition(abs(pose.elbow! - 90) < 0.001)
        precondition(pose.knee == nil)
        pose.points[.wrist] = pose.points[.elbow]
        precondition(pose.elbow == nil)
        let frames = [0.0, 0.131, 0.276, 0.522].map { Sample(seconds: $0, jpeg: Data(), right: pose, left: pose) }
        var clip = Clip(frames: frames)
        precondition(clip.milliseconds(from: .dip, to: .lift) == nil)
        precondition(clip.mark(.lift))
        clip.index = 1
        precondition(clip.mark(.dip))
        precondition(clip.milliseconds(from: .dip, to: .lift) == -131)
        precondition(!clip.mark(.release))
        clip.index = 3
        precondition(clip.mark(.release))
        precondition(!clip.mark(.lift))
        clip.index = 2
        precondition(clip.mark(.lift))
        precondition(clip.milliseconds(from: .dip, to: .lift) == 145)
        precondition(clip.milliseconds(from: .lift, to: .release) == 246)
        print("PASS · geometry, missing joints, marker order and signed offsets")

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await makeMovie(url)
        let imported = try await Video.analyze(url, view: .right) { _ in }
        precondition(imported.frames.count >= 18)
        precondition(imported.frames.allSatisfy { !$0.jpeg.isEmpty && $0.right.knee == nil && $0.left.elbow == nil })
        precondition(imported.current.right.aspect == 0.75)
        precondition(zip(imported.frames,imported.frames.dropFirst()).allSatisfy { $0.seconds < $1.seconds })
        print("PASS · rotated 1s MOV, \(imported.frames.count) samples, monotone timestamps, no angles on blank frames")
        do {
            _ = try await Video.analyze(url.deletingLastPathComponent().appendingPathComponent("ARC-nonexistent.mov"), view: .front) { _ in }
            fatalError("Missing movie accepted")
        } catch { print("PASS · missing movie rejected") }
    }

    static func makeMovie(_ url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.jpeg, AVVideoWidthKey: 320, AVVideoHeightKey: 240
        ])
        input.transform = CGAffineTransform(rotationAngle: .pi/2)
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ImportFailure.invalid }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<30 {
            for _ in 0..<500 where !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            guard input.isReadyForMoreMediaData, let pool = adapter.pixelBufferPool else { throw writer.error ?? ImportFailure.invalid }
            var raw: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &raw)
            guard let buffer = raw else { throw ImportFailure.invalid }
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer)!, Int32(i*4), CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adapter.append(buffer, withPresentationTime: CMTime(value: Int64(i), timescale: 30)) else { throw writer.error ?? ImportFailure.invalid }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }
}
