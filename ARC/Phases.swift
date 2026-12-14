import Foundation

/// Single-shot phase landmarks. Positions are measured from the top of the
/// upright frame. Avoid fixed FPS assumptions and never fill missing poses.
struct PhaseDetector {
    let frames: [Sample]
    let hand: Hand
    let path: [Int:Ball]

    private func pose(_ i: Int) -> Pose { frames[i].pose(hand) }
    private func time(_ i: Int) -> Double { frames[i].seconds }
    private func near(_ i: Int, _ j: Int) -> Bool { abs(time(i)-time(j)) <= 0.09 }
    private func window(_ anchor: Int, _ before: Double, _ after: Double) -> [Int] {
        frames.indices.filter { (-before...after).contains(time($0)-time(anchor)) }
    }

    private func held(_ i: Int) -> Bool {
        guard let ball = path[i], let wrist = pose(i).points[.wrist] else { return false }
        return ball.distance(to: wrist, aspect: pose(i).aspect) <= 2.5*ball.radius
    }

    private func torso(_ i: Int) -> Double? {
        let p = pose(i)
        guard let s = p.points[.shoulder], let h = p.points[.hip] else { return nil }
        let length = hypot((h.x-s.x)*p.aspect,h.y-s.y)
        return length > 0.06 ? length : nil
    }

    func detect(anchors: [Moment:Int]) -> [Moment:Int] {
        guard let anchor = anchors[.lift] ?? anchors[.release] else { return anchors }
        var marks = anchors
        let scales = window(anchor,0.4,0.4).compactMap(torso).sorted()
        guard scales.count >= 3 else { return marks }
        let scale = scales[scales.count/2]
        if let lift = marks[.lift] {
            load(lift: lift, scale: scale, into: &marks)
            preparation(lift: lift, scale: scale, into: &marks)
        }
        if let release = marks[.release] {
            arm(release: release, scale: scale, into: &marks)
            jump(release: release, scale: scale, into: &marks)
        }
        return marks
    }

    private func preparation(lift: Int, scale: Double, into marks: inout [Moment:Int]) {
        let start = min(lift,marks[.down] ?? lift,marks[.dip] ?? lift)
        for i in window(start,0.75,0).reversed() where i < start && i >= 2 {
            guard held(i), held(i-1), held(i-2), near(i,i-1), near(i-1,i-2),
                  let ball = path[i], let earlier = path[i-2],
                  let a = pose(i).points[.hip], let b = pose(i-2).points[.hip],
                  abs(a.y-b.y) < 0.06*scale,
                  ball.distance(to: earlier.center, aspect: pose(i).aspect) < 0.055*scale else { continue }
            marks[.ready] = i
            return
        }
    }

    // Detect a reversal in the hip track with visible loading and recovery.
    // Allow the hips to finish descending while the ball is already rising.
    private func load(lift: Int, scale: Double, into marks: inout [Moment:Int]) {
        let limit = marks[.release] ?? frames.count
        func y(_ i: Int) -> Double? { pose(i).points[.hip].map { Double($0.y) } }
        let range = window(lift,0.42,0.30).filter { $0 < limit && y($0) != nil }
        // A previous catch can be lower than the dip. Restrict candidates
        // to local reversals with visible recovery towards release.
        let turns = range.filter { i in
            guard i > 0, i+1 < limit, let h = y(i), let a = y(i-1), let b = y(i+1) else { return false }
            return h >= a && h >= b && window(i,0,0.40).contains { j in
                j < limit && h-(y(j) ?? h) >= 0.085*scale
            }
        }
        guard let low = turns.max(by: { y($0)! < y($1)! }), let depth = y(low),
              low > 1, low+2 < limit,
              let a = y(low-1), let b = y(low+1), near(low,low-1), near(low,low+1),
              depth-max(a,b) < 0.13*scale else { return }
        let before = window(low,0.75,0).filter { $0 < low }
        let after = window(low,0,0.40).filter { $0 > low && $0 < limit }
        guard let start = before.last(where: { i in
            guard let h = y(i) else { return false }
            let sustained = (i..<low).filter { j in
                guard let cur = y(j), let next = y(j+1) else { return false }
                return next > cur
            }.count >= 3
            return depth-h >= (sustained ? 0.06 : 0.095)*scale
        }), let end = after.first(where: { i in
            guard let h = y(i) else { return false }
            return depth-h >= 0.085*scale
        }), (start..<end).allSatisfy({ near($0,$0+1) && y($0) != nil }),
              end-start >= 4 else { return }
        marks[.dip] = low
        var base = start
        for i in before.reversed() where i < start {
            guard near(i,i+1), let h = y(i), h <= y(base)!+0.04*scale else { break }
            if h < y(base)! { base = i }
        }
        if let down = (base..<low).first(where: { i in
            guard i > 0, i+1 <= low, let h = y(i), let next = y(i+1) else { return false }
            return h-y(base)! > 0.018*scale && next > h
        }) { marks[.down] = down }
        if let drive = (low+1...end).first(where: { depth-y($0)! > 0.018*scale }) {
            marks[.drive] = drive
        }
    }

