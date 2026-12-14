import AVFoundation
import CryptoKit
import Vision
import ImageIO
import UniformTypeIdentifiers

enum ImportFailure: LocalizedError {
    case invalid, length, unreadable
    var errorDescription: String? {
        switch self {
        case .invalid: return "No usable video track. Try an unprotected MOV or MP4."
        case .length: return "Trim the clip to a single shot, 0.5–8 seconds long."
        case .unreadable: return "Couldn’t read enough frames. Try exporting the video again."
        }
    }
}

enum Video {
    // Identical decoded content should not gain weight when reimported under
    // another file name. Keep only a 128-bit digest, never the frame bytes.
    static func contentID(_ samples: [Sample]) -> UUID {
        var hash = SHA256()
        for sample in samples {
            var time = sample.seconds.bitPattern.bigEndian
            withUnsafeBytes(of: &time) { hash.update(bufferPointer: $0) }
            hash.update(data: sample.jpeg)
        }
        let b = Array(hash.finalize().prefix(16))
        return UUID(uuid: (b[0],b[1],b[2],b[3],b[4],b[5],b[6],b[7],
                           b[8],b[9],b[10],b[11],b[12],b[13],b[14],b[15]))
    }

    // A regular time grid bounds work even for 4K slow motion. Retain actual timestamps.
    static func decode(_ url: URL, detect: Bool, network: SportsBall?,
                       progress: @Sendable (Double) async -> Void) async throws -> [Sample] {
        let asset = AVURLAsset(url: url)
        guard try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw ImportFailure.invalid }
        let seconds = try await asset.load(.duration).seconds
        guard (0.5...8).contains(seconds) else { throw ImportFailure.length }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let count = Int(ceil(seconds * 30))
        var result: [Sample] = []
        for i in 0..<count {
            try Task.checkCancellation()
            let time = CMTime(value: Int64(i), timescale: 30)
            if let (image, actual) = try? await generator.image(at: time),
               actual.seconds.isFinite, actual.seconds > (result.last?.seconds ?? -.infinity) {
                if let sample = autoreleasepool(invoking: {
                    sample(image, seconds: actual.seconds, detect: detect, network: network)
                }) { result.append(sample) }
            }
            await progress(0.90 * Double(i+1)/Double(count))
        }
        try Task.checkCancellation()
        guard result.count >= 3 else { throw ImportFailure.unreadable }
        return result
    }

    static func analyze(_ url: URL, view: Viewpoint, hand: Hand = .right,
                        detector: SportsBall? = nil, useBundled: Bool = true,
                        progress: @Sendable (Double) async -> Void) async throws -> Clip {
        let network = view == .hands ? nil : detector ?? (useBundled ? SportsBall.bundled : nil)
        var result = try await decode(url, detect: view != .hands, network: network, progress: progress)
        #if targetEnvironment(simulator) && DEBUG
        if CommandLine.arguments.contains("-ARCReplayPoses"), result.allSatisfy({ $0.poseFailed }),
           let data = try? Data(contentsOf: URL.cachesDirectory.appendingPathComponent("ARC-poses.json")),
           let replay = try? JSONDecoder().decode(PoseReplay.self, from: data) {
            replay.apply(to: &result, movie: url)
        }
        #endif
        let observations = result
        result = Shooter.resolve(observations)
        for i in result.indices { result[i].people = [] }
        if view != .hands {
            let first = Tracking.analyze(result, hand: hand)
            let span = first.suggestions[.lift].flatMap { lift in
                first.suggestions[.release].map { result[$0].seconds - result[lift].seconds }
            }
            if (span ?? 0) < 0.25 {
                try Basketball.supplement(&result, sideView: view.isSide)
            }
        }
        var clip = Clip(frames: result, id: contentID(result))
        if view != .hands {
            clip.sideView = view.isSide
            clip.track(hand: hand)
            if clip.marks[.release] == nil, clip.marks[.lift] == nil,
               let recovery = Shooter.recover(observations) {
                clip = Clip(frames: recovery.frames, id: clip.id)
                clip.sideView = view.isSide
                clip.possession = recovery.run
                clip.track(hand: hand)
            }
            for side in Hand.allCases where clip.possession == nil {
                clip.wristReviews[side] = WristReview.find(in: observations, hand: side)
            }
            clip.index = clip.marks[.lift] ?? clip.marks[.release] ?? clip.wristReviews[hand]?.rise
                ?? clip.tracking.path.keys.min() ?? 0
        }
        await progress(1)
        return clip
    }

    static func sample(_ image: CGImage, seconds: Double, detect: Bool, network: SportsBall? = nil) -> Sample? {
        let bytes = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { return nil }
        let aspect = Double(image.width) / Double(image.height)
        let empty = Pose(points: [:], aspect: aspect)
        var right = empty, left = empty
        var people = [BodyCandidate]()
        var poseFailed = false
        if detect {
            let request = VNDetectHumanBodyPoseRequest()
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do { try handler.perform([request]) } catch { poseFailed = true }
            if let bodies = request.results {
                for body in bodies {
                    guard let points = try? body.recognizedPoints(.all) else { continue }
                    func extract(_ keys: [VNHumanBodyPoseObservation.JointName]) -> Pose {
                        var pose = empty
                        for (joint,key) in zip(Joint.allCases,keys) {
                            guard let p = points[key], p.confidence >= 0.45 else { continue }
                            pose.points[joint] = CGPoint(x: p.x, y: 1-p.y)
                        }
                        return pose
                    }
                    let r = extract([.rightShoulder,.rightElbow,.rightWrist,.rightHip,.rightKnee,.rightAnkle])
                    let l = extract([.leftShoulder,.leftElbow,.leftWrist,.leftHip,.leftKnee,.leftAnkle])
                    people.append(BodyCandidate(left: l, right: r))
                }
                if people.count == 1 { right = people[0].right; left = people[0].left }
            }
        }
        let learned = try? network?.detect(image)
        let color = detect ? BallDetector.candidates(in: image) : []
        let candidates = SportsBall.fuse(color: color, learned: learned ?? [], aspect: aspect)
        return Sample(seconds: seconds, jpeg: bytes as Data, right: right, left: left,
                      candidates: candidates, ranModel: learned != nil, people: people, poseFailed: poseFailed)
    }
}

#if (targetEnvironment(simulator) && DEBUG) || ARC_TESTS
// Raw Vision observations for testing on simulator runtimes where Vision
// fails to initialize. No ball detections, chosen person or events are stored.
struct PoseReplay: Codable {
    let digest: Data
    let times: [Double]
    let people: [[BodyCandidate]]

    init(movie: URL, frames: [Sample]) throws {
        digest = Data(SHA256.hash(data: try Data(contentsOf: movie, options: .mappedIfSafe)))
        times = frames.map(\.seconds)
        people = frames.map(\.people)
    }

    func apply(to frames: inout [Sample], movie: URL) {
        guard !frames.isEmpty, frames.allSatisfy({ $0.poseFailed }),
              times.count == frames.count, people.count == frames.count,
              zip(times, frames).allSatisfy({ abs($0 - $1.seconds) < 0.0001 }),
              let bytes = try? Data(contentsOf: movie, options: .mappedIfSafe),
              Data(SHA256.hash(data: bytes)) == digest else { return }
        for i in frames.indices {
            frames[i].people = people[i]
            if people[i].count == 1 {
                frames[i].right = people[i][0].right
                frames[i].left = people[i][0].left
            }
            frames[i].replayedPose = true
        }
    }
}
#endif
