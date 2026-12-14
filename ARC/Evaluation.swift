import Foundation

enum ShotType: String, CaseIterable, Identifiable, Codable {
    case practice = "Form shot", freeThrow = "Free throw", catchShoot = "Catch & shoot", pullUp = "Pull-up"
    var id: Self { self }
}

enum MetricGroup: String, CaseIterable, Identifiable {
    case timing = "Timing", body = "Body mechanics", path = "Ball position"
    var id: Self { self }
}

enum Metric: String, Codable, CaseIterable, Identifiable {
    case liftOffset, liftDuration, setDuration, loading, armDelay, apexOffset
    case knee, hip, elbowSet, elbowRelease, setHeight, releaseHeight
    var id: Self { self }
    var label: String {
        switch self {
        case .liftOffset: return "Lift vs. hip low point"
        case .liftDuration: return "Lift to release"
        case .setDuration: return "Set to release"
        case .loading: return "Dip duration"
        case .armDelay: return "Arm extension vs. leg drive"
        case .apexOffset: return "Release vs. jump apex"
        case .knee: return "Knee at low point"
        case .hip: return "Hip at low point"
        case .elbowSet: return "Elbow at set"
        case .elbowRelease: return "Elbow at release"
        case .setHeight: return "Ball height at set"
        case .releaseHeight: return "Ball height at release"
        }
    }
    var interval: (Moment,Moment)? {
        switch self {
        case .liftOffset: return (.dip,.lift)
        case .liftDuration: return (.lift,.release)
        case .setDuration: return (.set,.release)
        case .loading: return (.down,.dip)
        case .armDelay: return (.drive,.extensionStart)
        case .apexOffset: return (.apex,.release)
        default: return nil
        }
    }
    var event: Moment {
        if let (_,end) = interval { return end }
        switch self {
        case .knee, .hip: return .dip
        case .elbowSet, .setHeight: return .set
        default: return .release
        }
    }
    var group: MetricGroup {
        if interval != nil { return .timing }
        return self == .setHeight || self == .releaseHeight ? .path : .body
    }
    var unit: String {
        switch group {
        case .timing: return " ms"
        case .body: return "°"
        case .path: return "% TL"
        }
    }
    func format(_ value: Double, signed: Bool = false) -> String {
        let n = Int(value.rounded())
        return (signed && n > 0 ? "+" : "") + String(n) + unit
    }
    // Review prompts describe a reference difference, not an optimal technique.
    func cue(higher: Bool) -> String {
        switch self {
        case .liftOffset: return "Your lift starts " + (higher ? "later" : "earlier") + " relative to the hip low point. Try starting the ball " + (higher ? "a little earlier." : "a little later.")
        case .liftDuration: return higher ? "Your lift takes longer. Check for a pause between gathering and releasing." : "Your lift is quicker. Rehearse the reference rhythm at half speed."
        case .setDuration: return higher ? "You spend longer between set and release. Watch the transition into extension." : "Your set-to-release interval is shorter. Compare the final arm motion."
        case .loading: return "Your dip lasts " + (higher ? "longer." : "less time.") + " Compare how quickly your hips descend."
        case .armDelay: return "Your arm starts extending " + (higher ? "later" : "earlier") + " relative to leg drive. Review both markers together."
        case .apexOffset: return "You release " + (higher ? "later" : "earlier") + " relative to the jump apex. Check the release and apex frames."
        case .knee, .hip: return "You show " + (higher ? "less" : "more") + " bend at the low point. Compare both side views before changing your stance."
        case .elbowSet, .elbowRelease: return "Your elbow is " + (higher ? "straighter." : "more bent.") + " Check the shoulder, elbow and wrist overlay at this marker."
        case .setHeight, .releaseHeight: return "The ball is " + (higher ? "higher" : "lower") + " relative to your shoulder. Check the ball ring and camera angle."
        }
    }
}

struct Reading: Codable {
    let metric: Metric
    let value: Double
    let automatic: Bool
    let samplingMS: Double
}

