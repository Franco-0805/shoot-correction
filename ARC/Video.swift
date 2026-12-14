import AVFoundation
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
    // A regular time grid bounds work even for 4K slow motion. Retain actual timestamps.
    static func analyze(_ url: URL, view: Viewpoint, hand: Hand = .right,
                        detector: SportsBall? = nil, useBundled: Bool = true,
                        progress: @Sendable (Double) async -> Void) async throws -> Clip {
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
        let network = view == .hands ? nil : detector ?? (useBundled ? SportsBall.bundled : nil)
        for i in 0..<count {
            try Task.checkCancellation()
            let time = CMTime(value: Int64(i), timescale: 30)
            if let (image, actual) = try? await generator.image(at: time),
               actual.seconds.isFinite, actual.seconds > (result.last?.seconds ?? -.infinity) {
                if let sample = autoreleasepool(invoking: {
                    sample(image, seconds: actual.seconds, detect: view != .hands, network: network)
                }) { result.append(sample) }
            }
            await progress(Double(i+1)/Double(count))
        }
        try Task.checkCancellation()
        guard result.count >= 3 else { throw ImportFailure.unreadable }
        var clip = Clip(frames: result)
        if view != .hands {
            clip.track(hand: hand)
            clip.index = clip.marks[.lift] ?? clip.marks[.release] ?? clip.tracking.path.keys.min() ?? 0
        }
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
        if detect {
            let request = VNDetectHumanBodyPoseRequest()
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            if (try? handler.perform([request])) != nil,
               let bodies = request.results, bodies.count == 1,
               let points = try? bodies[0].recognizedPoints(.all) {
                func extract(_ keys: [VNHumanBodyPoseObservation.JointName]) -> Pose {
                    var pose = empty
                    for (joint,key) in zip(Joint.allCases,keys) {
                        guard let p = points[key], p.confidence >= 0.45 else { continue }
                        pose.points[joint] = CGPoint(x: p.x, y: 1-p.y)
                    }
                    return pose
                }
                right = extract([.rightShoulder,.rightElbow,.rightWrist,.rightHip,.rightKnee,.rightAnkle])
                left = extract([.leftShoulder,.leftElbow,.leftWrist,.leftHip,.leftKnee,.leftAnkle])
            }
        }
        let learned = try? network?.detect(image)
        let color = detect ? BallDetector.candidates(in: image) : []
        let candidates = SportsBall.fuse(color: color, learned: learned ?? [], aspect: aspect)
        return Sample(seconds: seconds, jpeg: bytes as Data, right: right, left: left,
                      candidates: candidates, ranModel: learned != nil)
    }
}
