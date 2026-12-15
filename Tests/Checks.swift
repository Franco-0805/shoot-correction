import AVFoundation
import Foundation
import ImageIO

@main
struct Checks {
    static func main() async throws {
        #if ARC_TESTS
        if CommandLine.arguments.dropFirst().first == "--export-poses" {
            guard CommandLine.arguments.count == 4 else { exit(2) }
            let movie = URL(fileURLWithPath: CommandLine.arguments[2])
            let frames = try await Video.decode(movie, detect: true, network: nil) { _ in }
            guard frames.contains(where: { !$0.people.isEmpty }) else { throw ImportFailure.unreadable }
            let data = try JSONEncoder().encode(PoseReplay(movie: movie, frames: frames))
            try data.write(to: URL(fileURLWithPath: CommandLine.arguments[3]), options: .atomic)
            print("Exported raw Vision poses for", frames.count, "frames")
            return
        }
        #endif
        if CommandLine.arguments.dropFirst().first == "--angle-audit" {
            try await auditAngles(video:CommandLine.arguments.contains("--video"))
            return
        }
        if CommandLine.arguments.dropFirst().first == "--benchmark" {
            let args = CommandLine.arguments
            guard (3...4).contains(args.count) else {
                print("Usage: --benchmark labels.json [predictions.json]")
                exit(1)
            }
            let output = args.count == 4 ? URL(fileURLWithPath: args[3]) : nil
            do { try await Benchmark.run(URL(fileURLWithPath: args[2]), output: output) }
            catch { print("Benchmark failed:", error.localizedDescription); exit(1) }
            return
        }
        var audit = EventAudit()
        audit.score(actual: 200, expectedMS: 220)
        audit.score(actual: 420, expectedMS: 410)
        audit.score(actual: nil, expectedMS: 300)
        audit.score(actual: 200, expectedMS: nil)
        audit.score(actual: nil, expectedMS: nil)
        precondition(audit.expected == 3 && audit.errors.count == 2)
        precondition(audit.meanAbsolute == 15 && audit.bias == -5)
        precondition(audit.falsePositives == 1 && audit.negatives == 2)
        print("PASS · event validation counts misses, bias and false positives separately")
        phases()
        coordinationChecks()
        possessionChecks()
        associationChecks()
        try overheadChecks()
        try separationChecks()
        framingChecks()
        recoveryChecks()
        try angleChecks()
        try evaluation()
        if CommandLine.arguments.contains("--phases-only") { return }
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
        precondition(clip.sampleIndex(around: .lift, offsetMS: -140) == 1)
        precondition(clip.sampleIndex(around: .lift, offsetMS: 100) == nil)
        precondition(clip.sampleIndex(around: .release, offsetMS: 50) == nil)
        print("PASS · geometry, missing joints, marker order and signed offsets")

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await makeMovie(url)
        let imported = try await Video.analyze(url, view: .right) { _ in }
        precondition(imported.frames.count >= 18)
        precondition(imported.frames.allSatisfy { !$0.jpeg.isEmpty && $0.right.knee == nil && $0.left.elbow == nil })
        precondition(imported.current.right.aspect == 0.75)
        precondition(zip(imported.frames,imported.frames.dropFirst()).allSatisfy { $0.seconds < $1.seconds })
        precondition(imported.tracking.path.isEmpty && imported.marks.isEmpty)
        print("PASS · rotated 1s MOV, \(imported.frames.count) samples, monotone timestamps, no angles on blank frames")
        let labels = url.deletingPathExtension().appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: labels) }
        let row: [String:Any] = ["file":url.lastPathComponent, "view":"Right", "hand":"Right",
                                 "timesMS":[String:Double](), "absent":["Release","Landing"]]
        try JSONSerialization.data(withJSONObject: [row]).write(to: labels)
        print("Synthetic blank movie benchmark")
        let output = labels.appendingPathExtension("predictions")
        defer { try? FileManager.default.removeItem(at: output) }
        try await Benchmark.run(labels, output: output)
        let predictions = try JSONDecoder().decode([Benchmark.Prediction].self, from: Data(contentsOf: output))
        precondition(predictions.count == 1 && predictions[0].file == url.lastPathComponent)
        precondition(predictions[0].timesMS.isEmpty && predictions[0].frames == imported.frames.count)
        let moving = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mov")
        defer { try? FileManager.default.removeItem(at: moving) }
        try await makeMovie(moving, moving: true)
        let tracked = try await Video.analyze(moving, view: .right) { _ in }
        try checkTracking(tracked)
        let replay = try await Video.analyze(moving, view: .left, useBundled: false) { _ in }
        precondition(replay.id == tracked.id && imported.id != tracked.id)
        #if ARC_TESTS
        var raw = jumpShot()
        for i in raw.indices {
            raw[i].people = [BodyCandidate(left: raw[i].left, right: raw[i].right)]
        }
        let encoded = try JSONEncoder().encode(PoseReplay(movie: moving, frames: raw))
        let poses = try JSONDecoder().decode(PoseReplay.self, from: encoded)
        var failed = raw
        for i in failed.indices {
            failed[i].people = []
            failed[i].right.points = [:]
            failed[i].candidates = []
        }
        poses.apply(to: &failed, movie: moving)
        precondition(failed[0].people.isEmpty)
        for i in failed.indices { failed[i].poseFailed = true }
        poses.apply(to: &failed, movie: url)
        precondition(failed[0].people.isEmpty)
        var shifted = failed
        shifted.swapAt(1, 2)
        poses.apply(to: &shifted, movie: moving)
        precondition(shifted[0].people.isEmpty)
        poses.apply(to: &failed, movie: moving)
        precondition(failed.allSatisfy { $0.replayedPose && $0.people.count == 1 && $0.candidates.isEmpty })
        precondition(failed[20].right.points == raw[20].right.points)
        precondition(Tracking.analyze(failed, hand: .right).suggestions.isEmpty)
        print("PASS · pose replay checks native failure, movie digest and timestamps and cannot supply ball events")
        #endif
        print("PASS · reimported movie identity and distinct movie exclusion")
        let file = URL(fileURLWithPath: "Models/YOLOv3Int8LUT.mlmodel")
        if FileManager.default.fileExists(atPath: file.path) {
            let model = try SportsBall(url: file)
            let probe = try await Video.analyze(moving, view: .right, detector: model) { _ in }
            precondition(probe.frames.allSatisfy { $0.ranModel })
            print("PASS · Core ML inference on 30 decoded frames")
            if let fixture = ProcessInfo.processInfo.environment["ARC_TEST_IMAGE"] {
                let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: fixture) as CFURL,nil)!
                let image = CGImageSourceCreateImageAtIndex(src,0,nil)!
                let ctx = CGContext(data: nil, width: 480, height: 640, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                ctx.setFillColor(red: 0.34, green: 0.5, blue: 0.6, alpha: 1)
                ctx.fill(CGRect(x: 0, y: 0, width: 480, height: 640))
                ctx.draw(image, in: CGRect(x: 120, y: 384, width: 96, height: 96))
                let balls = try model.detect(ctx.makeImage()!)
                let target = CGPoint(x: 0.35, y: 0.325)
                precondition(balls.contains { $0.distance(to: target, aspect: 0.75) < 0.025 },
                             "Expected a sports ball near target, found \(balls)")
                print("PASS · recognized ball in portrait fixture at expected coordinates", balls)
                // Suppress all chroma so these observations cannot come from the orange mask.
                let gray = CGContext(data: nil, width: 480, height: 640, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                     bitmapInfo: CGImageAlphaInfo.none.rawValue)!
                var sequence = [Sample]()
                for i in 0..<9 {
                    gray.setFillColor(gray: 0.65,alpha: 1)
                    gray.fill(CGRect(x: 0,y: 0,width: 480,height: 640))
                    gray.draw(image, in: CGRect(x: 96+i*11,y: 160+i*27,width: 96,height: 96))
                    let f = Video.sample(gray.makeImage()!, seconds: Double(i)/30, detect: true, network: model)!
                    precondition(f.candidates.allSatisfy { $0.source == .model })
                    sequence.append(f)
                }
                let path = Tracking.analyze(sequence, hand: .right).path
                precondition(path.count >= 7, "Only tracked \(path.count) of 9 grayscale frames")
                for (i, ball) in path {
                    let expected = CGPoint(x: (144+11*Double(i))/480, y: 1-(208+27*Double(i))/640)
                    precondition(ball.distance(to: expected, aspect: 0.75) < 0.025)
                }
                print("PASS · model-only grayscale path, \(path.count)/9 frames")
            }
        }
        do {
            _ = try await Video.analyze(url.deletingLastPathComponent().appendingPathComponent("ARC-nonexistent.mov"), view: .front) { _ in }
            fatalError("Missing movie accepted")
        } catch { print("PASS · missing movie rejected") }
    }

    // Frame 6 is the bottom of the dip. Frame 7 moves upward.
    // Frame 20 is the first separated frame. No image of a person is used.
    static func position(_ i: Int) -> (x: Int, y: Int) {
        let held = min(i,19)
        let flight = max(i-19,0)
        let y = 196 + min(held,6)*4 - max(held-6,0)*9 - flight*15
        return (96 + flight*13, y)
    }

    static func drawBall(_ buffer: CVPixelBuffer, x: Int, y: Int) {
        // Input pixels rotate clockwise via the video track's preferred transform.
        let pixels = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        for dy in -13...13 {
            for dx in -13...13 where dx*dx+dy*dy <= 169 && dx != 0 {
                let row = 239-(x+dx), col = y+dy
                guard (0..<240).contains(row), (0..<320).contains(col) else { continue }
                let k = row*CVPixelBufferGetBytesPerRow(buffer)+col*4
                pixels[k] = 32; pixels[k+1] = 94; pixels[k+2] = 211; pixels[k+3] = 255
            }
        }
    }

    static func checkTracking(_ tracked: Clip) throws {
        let frames = tracked.frames
        precondition(frames.count == 30)
        // Only a moving ball and a static orange distractor. No wrist, no event.
        precondition(tracked.marks.isEmpty)
        for i in 1...23 {
            if i == 12 { precondition(tracked.tracking.path[i] == nil); continue }
            guard let ball = tracked.tracking.path[i] else { fatalError("Missing path at frame \(i)") }
            let expected = position(i)
            precondition(abs(ball.center.x*240-(Double(expected.x)+0.5)) < 2)
            precondition(abs(ball.center.y*320-(Double(expected.y)+0.5)) < 2)
        }
        print("PASS · decoded moving ball with seam, stationary distractor, occlusion and absent wrists")

        // Hide a real detection at frame 9 but leave the pixels intact.
        // Frame 12 is genuinely occluded and must remain a gap.
        var sparse = tracked.tracking.path
        sparse[9] = nil
        let filled = Basketball.bridge(sparse, in: frames, seed: 7)
        precondition(filled[9]?.source == .patch && filled[12] == nil)
        precondition(filled[9]!.distance(to: tracked.tracking.path[9]!.center,aspect: 0.75) < 0.015)
        print("PASS · appearance recovery only with visible ball pixels")

        func samples(missing: Bool = false, follow: Bool = false) -> [Sample] {
            frames.enumerated().map { i, f in
                var pose = Pose(points: [:], aspect: 0.75)
                let p = position(follow ? i : min(i,19))
                if !missing || i < 20 {
                    pose.points[.wrist] = CGPoint(x: Double(p.x)/240, y: Double(p.y+17)/320)
                }
                pose.points[.shoulder] = CGPoint(x: 0.4, y: 0.48)
                pose.points[.hip] = CGPoint(x: 0.4, y: 0.77)
                return Sample(seconds: f.seconds, jpeg: f.jpeg, right: pose, left: f.left, candidates: f.candidates)
            }
        }
        let observations = samples()
        var shot = Clip(frames: observations)
        shot.track(hand: .right)
        precondition(shot.marks[.lift] == 7 && shot.marks[.release] == 20, "Unexpected events \(shot.marks)")
        precondition(shot.sampleIndex(around: .release, offsetMS: -100) == 17)
        precondition(shot.sampleIndex(around: .lift, offsetMS: 100) == 10)
        precondition(shot.milliseconds(from: .lift, to: .release) == 433)
        precondition(shot.automatic == [.lift,.release])
        precondition(Tracking.analyze(samples(missing: true), hand: .right).suggestions[.release] == nil)
        precondition(Tracking.analyze(samples(follow: true), hand: .right).suggestions[.release] == nil)
        precondition(Tracking.analyze(observations.map {
            Sample(seconds: $0.seconds, jpeg: Data(), right: $0.left, left: $0.right, candidates: $0.candidates)
        }, hand: .left).suggestions == shot.marks)
        print("PASS · injected poses, left/right lift 7 & release 20, 433 ms, no false release on lost wrist or held ball")
        shot.index = 9
        precondition(shot.mark(.lift))
        shot.track(hand: .left)
        precondition(shot.marks == [.lift:9] && shot.automatic.isEmpty)
        shot.track(hand: .right)
        precondition(shot.marks == [.lift:9,.release:20])
        shot.clear(.release)
        shot.track(hand: .right)
        precondition(shot.marks[.release] == nil)
        precondition(shot.restore(.release) && shot.restore(.lift))
        precondition(shot.automatic == [.lift,.release])
        print("PASS · overrides, dismissal and restoring estimates across hand changes")
    }

    static func makeMovie(_ url: URL, moving: Bool = false) async throws {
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
            if moving {
                let p = position(i)
                if i != 12 { drawBall(buffer, x: p.x, y: p.y) }
                drawBall(buffer, x: 192, y: 195)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adapter.append(buffer, withPresentationTime: CMTime(value: Int64(i), timescale: 30)) else { throw writer.error ?? ImportFailure.invalid }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }
}
