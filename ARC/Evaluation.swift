import Foundation

enum ShotType: String, CaseIterable, Identifiable, Codable {
    case practice = "Form shot", freeThrow = "Free throw", threePoint = "Three-pointer"
    case catchShoot = "Catch & shoot", pullUp = "Pull-up"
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
    // Nil for an ambiguous frame or a legacy snapshot. No interpolation.
    var sensitivity: Double? = nil
    var cycleMS: Double? = nil
    var assisted: Bool? = nil
}

extension Clip {
    // A lift with no release can also be a pass. Derived landmarks may
    // depend on the same uncertain anchor even if both endpoints look stable.
    var needsTimingReview: Bool {
        marks[.release] == nil || !automatic.isDisjoint(with: tracking.assisted)
    }
}

struct ShotSummary: Codable, Identifiable {
    let id: UUID
    let hand: Hand
    let view: Viewpoint
    let type: ShotType
    let readings: [Reading]
    let coordination: Coordination?
    func reading(_ metric: Metric) -> Reading? { readings.first { $0.metric == metric } }

    init(_ clip: Clip, hand: Hand, view: Viewpoint, type: ShotType) {
        self.id = clip.id
        self.hand = hand
        self.view = view
        self.type = type
        let pending = clip.needsTimingReview ? clip.automatic : []
        coordination = clip.needsTimingReview ? nil : Coordination(clip, hand: hand, view: view)
        readings = Metric.allCases.compactMap { metric in
            guard view != .hands, let i = clip.marks[metric.event] else { return nil }
            let auto = clip.automatic.contains(metric.event)
            if let (start,end) = metric.interval {
                guard let j = clip.marks[start], let delta = clip.milliseconds(from: start, to: end) else { return nil }
                let gaps = [i,j].map { k in
                    [k-1,k+1].compactMap { n -> Double? in
                        guard clip.frames.indices.contains(n) else { return nil }
                        return abs(clip.frames[k].seconds-clip.frames[n].seconds)*1000
                    }
                }
                let largest = gaps.flatMap { $0 }.max() ?? 0
                // Each endpoint can be rounded by half a local sample interval.
                let radius = gaps.reduce(0.0) { $0 + ($1.max() ?? 0)/2 }
                let supported = gaps.allSatisfy { $0.count == 2 } && largest <= 100.001
                var cycle: Double?
                if metric != .apexOffset, !clip.needsTimingReview,
                   let down = clip.marks[.down], let release = clip.marks[.release],
                   let duration = clip.milliseconds(from: .down, to: .release),
                   duration >= 250, down > 0, release+1 < clip.frames.count,
                   (down-1...release).allSatisfy({ clip.frames[$0+1].seconds-clip.frames[$0].seconds <= 0.100001 }) {
                    cycle = Double(duration)
                }
                let assisted = pending.contains(start) || pending.contains(end)
                return Reading(metric: metric, value: Double(delta), automatic: auto || clip.automatic.contains(start),
                               samplingMS: largest, sensitivity: supported && !assisted ? radius : nil,
                               cycleMS: cycle, assisted: assisted)
            }
            func measure(_ index: Int) -> Double? {
                let pose = clip.frames[index].pose(hand)
                switch metric {
                case .knee: return view.isSide ? pose.knee : nil
                case .hip: return view.isSide ? pose.angle(.shoulder,.hip,.knee) : nil
                case .elbowSet,.elbowRelease: return view.isSide ? pose.elbow : nil
                case .setHeight,.releaseHeight:
                    guard let s = pose.points[.shoulder], let h = pose.points[.hip], let ball = clip.tracking.path[index] else { return nil }
                    let length = hypot((h.x-s.x)*pose.aspect,h.y-s.y)
                    guard length > 0.06 else { return nil }
                    return 100 * Double(s.y - ball.center.y) / Double(length)
                default: return nil
                }
            }
            guard let value = measure(i), value.isFinite else { return nil }
            let changes = [i-1,i+1].compactMap { n -> Double? in
                guard clip.frames.indices.contains(n),
                      abs(clip.frames[n].seconds-clip.frames[i].seconds) <= 0.100001,
                      let adjacent = measure(n), adjacent.isFinite else { return nil }
                return value-adjacent
            }
            // A narrow peak with both neighbors far on the same side is too
            // sensitive to a single pose estimate to support a coaching cue.
            let limit: Double = metric.group == .path ? 24 : 16
            let spike = changes.count == 2 && changes[0]*changes[1] > 0 && changes.allSatisfy { abs($0) > limit }
            let assisted = pending.contains(metric.event)
            return Reading(metric: metric, value: value, automatic: auto, samplingMS: 0,
                           sensitivity: changes.count == 2 && !spike && !assisted ? changes.map(abs).max() : nil,
                           assisted: assisted)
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

enum Evidence: String {
    case uncertain = "Check neighboring frames"
    case within = "Within review band"
    case single = "Single-shot difference"
    case pace = "Similar timing at matched pace"
    case reversal = "Direction changes at matched pace"
    case variable = "Mixed across shots"
    case repeated = "Repeated difference"
}

extension Metric {
    var markers: Set<Moment> {
        if let (a,b) = interval { return [a,b] }
        return [event]
    }
}

struct Finding: Identifiable {
    let reading: Reading
    let target: Double
    let tolerance: Double
    let count: Int
    let hasAuto: Bool
    let evidence: Evidence
    let support: Int
    let attempts: Int
    let usableRefs: Int
    let personalMedian: Double
    let paceDelta: Double?
    var id: Metric { reading.metric }
    var delta: Double { reading.value - target }
    var distance: Double { abs(delta)/tolerance }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count-1)/2]+sorted[sorted.count/2])/2
    }

    init?(_ reading: Reading, against samples: [ShotSummary], history: [ShotSummary]) {
        let refs = samples.compactMap { $0.reading(reading.metric) }
        guard !refs.isEmpty else { return nil }
        let reliable = refs.filter { $0.sensitivity != nil }
        let baseline = reliable.isEmpty ? refs : reliable
        let mid = Self.median(baseline.map { $0.value })
        let spread = Self.median(baseline.map { abs($0.value-mid) })
        let resolution = reliable.isEmpty ? 0 : Self.median(reliable.compactMap { $0.sensitivity })
        let minimum: Double
        switch reading.metric.group {
        case .timing: minimum = 50
        case .body: minimum = 8
        case .path: minimum = 12
        }
        // Use a separate band for each shot. A dropped frame in one attempt
        // must not suppress evidence from unrelated attempts.
        func band(_ r: Reading) -> Double {
            max(minimum, 2*spread, (r.sensitivity ?? r.samplingMS) + resolution)
        }
        let own = ([reading] + history.compactMap { $0.reading(reading.metric) })
            .filter { $0.sensitivity != nil }
        let direction = reading.value >= mid ? 1.0 : -1.0
        self.reading = reading
        target = mid
        tolerance = band(reading)
        count = baseline.count
        usableRefs = reliable.count
        hasAuto = reading.automatic || baseline.contains { $0.automatic } || own.contains { $0.automatic }
        attempts = own.count
        personalMedian = own.isEmpty ? reading.value : Self.median(own.map { $0.value })
        // Preserve the original millisecond differences. Match each shot to
        // its own dip-to-release duration before comparing phase placement.
        // Ratios are paired within a shot, never ratios of two group medians.
        let cycles = reliable.compactMap { $0.cycleMS }
        let paired = !cycles.isEmpty && cycles.count == reliable.count && cycles.allSatisfy { $0 > 0 }
        let refDuration = paired ? Self.median(cycles) : 0
        let ratio = paired ? Self.median(zip(reliable,cycles).map { $0.0.value/$0.1 }) : 0
        func adjusted(_ item: Reading) -> Double? {
            guard paired, let duration = item.cycleMS, duration > 0,
                  abs(duration-refDuration) > band(item) else { return nil }
            return item.value-ratio*duration
        }
        paceDelta = adjusted(reading)
        let matches = own.filter { item in
            let raw = item.value-mid
            return raw*direction > band(item) && (adjusted(item) ?? raw)*direction > band(item)
        }.count
        support = matches
        if reading.sensitivity == nil || reliable.isEmpty {
            evidence = .uncertain
        } else if abs(reading.value-mid) <= tolerance {
            evidence = .within
        } else if let paceDelta, abs(paceDelta) <= tolerance {
            evidence = .pace
        } else if let paceDelta, paceDelta*direction < 0 {
            evidence = .reversal
        } else if own.count < 3 {
            evidence = .single
        } else if matches >= 3 && matches*4 >= own.count*3 {
            evidence = .repeated
        } else {
            evidence = .variable
        }
    }
}