    private func arm(release: Int, scale: Double, into marks: inout [Moment:Int]) {
        let lift = marks[.lift] ?? -1
        // Last bent position near the shoulder before sustained extension.
        let candidates = window(release,0.5,0).filter { $0 > lift && $0+2 < release }
        for i in candidates.reversed() {
            guard held(i), let s = pose(i).points[.shoulder], let ball = path[i],
                  ball.center.y < s.y + 0.09*scale, let angle = pose(i).elbow,
                  angle < 145, let next = pose(i+1).elbow, let later = pose(i+2).elbow,
                  near(i,i+1), near(i+1,i+2), next > angle+2, later > next+1,
                  let high = (i+2...release).compactMap({ pose($0).elbow }).max(),
                  high-angle > 20 else { continue }
            if i > 0, let previous = pose(i-1).elbow, previous < angle-2, held(i-1),
               let prev = path[i-1], prev.center.y < s.y + 0.09*scale { continue }
            marks[.set] = i
            marks[.extensionStart] = i+1
            break
        }
        func extended(_ i: Int) -> Bool {
            guard let w = pose(i).points[.wrist], let s = pose(i).points[.shoulder],
                  let elbow = pose(i).elbow else { return false }
            return elbow > 145 && s.y-w.y > 0.30*scale
        }
        for i in window(release,0,0.40) where i > release && i+1 < frames.count {
            if extended(i), extended(i+1), near(i,i+1) {
                marks[.follow] = i
                break
            }
        }
    }

    private func jump(release: Int, scale: Double, into marks: inout [Moment:Int]) {
        guard let low = marks[.dip] ?? marks[.lift] else { return }
        let drive = marks[.drive] ?? low
        // Both ankles must clear their respective baselines. Ankle heights
        // are proxies for foot contact, not a measurement of the floor plane.
        func feet(_ i: Int) -> (Double,Double)? {
            guard let l = frames[i].left.points[.ankle], let r = frames[i].right.points[.ankle] else { return nil }
            return (Double(l.y),Double(r.y))
        }
        let ground = window(low,0.20,0).compactMap(feet)
        guard ground.count >= 3 else { return }
        let l = ground.map { $0.0 }.sorted()[ground.count/2]
        let r = ground.map { $0.1 }.sorted()[ground.count/2]
        func clearance(_ i: Int) -> Double? {
            guard let (a,b) = feet(i) else { return nil }
            return min(l-a,r-b)/scale
        }
        guard let off = window(release,0.55,0.12).first(where: { i in
            guard i > drive, i+2 < frames.count, let before = clearance(i-1), before <= 0.10,
                  near(i-1,i), near(i,i+1), near(i+1,i+2) else { return false }
            return (i...i+2).allSatisfy { (clearance($0) ?? 0) > 0.10 }
        }) else { return }
        marks[.takeoff] = off
        let flight = window(off,0,0.95)
        for i in flight where i > max(release,off+2) && i+1 < frames.count {
            guard let last = clearance(i-1), let now = clearance(i), let next = clearance(i+1),
                  near(i-1,i), near(i,i+1), last > 0.07, now <= 0.07, next <= 0.09 else { continue }
            marks[.landing] = i
            break
        }
        let airborne = flight.filter { $0 < (marks[.landing] ?? frames.count) && (clearance($0) ?? 0) > 0.07 }
        func hip(_ i: Int) -> Double? { pose(i).points[.hip].map { Double($0.y) } }
        guard let peak = airborne.filter({ hip($0) != nil }).min(by: { hip($0)! < hip($1)! }),
              peak > off, let h = hip(peak), let up = hip(off), up-h > scale*0.04,
              airborne.contains(where: { $0 > peak && (hip($0) ?? h)-h > scale*0.04 }) else { return }
        marks[.apex] = peak
    }
}

