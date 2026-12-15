import Foundation

extension Checks {
    struct AngleLabels: Decodable {
        struct Source: Decodable {
            let file: String
            let side: String
            let frames: [String:[[Double]?]]
        }
        let clips: [Source]
    }

    struct AngleFrame: Codable {
        let seconds: Double
        let pose: Pose
    }

    // Replay the same raw Vision observations with and without the angle fit.
    // No annotated joint location is supplied to the production measurement.
    static func auditAngles(video: Bool) async throws {
        let root = URL(fileURLWithPath:"Tests/Angles")
        let spec = try JSONDecoder().decode(AngleLabels.self,from:Data(contentsOf:root.appendingPathComponent("landmarks.json")))
        typealias Traces = [String:[String:AngleFrame]]
        var tracks: Traces = [:]
        if !video {
            tracks = try JSONDecoder().decode(Traces.self,from:Data(contentsOf:root.appendingPathComponent("tracks.json")))
        }
        let network = video ? try SportsBall(url:URL(fileURLWithPath:"Models/YOLOv3Int8LUT.mlmodel")) : nil
        var results = [String:[String:[String:[String:Double]]]]()
        for source in spec.clips {
            let hand: Hand = source.side == "left" ? .left : .right
            let view: Viewpoint = hand == .left ? .left : .right
            let indices = source.frames.keys.compactMap(Int.init).sorted()
            if video {
                let url = URL(fileURLWithPath:".build/" + source.file + ".mp4")
                let clip = try await Video.analyze(url,view:view,hand:hand,detector:network,useBundled:false) { _ in }
                for i in Set(indices.flatMap { Array(($0-2)...($0+2)) }) {
                    let frame = clip.frames[i]
                    tracks[source.file,default:[:]][String(i)] = AngleFrame(seconds:frame.seconds,pose:frame.pose(hand))
                }
            }
            for i in indices {
                let frames = try (i-2...i+2).map { k -> Sample in
                    guard let frame = tracks[source.file]?[String(k)], abs(frame.seconds-Double(k)/30)<0.001 else {
                        throw Benchmark.Invalid(reason:"Missing or mistimed joint observations")
                    }
                    let empty = Pose(points:[:],aspect:frame.pose.aspect)
                    return Sample(seconds:frame.seconds,jpeg:Data(),right:hand == .right ? frame.pose : empty,
                                  left:hand == .left ? frame.pose : empty)
                }
                var clip = Clip(frames:frames)
                clip.sideView = true
                clip.index = 2
                precondition(clip.mark(.release))
                let summary = ShotSummary(clip,hand:hand,view:view,type:.practice)
                var values = [String:[String:Double]]()
                for site in JointAngle.allCases {
                    let metric = Metric.allCases.first { $0.event == .release && $0.angle?.joint == site }!
                    let raw = frames[2].pose(hand)
                    let (a,b,c) = site.joints
                    values["raw",default:[:]][site.rawValue] = raw.angle(a,b,c)
                    values["current",default:[:]][site.rawValue] = summary.reading(metric)?.value
                }
                results[source.file,default:[:]][String(i)] = values
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if video {
            try encoder.encode(tracks).write(to: URL(fileURLWithPath:".build/angle-tracks.json"))
        }
        try encoder.encode(results).write(to: URL(fileURLWithPath:".build/angle-results.json"))
    }
}

extension Checks {
    static func angleChecks() throws {
        var count = 0
        for aspect in [0.5625, 1.0, 16.0/9] {
            for flip in [-1.0,1.0] {
                for degrees in stride(from: 0, through: 180, by: 5) {
                    let radians = Double(degrees)*Double.pi/180
                    for site in JointAngle.allCases {
                        let (a,b,c) = site.joints
                        let points: [Joint:CGPoint] = [
                            a: CGPoint(x:0.5+flip*0.14/aspect,y:0.4), b: CGPoint(x:0.5,y:0.4),
                            c: CGPoint(x:0.5+flip*0.18*cos(radians)/aspect,y:0.4+0.18*sin(radians))]
                        let value = site.degrees(in:Pose(points:points,aspect:aspect))
                        precondition(abs((value ?? -1)-Double(degrees)) < 1e-8)
                        count += 1
                    }
                }
            }
        }
        print("PASS ·",count,"analytic projections, every joint, mirrored portrait and landscape")
        let times = [-0.067,-0.034,0.0,0.031,0.066]
        func motion(_ noise: Double, gap: Bool = false, missing: Int? = nil) -> Clip {
            let samples = times.enumerated().map { i,t -> Sample in
                let x = 0.5 + 3*t*t + (i == 2 ? noise : 0)
                var pose = Pose(points:[.hip:CGPoint(x:0.4,y:0.5),.shoulder:CGPoint(x:0.4,y:0.25),
                                        .knee:CGPoint(x:x,y:0.7),.ankle:CGPoint(x:0.45,y:0.9)],aspect:1)
                if i == missing { pose.points[.knee] = nil }
                return Sample(seconds:1+t+(gap && i > 2 ? 0.15 : 0),jpeg:Data(),right:pose,left:pose)
            }
            var clip = Clip(frames:samples)
            clip.sideView = true
            return clip
        }
        let clean = motion(0).anglePose(at:2,hand:.right)
        precondition(abs(clean.points[.knee]!.x-0.5) < 1e-10)
        let noisy = motion(0.01)
        let filtered = noisy.anglePose(at:2,hand:.right)
        precondition(abs(filtered.knee!-clean.knee!) < abs(noisy.frames[2].right.knee!-clean.knee!))
        for sample in [motion(0.01,gap:true),motion(0.01,missing:1),motion(0.14)] {
            precondition(sample.anglePose(at:2,hand:.right).points == sample.frames[2].right.points)
        }
        precondition(motion(0,missing:2).anglePose(at:2,hand:.right).knee == nil)
        print("PASS · preserved dip reversal, reduced jitter, no gap filling, no jump across a cut")

        var clip = motion(0,missing:2)
        clip.index = 2
        precondition(clip.mark(.dip))
        let before = clip.marks
        func summary(_ clip: Clip) -> ShotSummary {
            ShotSummary(clip, hand:.right, view:.right, type:.freeThrow)
        }
        precondition(summary(clip).reading(.knee) == nil)
        let point = CGPoint(x:0.5,y:0.7)
        precondition(clip.setEdits([.knee:point],at:2,hand:.right))
        precondition(clip.anglePose(at:2,hand:.left).knee == nil)
        precondition(clip.frames[2].right.knee == nil && clip.marks == before)
        precondition(clip.edits(at:1,hand:.right).isEmpty && clip.edits(at:3,hand:.right).isEmpty)
        let corrected = summary(clip)
        precondition(abs(corrected.reading(.knee)!.value-clean.knee!) < 1e-8)
        precondition(corrected.reading(.hip)?.editedJoints == true)
        precondition(corrected.reading(.knee)?.sensitivity == nil)
        let encoded = try JSONEncoder().encode(corrected)
        let reload = try JSONDecoder().decode(ShotSummary.self,from:encoded)
        precondition(reload.reading(.knee)?.editedJoints == true)
        precondition(!clip.setEdits([.knee:CGPoint(x:1.01,y:0.7)],at:2,hand:.right))
        precondition(clip.edits(at:2,hand:.right)[.knee] == point)
        precondition(clip.setEdits([:],at:2,hand:.right))
        precondition(summary(clip).reading(.knee) == nil)
        clip.action = .layup
        precondition(!clip.setEdits([.knee:point],at:2,hand:.right))
        print("PASS · isolated edits by frame and hand, persisted provenance, reset and action exclusion")
    }
}
