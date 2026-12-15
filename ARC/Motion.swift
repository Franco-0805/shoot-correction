import Foundation

enum Hand: String, Codable, CaseIterable, Identifiable, Sendable {
    case right = "Right", left = "Left"
    var id: Self { self }
}

enum Viewpoint: String, Codable, CaseIterable, Identifiable, Sendable {
    case right = "Right", left = "Left", front = "Front", back = "Back", hands = "Hands"
    var id: Self { self }
    var isSide: Bool { self == .left || self == .right }
    var hint: String {
        switch self {
        case .right, .left: return "Film one shot from the shooter's \(rawValue.lowercased()) side. Keep the feet, ball and follow-through in frame."
        case .front, .back: return "Keep both shoulders and feet visible. Use the same camera height for both clips."
        case .hands: return "Use a close-up. Compare finger placement visually. Contact and pressure are not measured."
        }
    }
}

enum Moment: String, CaseIterable, Identifiable, Sendable {
    case ready = "Preparation", down = "Dip starts", dip = "Low point", lift = "Ball lift"
    case drive = "Leg drive", set = "Set point", extensionStart = "Arm extension"
    case takeoff = "Takeoff", release = "Release", follow = "Follow-through"
    case apex = "Jump apex", landing = "Landing"

    // Partial order: the legs and arms may move concurrently. Release can
    // occur before or after the jump apex. A grounded shot has no flight.
    var predecessors: Set<Moment> {
        switch self {
        case .ready: return []
        case .down: return [.ready]
        case .dip: return [.ready,.down]
        case .lift: return [.ready]
        case .drive: return [.ready,.down,.dip]
        case .set: return [.ready,.lift]
        case .extensionStart: return [.ready,.lift,.set]
        case .takeoff: return [.ready,.down,.dip,.drive]
        case .release: return [.ready,.down,.dip,.lift,.drive,.set,.extensionStart]
        case .follow: return Moment.release.predecessors.union([.release])
        case .apex: return Moment.takeoff.predecessors.union([.takeoff])
        case .landing: return Moment.apex.predecessors.union(Moment.release.predecessors).union([.apex,.release,.takeoff])
        }
    }
    var id: Self { self }
    var instruction: String {
        switch self {
        case .ready: return "Mark a stable hold just before the shooting motion."
        case .down: return "Mark the first sustained lowering of the hips."
        case .drive: return "Mark the first sustained rise of the hips after loading."
        case .set: return "Mark the high, bent-arm position just before the final push."
        case .extensionStart: return "Mark the start of the final elbow extension."
        case .takeoff: return "Mark the first frame with both feet off the floor."
        case .follow: return "Mark the extended shooting arm held after release."
        case .apex: return "Mark the highest hip position during the jump."
        case .landing: return "Mark the first return of a foot to the floor."
        case .dip: return "Mark the lowest hip position before rising."
        case .lift: return "Mark the first sustained upward movement of the ball."
        case .release: return "Mark the first visible gap between ball and fingertips."
        }
    }
}

enum Joint: String, Codable, CaseIterable, Sendable {
    case shoulder, elbow, wrist, hip, knee, ankle
    static let edges: [(Joint,Joint)] = [(.shoulder,.elbow),(.elbow,.wrist),(.shoulder,.hip),(.hip,.knee),(.knee,.ankle)]
}

struct Pose: Codable, Sendable {
    // Coordinates are fractions of the upright frame, measured from top left.
    var points: [Joint: CGPoint]
    let aspect: Double

    static func onScreen(_ p: CGPoint) -> Bool {
        (0...1).contains(p.x) && (0...1).contains(p.y)
    }

    func angle(_ a: Joint, _ b: Joint, _ c: Joint) -> Double? {
        guard let x = points[a], let y = points[b], let z = points[c] else { return nil }
        let u = ((x.x-y.x)*aspect, x.y-y.y), v = ((z.x-y.x)*aspect, z.y-y.y)
        guard hypot(u.0,u.1) > 0.01, hypot(v.0,v.1) > 0.01 else { return nil }
        return atan2(abs(u.0*v.1-u.1*v.0), u.0*v.0+u.1*v.1) * 180 / .pi
    }
    var elbow: Double? { angle(.shoulder,.elbow,.wrist) }
    var knee: Double? { angle(.hip,.knee,.ankle) }
}

