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
               var recovery = Shooter.recover(observations) {
                try recoverPoses(&recovery.frames, run: recovery.run)
                clip = Clip(frames: recovery.frames, id: clip.id)
                clip.sideView = view.isSide
                clip.possession = recovery.run
                clip.track(hand: hand)
            }
            if clip.marks[.lift] == nil, clip.marks[.release] == nil,
               let proposed = Shooter.raisedSubject(in: observations) {
                // Changing subjects should not discard visible balls. Try
                // the original image detections with the new wrists first.
                var retry = proposed
                for i in retry.indices { retry[i].candidates = result[i].candidates }
                func associate(_ frames: [Sample]) -> Clip? {
                    var candidate = Clip(frames: frames, id: clip.id)
                    candidate.sideView = view.isSide
                    candidate.useRaisedSubject = true
                    candidate.track(hand: hand)
                    return candidate.tracking.path.isEmpty ? nil : candidate
                }
                if let recovered = associate(retry) {
                    clip = recovered
                } else {
                    // Search again only if the first corridor missed the ball.
                    retry = proposed
                    try Basketball.supplement(&retry, sideView: view.isSide)
                    if let recovered = associate(retry) { clip = recovered }
                }
            }
            if clip.possession == nil, !clip.useRaisedSubject, let release = clip.marks[.release], clip.marks[.landing] == nil,
               try recoverFeet(&result, release: release, airborne: clip.marks[.takeoff] != nil) {
                clip = Clip(frames: result, id: clip.id)
                clip.sideView = view.isSide
                clip.track(hand: hand)
            }
            if clip.marks[.lift] == nil, clip.marks[.release] == nil,
               observations.contains(where: { $0.people.count > 1 }),
               let reach = Shooter.overhead(observations) {
                var candidate = Clip(frames:reach.frames,id:clip.id)
                candidate.sideView = view.isSide
                candidate.overheadPath = try Basketball.movingPath(reach,hand:hand)
                candidate.track(hand:hand)
                if let release = candidate.marks[.release] {
                    if !view.isSide, let lift = Shooter.occludedLift(in:observations,reach:reach,release:release) {
                        candidate.overheadLift = (lift,release)
                        candidate.track(hand:hand)
                    }
                    clip = candidate
                }
            }
            if clip.marks[.release] == nil, clip.possession == nil {
                let crowded = observations.contains(where: { $0.people.count > 1 })
                var flights = Tracking.flightReviews(in:observations)
                if flights.isEmpty, clip.marks[.lift] == nil, crowded,
                   let motion = try Basketball.reviewFlight(in:observations) {
                    flights = [motion]
                }
                clip.flightReview = flights.first
                if clip.marks.isEmpty, crowded, let peak = flights.first {
                    for flight in flights.prefix(3) where
                        abs(observations[flight.index].seconds-observations[peak.index].seconds) <= 0.075 {
                        guard let evidence = try Basketball.separation(flight, in:observations) else { continue }
                        clip.flightReview = flight
                        clip.separation = evidence
                        clip.track(hand:hand)
                        break
                    }
                }
            }
            if !view.isSide, let lift = clip.marks[.lift], let release = clip.marks[.release],
               observations.contains(where: { $0.people.count > 1 }),
               let earlier = Shooter.earlierLift(in:observations,selected:clip.frames,tracking:clip.tracking) {
                clip.liftReview = (hand,lift,release,earlier)
                clip.track(hand:hand)
            }
            clip.finishDetection(crowded: observations.contains { $0.people.count > 1 })
            for side in Hand.allCases where clip.possession == nil && clip.overheadPath == nil && !clip.uncertainShooter {
                clip.wristReviews[side] = WristReview.find(in: observations, hand: side)
            }
            let fallback = clip.flightReviewFrame ?? clip.wristReviews[hand]?.rise ?? clip.tracking.path.keys.min()
            clip.index = clip.marks[.lift] ?? clip.marks[.release] ?? fallback ?? 0
        }
        await progress(1)
        return clip
    }

    // Vision positions are measured bottom-up. Both rectangles below are
    // in top-down pixels, with a uniform scale and no stretching.
    struct PoseWindow {
        let source: CGSize
        let crop: CGRect
        let content: CGRect
        static let edge = 480

        init?(size: CGSize, anchor: BodyCandidate) {
            guard let s = anchor.midpoint(.shoulder), let length = anchor.size,
                  size.width > 0, size.height > 0 else { return nil }
            let unit = length*size.height
            let region = CGRect(x: s.x*size.width-1.30*unit, y: s.y*size.height-2.20*unit,
                                width: 2.60*unit, height: 5.85*unit)
            let rect = region.integral.intersection(CGRect(origin: .zero, size: size))
            guard rect.width > 30, rect.height > 60 else { return nil }
            source = size
            crop = rect
            let scale = 0.58*Double(Self.edge)/max(rect.width,rect.height)
            let w = rect.width*scale, h = rect.height*scale
            content = CGRect(x: (Double(Self.edge)-w)/2, y: (Double(Self.edge)-h)/2, width: w, height: h)
        }

        func original(_ point: CGPoint) -> CGPoint? {
            let x = point.x*Double(Self.edge), y = point.y*Double(Self.edge)
            guard content.contains(CGPoint(x:x,y:y)) else { return nil }
            return CGPoint(x: (crop.minX+(x-content.minX)*crop.width/content.width)/source.width,
                           y: (crop.minY+(y-content.minY)*crop.height/content.height)/source.height)
        }

        func raster(_ image: CGImage) -> CGImage? {
            guard let part = image.cropping(to: crop),
                  let ctx = CGContext(data: nil, width: Self.edge, height: Self.edge,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            ctx.draw(part, in: content)
            return ctx.makeImage()
        }
    }

    private static func poses(in image: CGImage, aspect: Double, window: PoseWindow? = nil) throws -> [BodyCandidate] {
        let request = VNDetectHumanBodyPoseRequest()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { body in
            guard let points = try? body.recognizedPoints(.all) else { return nil }
            func extract(_ keys: [VNHumanBodyPoseObservation.JointName]) -> Pose {
                var pose = Pose(points: [:], aspect: aspect)
                for (joint,key) in zip(Joint.allCases,keys) {
                    guard let p = points[key], p.confidence >= 0.45 else { continue }
                    let location = CGPoint(x: p.x, y: 1-p.y)
                    if let window { pose.points[joint] = window.original(location) }
                    else { pose.points[joint] = location }
                }
                return pose
            }
            let r = extract([.rightShoulder,.rightElbow,.rightWrist,.rightHip,.rightKnee,.rightAnkle])
            let l = extract([.leftShoulder,.leftElbow,.leftWrist,.leftHip,.leftKnee,.leftAnkle])
            return BodyCandidate(left: l, right: r)
        }
    }

    static func refocus(_ frame: Sample, anchor: BodyCandidate) -> BodyCandidate? {
        guard let src = CGImageSourceCreateWithData(frame.jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let window = PoseWindow(size: CGSize(width: image.width,height: image.height), anchor: anchor),
              let raster = window.raster(image),
              let people = try? poses(in: raster, aspect: frame.right.aspect, window: window) else { return nil }
        return Shooter.match(people, to: anchor)
    }

    // Limit additional Vision work to the interrupted pose interval. The
    // held ball's owner stays the reference even when a bystander enters.
    static func recoverPoses(_ frames: inout [Sample], run: Shooter.Possession) throws {
        let anchor = BodyCandidate(left: frames[run.lift].left,right: frames[run.lift].right)
        guard anchor.size != nil else { return }
        for i in frames.indices where i > run.lift {
            guard frames[i].seconds-frames[run.lift].seconds <= 1.35,
                  frames[i].seconds-frames[run.flight].seconds <= 0.20 else { break }
            try Task.checkCancellation()
            let original = BodyCandidate(left: frames[i].left,right: frames[i].right)
            if original.size != nil && original.midpoint(.wrist) != nil { continue }
            guard let person = autoreleasepool(invoking: { refocus(frames[i], anchor: anchor) }) else { continue }
            frames[i].left = person.left
            frames[i].right = person.right
        }
    }

    // Only retry missing or anatomically inconsistent ankles around an
    // observed release. Each replacement must belong to the current torso.
    static func recoverFeet(_ frames: inout [Sample], release: Int, airborne: Bool) throws -> Bool {
        var changed = false
        for i in frames.indices {
            let dt = frames[i].seconds-frames[release].seconds
            guard dt >= (airborne ? 0 : -0.44), dt <= 0.42 else { continue }
            let body = BodyCandidate(left: frames[i].left,right: frames[i].right)
            guard let unit = body.size, let hip = body.midpoint(.hip) else { continue }
            func valid(_ p: CGPoint?) -> Bool {
                guard let p else { return false }
                return (0.55...2.65).contains((p.y-hip.y)/unit) && abs(p.x-hip.x)*body.right.aspect < 1.5*unit
            }
            let left = valid(body.left.points[.ankle]), right = valid(body.right.points[.ankle])
            if left && right { continue }
            try Task.checkCancellation()
            guard let found = autoreleasepool(invoking: { refocus(frames[i], anchor: body) }),
                  let l = found.left.points[.ankle], let r = found.right.points[.ankle],
                  valid(l), valid(r) else { continue }
            if !left { frames[i].left.points[.ankle] = l }
            if !right { frames[i].right.points[.ankle] = r }
            changed = true
        }
        return changed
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
            do { people = try poses(in: image, aspect: aspect) }
            catch { poseFailed = true }
            if people.count == 1 { right = people[0].right; left = people[0].left }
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
