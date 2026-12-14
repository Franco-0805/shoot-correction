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

    func angle(_ a: Joint, _ b: Joint, _ c: Joint) -> Double? {
        guard let x = points[a], let y = points[b], let z = points[c] else { return nil }
        let u = ((x.x-y.x)*aspect, x.y-y.y), v = ((z.x-y.x)*aspect, z.y-y.y)
        guard hypot(u.0,u.1) > 0.01, hypot(v.0,v.1) > 0.01 else { return nil }
        return atan2(abs(u.0*v.1-u.1*v.0), u.0*v.0+u.1*v.1) * 180 / .pi
    }
    var elbow: Double? { angle(.shoulder,.elbow,.wrist) }
    var knee: Double? { angle(.hip,.knee,.ankle) }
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

struct Clip: Sendable {
    let id: UUID
    let frames: [Sample]
    var sideView = false
    var index = 0
    var marks: [Moment: Int] = [:]
    private(set) var tracking = Tracking()
    private(set) var automatic: Set<Moment> = []
    var possession: Shooter.Possession?
    // Navigation only. These frames never enter marks, measurements or saved profiles.
    var wristReviews: [Hand:WristReview] = [:]
    private var dismissed: Set<Moment> = []
    var current: Sample { frames[index] }

    init(frames: [Sample], id: UUID = UUID()) {
        self.frames = frames
        self.id = id
    }

    mutating func track(hand: Hand) {
        for event in automatic { marks[event] = nil }
        automatic.removeAll()
        if let possession {
            // This hold was supported by both hands. Do not reuse an
            // unrelated player's wrist when the shooting side changes.
            tracking = Tracking(path: possession.path, suggestions: [.lift:possession.lift], assisted: [.lift])
            let detector = PhaseDetector(frames: frames, hand: hand, path: possession.path)
            if let release = detector.recoveredRelease(nearFlight: possession.flight), release > possession.lift {
                tracking.suggestions[.release] = release
                tracking.assisted.insert(.release)
            }
        } else {
            tracking = Tracking.analyze(frames, hand: hand, sideView: sideView)
            if tracking.assisted.contains(.release), let lift = tracking.suggestions[.lift] {
                tracking.path = Basketball.restoreHold(tracking.path, in: frames, lift: lift)
            }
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
        guard let anchor = marks[event] else { return nil }
        if offsetMS == 0 { return anchor }
        let target = frames[anchor].seconds + Double(offsetMS)/1000
        guard target >= frames[0].seconds-0.0001, target <= frames[frames.count-1].seconds+0.0001,
              let i = frames.indices.min(by: {
                  abs(frames[$0].seconds-target) < abs(frames[$1].seconds-target)
              }), abs(frames[i].seconds-target) <= 0.05 else { return nil }
        return i
    }

    func milliseconds(from start: Moment, to end: Moment) -> Int? {
        guard let a = marks[start], let b = marks[end] else { return nil }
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
        guard valid(moment, at: index) else { return false }
        automatic.remove(moment)
        dismissed.remove(moment)
        marks[moment] = index
        return true
    }
}
