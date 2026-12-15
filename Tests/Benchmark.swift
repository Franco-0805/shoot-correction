import Foundation

// Optional offline validation. Unlabeled events must never count as failures
// or successes. Keep event detection separate from timing conditional on a hit.
struct EventAudit {
    var expected = 0
    var errors: [Double] = []
    var negatives = 0
    var falsePositives = 0

    mutating func score(actual: Double?, expectedMS: Double?) {
        if let expectedMS {
            expected += 1
            if let actual { errors.append(actual - expectedMS) }
        } else {
            negatives += 1
            if actual != nil { falsePositives += 1 }
        }
    }

    var meanAbsolute: Double? {
        errors.isEmpty ? nil : errors.map(abs).reduce(0,+)/Double(errors.count)
    }
    var bias: Double? {
        errors.isEmpty ? nil : errors.reduce(0,+)/Double(errors.count)
    }
}

enum Benchmark {
    struct Case: Decodable {
        let file: String
        let view: Viewpoint
        let hand: Hand
        let timesMS: [String:Double]
        let absent: [String]
    }

    struct Invalid: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    // Optional video-free trace for checking localization against human labels.
    // Positions use the upright frame, y down. Radius is relative to height.
    struct Localization: Codable {
        let ball: CGPoint?
        let radius: Double?
        let shoulder: CGPoint?
    }

    struct Prediction: Codable {
        let file: String
        let frames: Int
        let modelFrames: Int
        let timesMS: [String:Double]
        let wristFrames: [Int]?
        let ballReviewFrame: Int?
        let actionReview: Bool?
        let flightReviewFrame: Int?
        let separationEvidence: String?
        let assisted: [String]
        let usedProfile: Bool
        let poseFrames: Int
        let wristCount: Int
        let pathFrames: Int
        let locations: [Localization]?
    }

    static func run(_ url: URL, output: URL? = nil) async throws {
        var predictions = [Prediction]()
        let cases = try JSONDecoder().decode([Case].self,from: Data(contentsOf: url))
        guard !cases.isEmpty else { throw Invalid(reason: "Expected at least one annotated clip.") }
        let folder = url.deletingLastPathComponent()
        let weights = URL(fileURLWithPath: "Models/YOLOv3Int8LUT.mlmodel")
        let detector = FileManager.default.fileExists(atPath: weights.path) ? try SportsBall(url: weights) : nil
        var audits = [Moment:EventAudit]()
        var seen = Set<UUID>()
        var processed = 0, modelFrames = 0
        let labels = Set(Moment.allCases.map { $0.rawValue })
        for (offset,c) in cases.enumerated() {
            let absent = Set(c.absent), present = Set(c.timesMS.keys)
            guard !present.union(absent).isEmpty, present.isDisjoint(with: absent),
                  present.union(absent).isSubset(of: labels), absent.count == c.absent.count,
                  c.view != .hands, c.timesMS.values.allSatisfy({ (0...8000).contains($0) }) else {
                throw Invalid(reason: "Invalid or conflicting labels for case \(offset+1).")
            }
            let source = folder.appendingPathComponent(c.file)
            let clip = try await Video.analyze(source, view: c.view, hand: c.hand,
                                               detector: detector, useBundled: false) { _ in }
            guard !clip.frames.allSatisfy({ $0.poseFailed }) else {
                throw Invalid(reason: "Vision failed on every frame of case \(offset+1).")
            }
            guard seen.insert(clip.id).inserted else { throw Invalid(reason: "Duplicate movie.") }
            guard c.timesMS.values.allSatisfy({ $0 <= clip.frames.last!.seconds*1000+100 }) else {
                throw Invalid(reason: "Event beyond clip duration in case \(offset+1).")
            }
            if ProcessInfo.processInfo.environment["ARC_TRACE"] == "1" {
                print("Case",offset+1,"markers",clip.marks)
                let summary = ShotSummary(clip, hand: c.hand, view: c.view, type: .practice)
                print("Measurements",summary.readings.map { ($0.metric.rawValue, Int($0.value.rounded())) })
                print("Sequence", summary.coordination?.peaks.map { ($0.channel.rawValue, $0.frame) } ?? [])
                for (i,f) in clip.frames.enumerated() {
                    let pose = f.pose(c.hand)
                    let b = clip.tracking.path[i]
                    func coord(_ p: CGPoint?) -> String {
                        guard let p else { return "-" }
                        return "\(Int(p.x*1000)):\(Int(p.y*1000))"
                    }
                    print(i,Int((f.seconds*1000).rounded()),"joints",pose.points.count,
                          "feet",coord(f.left.points[.ankle]),coord(f.right.points[.ankle]),"hip",coord(pose.points[.hip]),"wrist",coord(pose.points[.wrist]),
                          "ball",coord(b?.center),"candidates", f.candidates.prefix(4).map {
                              coord($0.center)+"/"+String(Int($0.radius*1000))
                          })
                }
            }
            processed += clip.frames.count
            let coverage = clip.frames.filter { $0.ranModel }.count
            modelFrames += coverage
            let times = Dictionary(uniqueKeysWithValues: clip.marks.map { event, i in
                (event.rawValue, clip.frames[i].seconds * 1000)
            })
            let review = clip.wristReviews[c.hand].map { [$0.rise, $0.high] }
            let trace: [Localization]? = ProcessInfo.processInfo.environment["ARC_TRACK_POINTS"] == "1"
                ? clip.frames.indices.map { i in
                    let f = clip.frames[i], ball = clip.tracking.path[i]
                    return Localization(ball: ball?.center, radius: ball?.radius,
                                        shoulder: BodyCandidate(left: f.left, right: f.right).midpoint(.shoulder))
                } : nil
            predictions.append(Prediction(file: source.lastPathComponent, frames: clip.frames.count,
                                          modelFrames: coverage, timesMS: times, wristFrames: review,
                                          ballReviewFrame: clip.possession?.flight,
                                          actionReview: clip.action == .review ? true : nil,
                                          flightReviewFrame: clip.flightReviewFrame,
                                          separationEvidence: clip.separation?.evidence.rawValue,
                                          assisted: clip.automatic.intersection(clip.tracking.assisted).map(\.rawValue).sorted(),
                                          usedProfile: clip.tracking.usedProfile,
                                          poseFrames: clip.frames.filter { !$0.pose(c.hand).points.isEmpty }.count,
                                          wristCount: clip.frames.filter { $0.pose(c.hand).points[.wrist] != nil }.count,
                                          pathFrames: clip.tracking.path.count, locations: trace))
            for event in Moment.allCases where present.contains(event.rawValue) || absent.contains(event.rawValue) {
                audits[event,default: EventAudit()].score(actual: times[event.rawValue], expectedMS: c.timesMS[event.rawValue])
            }
        }
        if let output {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(predictions).write(to: output, options: .atomic)
        }
        print("Clips: \(seen.count), Core ML frames: \(modelFrames)/\(processed)")
        print("event,hits,expected,mean_absolute_ms,signed_bias_ms,false_positives,absent")
        func number(_ x: Double?) -> String { x.map { String(format: "%.2f",$0) } ?? "NA" }
        for event in Moment.allCases {
            guard let a = audits[event] else { continue }
            print([event.rawValue,String(a.errors.count),String(a.expected),number(a.meanAbsolute),
                   number(a.bias),String(a.falsePositives),String(a.negatives)].joined(separator: ","))
        }
    }
}