/// Interior angles in the upright image plane, on the selected shooting side.
enum JointAngle: String, CaseIterable, Identifiable {
    case knee = "Knee", hip = "Hip", shoulder = "Shoulder", elbow = "Elbow"
    var id: Self { self }
    var joints: (Joint,Joint,Joint) {
        switch self {
        case .knee: return (.hip,.knee,.ankle)
        case .hip: return (.shoulder,.hip,.knee)
        case .shoulder: return (.hip,.shoulder,.elbow)
        case .elbow: return (.shoulder,.elbow,.wrist)
        }
    }

    func degrees(in pose: Pose) -> Double? {
        let (a,b,c) = joints
        guard pose.aspect.isFinite, pose.aspect > 0,
              [a,b,c].allSatisfy({ pose.points[$0].map(Pose.onScreen) == true }),
              let value = pose.angle(a,b,c), value.isFinite else { return nil }
        return value
    }
}

struct Sample: Sendable {
    let seconds: Double
    let jpeg: Data
    var right: Pose
    var left: Pose
    var candidates: [Ball] = []
    var ranModel = false
    var people: [BodyCandidate] = []
    var poseFailed = false
    #if (targetEnvironment(simulator) && DEBUG) || ARC_TESTS
    var replayedPose = false
    #endif
    func pose(_ hand: Hand) -> Pose { hand == .right ? right : left }
}

struct FlightReview: Sendable {
    let index: Int
    let ball: Ball
    struct Observation: Sendable {
        let index: Int
        let ball: Ball
    }
    var prior: Observation?
    var later: Observation?

    func neighbors(in frames: [Sample]) -> [Int] {
        guard frames.indices.contains(index) else { return [] }
        return (max(0,index-2)...min(frames.count-1,index+2)).filter {
            abs(frames[$0].seconds-frames[index].seconds) <= 0.125
        }
    }

    // Same crop across neighboring frames, in upright image coordinates.
    // Leave room below the ball for the hands even as it exits the image.
    func crop(aspect: Double) -> CGRect {
        let side = min(1,aspect,max(0.27,11*ball.radius))
        let width = side/aspect
        let x = min(1-width,max(0,ball.center.x-0.5*width))
        let y = min(1-side,max(0,ball.center.y-0.32*side))
        return CGRect(x:x,y:y,width:width,height:side)
    }
}

enum ClipAction: String, CaseIterable, Sendable {
    case review = "Check action", shot = "Shot", pass = "Pass", layup = "Layup", unclear = "Unclear"
}

struct Clip: Sendable {
    var action: ClipAction = .shot
    var isShot: Bool { action == .shot }
    private var unidentifiedPlayer = false
    let id: UUID
    let frames: [Sample]
    var sideView = false
    var index = 0
    var marks: [Moment: Int] = [:]
    private(set) var tracking = Tracking()
    private(set) var automatic: Set<Moment> = []
    var possession: Shooter.Possession?
    var useRaisedSubject = false
    // The short motion track is based on both wrists. Keep the same
    // observations when changing the shooting side or dismissing a mark.
    var overheadPath: [Int:Ball]?
    var overheadLift: (lift: Int, release: Int)?
    // A visible gap can also be a pass or layup. Use it only to position the playhead.
    var flightReview: FlightReview?
    var separation: Separation?
    // Only reuse a separately reviewed start on the original track.
    var liftReview: (hand: Hand, lift: Int, release: Int, earlier: Int)?
    var usesEarlierLift: Bool {
        guard let review = liftReview else { return false }
        return tracking.suggestions[.lift] == review.earlier && tracking.suggestions[.release] == review.release
    }
    var flightReviewFrame: Int? { separation?.index ?? flightReview?.index }
    var uncertainShooter: Bool {
        unidentifiedPlayer || separation != nil || (flightReview != nil && tracking.suggestions[.lift] == nil && tracking.suggestions[.release] == nil)
    }
    var releaseDetail: FlightReview? {
        if let flightReview { return flightReview }
        guard let i = tracking.suggestions[.release] ?? possession?.flight else { return nil }
        if let ball = tracking.path[i] { return FlightReview(index:i,ball:ball) }
        for k in [i-1,i+1] where frames.indices.contains(k) {
            if let ball = tracking.path[k], abs(frames[k].seconds-frames[i].seconds) < 0.075 {
                return FlightReview(index:i,ball:ball)
            }
        }
        return nil
    }
    var wristReviews: [Hand:WristReview] = [:]
    private var dismissed: Set<Moment> = []
    var current: Sample { frames[index] }