struct Report {
    let rows: [Finding]
    let focus: [Finding]
    let historyCount: Int

    init(shot: ShotSummary, profile: PlayerProfile?, history: PlayerProfile? = nil) {
        var used: Set<UUID> = [shot.id]
        let samples = (profile?.samples(for: shot) ?? []).filter { used.insert($0.id).inserted }
        let past = (history?.hand == shot.hand ? history?.samples(for: shot) ?? [] : [])
            .filter { used.insert($0.id).inserted }
        historyCount = past.count
        rows = shot.readings.compactMap { Finding($0, against: samples, history: past) }
        // Prefer repeatable differences. Two intervals sharing a marker can be
        // explained by one edit, so only one becomes a headline.
        let ranked = rows.filter { $0.evidence == .repeated || $0.evidence == .single }.sorted {
            if $0.evidence != $1.evidence { return $0.evidence == .repeated }
            let left = ($0.distance*10).rounded()
            let right = ($1.distance*10).rounded()
            if left != right { return left > right }
            if $0.id == .liftOffset || $1.id == .liftOffset { return $0.id == .liftOffset && $1.id != .liftOffset }
            return $0.id.rawValue < $1.id.rawValue
        }
        var picked: [Finding] = []
        for item in ranked {
            if picked.contains(where: { !$0.id.markers.isDisjoint(with: item.id.markers) }) { continue }
            picked.append(item)
            if picked.count == 2 { break }
        }
        focus = picked
    }
}
