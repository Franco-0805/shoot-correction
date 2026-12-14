import Foundation

enum Hand: String, CaseIterable, Identifiable, Sendable {
    case right = "Right", left = "Left"
    var id: Self { self }
}

enum Viewpoint: String, CaseIterable, Identifiable, Sendable {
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
    case dip = "Low point", lift = "Ball lift", release = "Release"
    var id: Self { self }
    var instruction: String {
        switch self {
        case .dip: return "Mark the lowest hip position before rising."
        case .lift: return "Mark the first sustained upward movement of the ball."
        case .release: return "Mark the first visible gap between ball and fingertips."
        }
    }
}

enum Joint: CaseIterable, Sendable {
    case shoulder, elbow, wrist, hip, knee, ankle
    static let edges: [(Joint,Joint)] = [(.shoulder,.elbow),(.elbow,.wrist),(.shoulder,.hip),(.hip,.knee),(.knee,.ankle)]
}

struct Pose: Sendable {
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
    let right: Pose
    let left: Pose
    func pose(_ hand: Hand) -> Pose { hand == .right ? right : left }
}

struct Clip: Sendable {
    let frames: [Sample]
    var index = 0
    var marks: [Moment: Int] = [:]
    var current: Sample { frames[index] }

    func milliseconds(from start: Moment, to end: Moment) -> Int? {
        guard let a = marks[start], let b = marks[end] else { return nil }
        return Int(((frames[b].seconds - frames[a].seconds) * 1000).rounded())
    }

    mutating func mark(_ moment: Moment) -> Bool {
        if moment == .release {
            if [.lift, .dip].contains(where: { index <= (marks[$0] ?? -1) }) { return false }
        } else if let end = marks[.release], index >= end { return false }
        marks[moment] = index
        return true
    }
}