    init(frames: [Sample], id: UUID = UUID()) {
        self.frames = frames
        self.id = id
    }

    // Called once after detection. Confirming the play type cannot identify a player.
    mutating func finishDetection(crowded: Bool) {
        if uncertainShooter || (crowded && marks.isEmpty) {
            unidentifiedPlayer = true
            action = .review
        }
    }

    // Only angle readouts use this fit. Keep raw observations for detection,
    // timing, identification and ball tracking. Never synthesize an unseen point.
    func anglePose(at i: Int, hand: Hand) -> Pose {
        var pose = frames[i].pose(hand)
        guard sideView, isShot, !uncertainShooter else { return pose }
        if i >= 2, i+2 < frames.count, let s = pose.points[.shoulder], let h = pose.points[.hip] {
            let samples = frames[(i-2)...(i+2)]
            let times = samples.map { $0.seconds - frames[i].seconds }
            let unit = hypot((s.x-h.x)*pose.aspect,s.y-h.y)
            let steps = zip(times,times.dropFirst()).map { $1-$0 }
            if unit > 0.06, steps.allSatisfy({ (0.01...0.05).contains($0) }),
               times[4]-times[0] <= 0.16 {
                // Five-point local quadratic (Savitzky-Golay on a regular grid).
                // Orthogonalize t² against 1 and t. The intercept preserves
                // acceleration and the bottom of a dip, including uneven samples.
                let t = times.map { $0 / (times[4]-times[0]) }
                let mean = t.reduce(0,+)/5
                let u = t.map { $0-mean }
                let variance = u.reduce(0.0) { $0 + $1*$1 }
                let squareMean = variance/5
                let slope = u.reduce(0.0) { $0 + $1*$1*$1 }/variance
                let q = u.map { $0*$0 - squareMean - slope*$0 }
                let norm = q.reduce(0.0) { $0 + $1*$1 }
                let weights = u.indices.map { k in
                    0.2 - mean*u[k]/variance + q[2]*q[k]/norm
                }
                func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
                    hypot((a.x-b.x)*pose.aspect,a.y-b.y)/unit
                }
                for joint in [Joint.hip, .knee, .ankle] {
                    let points = samples.compactMap { $0.pose(hand).points[joint] }
                    guard points.count == 5, points.allSatisfy(Pose.onScreen), zip(points,points.dropFirst()).allSatisfy({
                        distance($0,$1) <= 0.22
                    }) else { continue }
                    // Center on the measured point to leave stationary joints exact.
                    var fit = points[2]
                    for (point,w) in zip(points,weights) {
                        fit.x += (point.x-points[2].x)*w
                        fit.y += (point.y-points[2].y)*w
                    }
                    if distance(fit,points[2]) <= 0.08, Pose.onScreen(fit) { pose.points[joint] = fit }
                }
            }
        }
        if let edits = angleEdits[hand]?[i] {
            pose.points.merge(edits) { _, edited in edited }
        }
        return pose
    }

    // Corrections belong to a physical frame and side, independent of event markers.
    private var angleEdits: [Hand:[Int:[Joint:CGPoint]]] = [:]

    func edits(at i: Int, hand: Hand) -> [Joint:CGPoint] { angleEdits[hand]?[i] ?? [:] }

    @discardableResult mutating func setEdits(_ changes: [Joint:CGPoint], at i: Int, hand: Hand) -> Bool {
        guard frames.indices.contains(i), isShot, sideView, !uncertainShooter,
              changes.values.allSatisfy(Pose.onScreen) else { return false }
        angleEdits[hand,default:[:]][i] = changes.isEmpty ? nil : changes
        return true
    }

    func edited(_ angle: JointAngle, at i: Int, hand: Hand) -> Bool {
        let (a,b,c) = angle.joints
        let changes = edits(at:i,hand:hand)
        return changes[a] != nil || changes[b] != nil || changes[c] != nil
    }

    mutating func track(hand: Hand) {
        for event in automatic { marks[event] = nil }
        automatic.removeAll()
        if unidentifiedPlayer || separation != nil {
            tracking = Tracking()
        } else if let possession {
            // This hold was supported by both hands. Do not reuse an
            // unrelated player's wrist when the shooting side changes.
            tracking = Tracking(path: possession.path, suggestions: [.lift:possession.lift], assisted: [.lift])
            let detector = PhaseDetector(frames: frames, hand: hand, path: possession.path)
            if let release = detector.recoveredRelease(nearFlight: possession.flight), release > possession.lift {
                tracking.suggestions[.release] = release
                tracking.assisted.insert(.release)
            }
        } else if let overheadPath {
            let detector = PhaseDetector(frames:frames,hand:hand,path:overheadPath)
            tracking = Tracking(path:overheadPath)
            if let release = detector.overheadRelease() {
                if let hold = overheadLift, hold.release == release, frames.indices.contains(hold.lift),
                   hold.lift < release {
                    tracking.suggestions[.lift] = hold.lift
                    tracking.assisted.insert(.lift)
                }
                tracking.suggestions[.release] = release
                tracking.assisted.insert(.release)
            }
        } else if useRaisedSubject {
            tracking = Tracking.associated(frames, hand:hand) ?? Tracking()
        } else {
            tracking = Tracking.analyze(frames, hand: hand, sideView: sideView)
            if tracking.assisted.contains(.release), let lift = tracking.suggestions[.lift] {
                tracking.path = Basketball.restoreHold(tracking.path, in: frames, lift: lift)
            }
        }
        if let review = liftReview, review.hand == hand, tracking.assisted.contains(.lift),
           tracking.suggestions[.lift] == review.lift, tracking.suggestions[.release] == review.release {
            let detector = PhaseDetector(frames:frames,hand:hand,path:tracking.path)
            tracking.suggestions = detector.detect(anchors:[.lift:review.earlier,.release:review.release])
        }
        for event in [Moment.lift, .release] + Moment.allCases.filter({ $0 != .lift && $0 != .release }) where marks[event] == nil && !dismissed.contains(event) {
            restore(event)
        }
    }

    mutating func clear(_ event: Moment) {
        marks[event] = nil
        automatic.remove(event)
        dismissed.insert(event)
    }

    @discardableResult mutating func restore(_ event: Moment) -> Bool {
        guard let i = tracking.suggestions[event], valid(event, at: i) else { return false }
        marks[event] = i
        automatic.insert(event)
        dismissed.remove(event)
        return true
    }

    // Compare at the same signed time from an event, even with dissimilar frame rates.
    // Do not silently freeze at a clip boundary or jump across a long gap.
    func sampleIndex(around event: Moment, offsetMS: Int) -> Int? {
        guard isShot, let anchor = marks[event] else { return nil }
        if offsetMS == 0 { return anchor }
        let target = frames[anchor].seconds + Double(offsetMS)/1000
        guard target >= frames[0].seconds-0.0001, target <= frames[frames.count-1].seconds+0.0001,
              let i = frames.indices.min(by: {
                  abs(frames[$0].seconds-target) < abs(frames[$1].seconds-target)
              }), abs(frames[i].seconds-target) <= 0.05 else { return nil }
        return i
    }

    func milliseconds(from start: Moment, to end: Moment) -> Int? {
        guard isShot, let a = marks[start], let b = marks[end] else { return nil }
        return Int(((frames[b].seconds - frames[a].seconds) * 1000).rounded())
    }

    private func valid(_ moment: Moment, at index: Int) -> Bool {
        for (other, existing) in marks where other != moment {
            if moment.predecessors.contains(other) && index <= existing { return false }
            if other.predecessors.contains(moment) && index >= existing { return false }
        }
        return true
    }

    mutating func mark(_ moment: Moment) -> Bool {
        guard isShot, valid(moment, at: index) else { return false }
        automatic.remove(moment)
        dismissed.remove(moment)
        marks[moment] = index
        return true
    }
}