struct ShotSummary: Codable, Identifiable {
    let id: UUID
    let hand: Hand
    let view: Viewpoint
    let type: ShotType
    let readings: [Reading]
    func reading(_ metric: Metric) -> Reading? { readings.first { $0.metric == metric } }

    init(_ clip: Clip, hand: Hand, view: Viewpoint, type: ShotType) {
        self.id = clip.id
        self.hand = hand
        self.view = view
        self.type = type
        readings = Metric.allCases.compactMap { metric in
            guard view != .hands, let i = clip.marks[metric.event] else { return nil }
            let pose = clip.frames[i].pose(hand)
            var auto = clip.automatic.contains(metric.event)
            var spacing = 0.0
            let value: Double?
            if let (start,end) = metric.interval {
                guard let j = clip.marks[start], let delta = clip.milliseconds(from: start, to: end) else { return nil }
                auto = auto || clip.automatic.contains(start)
                for k in [i,j] {
                    for n in [k-1,k+1] where clip.frames.indices.contains(n) {
                        spacing = max(spacing, abs(clip.frames[k].seconds-clip.frames[n].seconds)*1000)
                    }
                }
                value = Double(delta)
            } else {
                switch metric {
                case .knee: value = view.isSide ? pose.knee : nil
                case .hip: value = view.isSide ? pose.angle(.shoulder,.hip,.knee) : nil
                case .elbowSet,.elbowRelease: value = view.isSide ? pose.elbow : nil
                case .setHeight,.releaseHeight:
                    guard let s = pose.points[.shoulder], let h = pose.points[.hip], let ball = clip.tracking.path[i] else { return nil }
                    let length = hypot((h.x-s.x)*pose.aspect,h.y-s.y)
                    guard length > 0.06 else { return nil }
                    value = 100 * Double(s.y - ball.center.y) / Double(length)
                default: return nil
                }
            }
            guard let value, value.isFinite else { return nil }
            return Reading(metric: metric, value: value, automatic: auto, samplingMS: spacing)
        }
    }
}

struct PlayerProfile: Codable, Identifiable {
    let id: UUID
    let name: String
    let view: Viewpoint
    let type: ShotType
    let hand: Hand
    var shots: [ShotSummary]
    init(name: String, shot: ShotSummary, id: UUID = UUID()) {
        self.id = id
        self.name = name
        view = shot.view
        hand = shot.hand
        type = shot.type
        shots = [shot]
    }
    func matches(_ shot: ShotSummary) -> Bool {
        shot.view == view && shot.type == type
    }
    func samples(for shot: ShotSummary) -> [ShotSummary] {
        guard matches(shot) else { return [] }
        return shots.filter { $0.id != shot.id && $0.hand == hand && matches($0) }
    }
}

struct Finding: Identifiable {
    let reading: Reading
    let target: Double
    let tolerance: Double
    let count: Int
    let hasAuto: Bool
    var id: Metric { reading.metric }
    var delta: Double { reading.value - target }
    var distance: Double { abs(delta)/tolerance }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count-1)/2]+sorted[sorted.count/2])/2
    }

    init?(_ reading: Reading, against samples: [ShotSummary]) {
        let refs = samples.compactMap { $0.reading(reading.metric) }
        guard !refs.isEmpty else { return nil }
        let mid = Self.median(refs.map { $0.value })
        let mad = Self.median(refs.map { abs($0.value-mid) })
        let floor: Double
        switch reading.metric.group {
        case .timing: floor = max(50, reading.samplingMS + (refs.map { $0.samplingMS }.max() ?? 0))
        case .body: floor = 8
        case .path: floor = 12
        }
        self.reading = reading
        target = mid
        tolerance = max(floor, 2*mad)
        count = refs.count
        hasAuto = reading.automatic || refs.contains { $0.automatic }
    }
}

struct Report {
    let rows: [Finding]
    var focus: [Finding] {
        Array(rows.filter { $0.distance > 1 }.sorted { $0.distance > $1.distance }.prefix(2))
    }
    init(shot: ShotSummary, profile: PlayerProfile?) {
        let samples = profile?.samples(for: shot) ?? []
        rows = shot.readings.compactMap { Finding($0, against: samples) }
    }
}
