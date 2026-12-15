import Foundation

enum MotionChannel: String, CaseIterable, Codable, Identifiable {
    case knee = "Knee opening", hip = "Hip rise", shoulder = "Upper arm raise"
    case elbow = "Elbow opening", wrist = "Wrist rise"
    var id: Self { self }
    var angular: Bool { self != .hip && self != .wrist }
    func value(_ p: Pose, torso: Double) -> Double? {
        switch self {
        case .knee: return p.knee
        case .hip: return p.points[.hip].map { -Double($0.y)/torso }
        case .shoulder: return p.angle(.hip,.shoulder,.elbow)
        case .elbow: return p.elbow
        case .wrist:
            guard let s = p.points[.shoulder], let w = p.points[.wrist] else { return nil }
            return Double(s.y-w.y)/torso
        }
    }
}

struct MotionPeak: Codable, Identifiable {
    let channel: MotionChannel
    let frame: Int
    let timeMS: Double
    let marginMS: Double
    var id: MotionChannel { channel }
}

struct Coordination: Codable {
    let durationMS: Double
    let peaks: [MotionPeak]

    func peak(_ channel: MotionChannel) -> MotionPeak? { peaks.first { $0.channel == channel } }

    init?(_ clip: Clip, hand: Hand, view: Viewpoint) {
        guard clip.isShot, !clip.uncertainShooter, view != .hands, let low = clip.marks[.dip], let end = clip.marks[.release],
              end-low >= 6 else { return nil }
        let frames = Array(clip.frames[low...end])
        let times = frames.map { ($0.seconds-frames[0].seconds)*1000 }
        guard let span = times.last, (180...1800).contains(span),
              zip(times,times.dropFirst()).allSatisfy({ $1 > $0 && $1-$0 <= 100.001 }) else { return nil }
        let poses = frames.map { $0.pose(hand) }
        let scales = poses.compactMap { p -> Double? in
            guard let s = p.points[.shoulder], let h = p.points[.hip] else { return nil }
            return hypot(Double(s.x-h.x)*p.aspect, Double(s.y-h.y))
        }.sorted()
        guard scales.count*2 >= poses.count, scales[scales.count/2] > 0.06 else { return nil }
        let scale = scales[scales.count/2]
        durationMS = span
        peaks = MotionChannel.allCases.compactMap { channel in
            guard view.isSide || !channel.angular else { return nil }
            return Self.estimate(channel, times: times, values: poses.map { channel.value($0, torso: scale) }, offset: low)
        }.sorted { $0.timeMS < $1.timeMS }
    }

    // Use real timestamps. Median filtering rejects one-frame jumps and
    // the two neighboring slopes must agree in direction at the peak.
    static func estimate(_ channel: MotionChannel, times: [Double], values: [Double?], offset: Int) -> MotionPeak? {
        let n = values.count
        guard n >= 7, times.count == n, values.compactMap({ $0 }).count*5 >= 4*n else { return nil }
        var filtered = values
        for i in 1..<(n-1) {
            if let x = values[i-1], let y = values[i], let z = values[i+1] {
                filtered[i] = [x,y,z].sorted()[1]
            }
        }
        let minimum = channel.angular ? 12.0 : 0.09
        var rates: [(index:Int, speed: Double)] = []
        for i in 1..<(n-1) {
            // Widen the slope window at higher frame rates. A repeated
            // decoded picture should not split one burst into two peaks.
            let first = i > 1 && times[i]-times[i-2] <= 81 ? i-2 : i-1
            let last = i+2 < n && times[i+2]-times[i] <= 81 ? i+2 : i+1
            guard filtered[first...last].allSatisfy({ $0 != nil }),
                  let a = filtered[first], let b = filtered[i], let c = filtered[last],
                  b > a, c > b else { continue }
            let u = (b-a)/(times[i]-times[first]), v = (c-b)/(times[last]-times[i])
            guard min(u,v) > max(u,v)*0.12 else { continue }
            rates.append((i,2*u*v/(u+v)))
        }
        guard let maxRate = rates.map({ $0.speed }).max(), maxRate*times[n-1] > minimum else { return nil }
        let crest = rates.filter { $0.speed >= 0.85*maxRate }.map { $0.index }
        guard let first = crest.first, let last = crest.last,
              last-first+1 == crest.count, times[last]-times[first] < times[n-1]*0.5 else { return nil }
        let before = filtered[0..<first].compactMap { $0 }.min()
        let after = filtered[(last+1)..<n].compactMap { $0 }.max()
        guard let before, let after, after-before >= minimum else { return nil }
        let middle = (times[first]+times[last])/2
        guard let i = crest.min(by: { abs(times[$0]-middle) < abs(times[$1]-middle) }) else { return nil }
        let lower = (times[first-1]+times[first])/2
        let upper = (times[last]+times[last+1])/2
        return MotionPeak(channel: channel, frame: offset+i, timeMS: times[i],
                          marginMS: max(times[i]-lower,upper-times[i]))
    }
}

enum PeakPair: String, CaseIterable, Identifiable {
    case hipWrist = "Hip → wrist"
    case kneeElbow = "Knee → elbow", hipElbow = "Hip → elbow"
    case shoulderElbow = "Upper arm → elbow", elbowWrist = "Elbow → wrist"
    var id: Self { self }
    var channels: (MotionChannel,MotionChannel) {
        switch self {
        case .hipWrist: return (.hip,.wrist)
        case .kneeElbow: return (.knee,.elbow)
        case .hipElbow: return (.hip,.elbow)
        case .shoulderElbow: return (.shoulder,.elbow)
        case .elbowWrist: return (.elbow,.wrist)
        }
    }
    func lag(_ sequence: Coordination) -> (ms: Double, margin: Double)? {
        guard let a = sequence.peak(channels.0), let b = sequence.peak(channels.1) else { return nil }
        return (b.timeMS-a.timeMS, a.marginMS+b.marginMS)
    }

    // Only compare pairs observed together in one attempt. Scale each
    // interval to the current low-to-release span before taking its median.
    func reference(_ samples: [ShotSummary], duration: Double) -> (ms: Double,count: Int)? {
        let scaled = samples.compactMap { sample -> Double? in
            guard let c = sample.coordination, c.durationMS > 0, let gap = lag(c),
                  abs(gap.ms) > gap.margin else { return nil }
            return gap.ms*duration/c.durationMS
        }.sorted()
        guard !scaled.isEmpty else { return nil }
        return ((scaled[(scaled.count-1)/2]+scaled[scaled.count/2])/2, scaled.count)
    }
}