extension PhaseDetector {
    /// Locate wrist braking after a bent-to-extended reach. A wrist peak alone
    /// is never sufficient evidence for an automatic shot marker.
    func reach() -> Int? {
        for i in frames.indices {
            guard let unit = torso(i), let w = pose(i).points[.wrist],
                  let s = pose(i).points[.shoulder], let elbow = pose(i).elbow,
                  s.y-w.y > 0.50*unit, elbow > 90 else { continue }
            let lead = window(i,0.30,0).filter { $0 < i }
            let tail = window(i,0,0.14).filter { $0 > i }
            let nearby = window(i,0.09,0.09).compactMap { pose($0).points[.wrist]?.y }
            guard nearby.count >= 3, nearby.min() == w.y,
                  lead.contains(where: { j in
                      guard let prior = pose(j).points[.wrist], let angle = pose(j).elbow else { return false }
                      return prior.y-w.y > 0.45*unit && elbow-angle > 20
                  }),
                  tail.filter({ j in
                      guard let wrist = pose(j).points[.wrist], let shoulder = pose(j).points[.shoulder] else { return false }
                      return shoulder.y-wrist.y > 0.35*unit
                  }).count >= 2 else { continue }
            return i
        }
        return nil
    }

    /// A held ball must be visible on the way up. Find two observed, rising
    /// boxes separating from the wrist, even if the global path followed a
    /// hand or a bystander instead. Never treat a Kalman forecast as a box.
    func flight(at peak: Int) -> [(Int,Ball)]? {
        guard let unit = torso(peak), let wrist = pose(peak).points[.wrist] else { return nil }
        let recent = window(peak,0.32,0).filter { $0 < peak && held($0) }
        guard recent.count >= 3, let last = recent.last, time(peak)-time(last) <= 0.14 else { return nil }
        let aspect = pose(peak).aspect
        var best: [(Int,Ball)]?
        var score = -Double.infinity
        let span = window(peak,0.04,0.14)
        for i in span {
            guard let wi = pose(i).points[.wrist] else { continue }
            for a in frames[i].candidates {
                let start = a.distance(to: wi, aspect: aspect)
                guard (0.11...0.33).contains(a.radius/unit),
                      start > 1.9*a.radius, start < 1.15*unit, wi.y-a.center.y > 0.26*unit else { continue }
                for j in span where j > i && near(i,j) {
                    guard let wj = pose(j).points[.wrist] else { continue }
                    for b in frames[j].candidates {
                        let gap = b.distance(to: wj,aspect: aspect)
                        let travel = a.distance(to: b.center,aspect: aspect)
                        let rise = a.center.y - b.center.y
                        guard (0.11...0.33).contains(b.radius/unit),
                              (0.62...1.6).contains(b.radius/a.radius),
                              gap > max(0.63*unit,start+0.15*unit), rise > 0.15*unit,
                              rise > 0.4*travel, travel < 1.1*unit,
                              b.center.y < wrist.y-0.48*unit else { continue }
                        let dx = (a.center.x-wrist.x)*aspect, dy = a.center.y-wrist.y
                        let alignment = (dx*(b.center.x-a.center.x)*aspect-dy*rise)/(hypot(dx,dy)*travel)
                        guard alignment > 0.55 else { continue }
                        let value = a.quality+b.quality+alignment-abs(time(i)-time(peak))*8
                        if value > score { score = value; best = [(i,a),(j,b)] }
                    }
                }
            }
        }
        return best
    }

    /// Recover the start of the gather across short ball occlusions. The wrist
    /// must accelerate from below the shoulder and the observed ball must rise.
    func gather(before release: Int) -> Int? {
        guard let unit = torso(release) else { return nil }
        let lead = window(release,0.8,0).filter { $0 < release }
        for i in lead.reversed() {
            guard i > 0, near(i,i-1), let prior = pose(i-1).points[.wrist],
                  let now = pose(i).points[.wrist], let shoulder = pose(i).points[.shoulder],
                  prior.y-shoulder.y > 0.25*unit, prior.y-now.y > 0.03*unit else { continue }
            let before = window(i-1,0.10,0).compactMap { pose($0).points[.wrist]?.y }
            guard before.count >= 2, prior.y >= before.max()! - 0.045*unit else { continue }
            let early = window(i,0.10,0.04).filter(held)
            let after = window(i,0,0.24).filter { $0 < release && held($0) }
            guard let bottom = early.compactMap({ path[$0]?.center.y }).max(), after.count >= 3,
                  let high = after.compactMap({ path[$0]?.center.y }).min(),
                  bottom-high > 0.45*unit,
                  after.contains(where: { prior.y-(pose($0).points[.wrist]?.y ?? prior.y) > 0.45*unit }) else { continue }
            return i
        }
        return nil
    }
}
