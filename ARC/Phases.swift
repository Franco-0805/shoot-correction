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
        // A repeated video frame during the run-up can look like a
        // reversal. Prefer turns preceded by a measurable local descent.
        let loaded = turns.filter { i in
            window(i,0.22,0).contains { j in
                guard j < i, let prior = y(j), let bottom = y(i) else { return false }
                return bottom-prior >= 0.06*scale
            }
        }
        guard let low = (loaded.isEmpty ? turns : loaded).max(by: { y($0)! < y($1)! }), let depth = y(low),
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

    /// Heel rise can precede toe lift. Only refine a detected jump when the
    /// shoe edges stay level despite rising ankles and then visibly lift.
    private func toeLift(after off: Int, scale: Double, end: Int) -> Int? {
        func soles(_ i: Int) -> (Double,Double)? {
            guard let l = frames[i].left.points[.ankle], let r = frames[i].right.points[.ankle],
                  let image = Basketball(frames[i].jpeg),
                  let a = image.sole(below: l,torso: scale), let b = image.sole(below: r,torso: scale)
                else { return nil }
            return (a,b)
        }
        let ground = window(off,0.23,0).filter { $0 < off }.compactMap(soles)
        guard ground.count >= 3 else { return nil }
        let l = ground.map { $0.0 }.sorted()[ground.count/2]
        let r = ground.map { $0.1 }.sorted()[ground.count/2]
        guard ground.filter({ abs(l-$0.0) < 0.045*scale && abs(r-$0.1) < 0.045*scale }).count >= 3,
              let initial = soles(off), abs(l-initial.0) < 0.045*scale,
              abs(r-initial.1) < 0.045*scale else { return nil }
        var lifted: Int?
        for i in window(off,0,0.20) where i > off && i < end {
            guard near(i-1,i), let pair = soles(i) else { return nil }
            let a = (l-pair.0)/scale, b = (r-pair.1)/scale
            guard min(a,b) > -0.06 else { return nil }
            if min(a,b) >= 0 && a+b >= 0.08 {
                if let lifted { return lifted }
                lifted = i
            } else {
                lifted = nil
            }
        }
        return nil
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
        // If a full hip reversal is unavailable, the gather may still
        // include a step. Estimate the floor near the lowest observed hip
        // with a pair of ankles, without inventing a dip marker.
        var stance = low
        if marks[.dip] == nil {
            let supported = window(low,0,0.30).filter {
                $0 < release && feet($0) != nil && pose($0).points[.hip] != nil
            }
            if supported.count >= 3, let deepest = supported.max(by: {
                pose($0).points[.hip]!.y < pose($1).points[.hip]!.y
            }) { stance = deepest }
        }
        let ground = window(stance,0.20,0).compactMap(feet)
        guard ground.count >= 3 else { return }
        let l = ground.map { $0.0 }.sorted()[ground.count/2]
        let r = ground.map { $0.1 }.sorted()[ground.count/2]
        func clearance(_ i: Int) -> Double? {
            guard let (a,b) = feet(i) else { return nil }
            return min(l-a,r-b)/scale
        }
        guard let off = window(release,0.55,0.12).first(where: { i in
            guard i > max(drive,stance), i+2 < frames.count, let before = clearance(i-1), before <= 0.10,
                  near(i-1,i), (clearance(i) ?? 0) > 0.10 else { return false }
            // A single missing pair of ankles after takeoff is tolerable.
            // Require three observed airborne pairs, including the transition.
            let observed = window(i,0,0.18).filter { clearance($0) != nil }.prefix(3)
            guard observed.count == 3, let last = observed.last, last-i <= 3,
                  zip(observed, observed.dropFirst()).allSatisfy({ near($0,$1) }) else { return false }
            return observed.allSatisfy { (clearance($0) ?? 0) > 0.10 }
        }) else { return }
        marks[.takeoff] = off
        let flight = window(off,0,0.95)
        for i in flight where i > max(release,off+2) && i+1 < frames.count {
            // A missing frame before the transition may be skipped, but the
            // contact candidate and its confirmation must both be observed.
            let prior = clearance(i-1) != nil ? i-1 : i-2
            guard near(prior,i), near(i,i+1), let last = clearance(prior),
                  let now = clearance(i), let next = clearance(i+1),
                  last > 0.07, now <= 0.07, next <= 0.09,
                  let initial = feet(i) else { continue }
            // On running shots the landing plane can differ from the plant
            // plane. If BOTH ankles keep dropping substantially, wait for
            // the first supported slowdown instead of using the crossing.
            var contact = i
            var drop = 0.0
            for j in window(i,0,0.30) where j > i {
                // Extend only a sustained descent. Do not include another
                // step after the ankles have already settled.
                if time(j)-time(i) > 0.17 && (drop <= 0.18 || time(j)-time(contact) > 0.09) { break }
                guard near(j-1,j), let pair = feet(j) else { break }
                let descent = min(pair.0-initial.0,pair.1-initial.1)/scale
                if descent < drop-0.06 { break }
                if descent > drop {
                    drop = descent
                    contact = j
                }
            }
            if drop > 0.18 {
                guard contact+1 < frames.count, near(contact,contact+1),
                      let after = feet(contact+1),
                      abs(min(after.0-initial.0,after.1-initial.1)/scale-drop) <= 0.09 else { continue }
                // Choose the start of the settled band, before the knees
                // finish absorbing the landing.
                marks[.landing] = (i...contact).first { j in
                    guard let pair = feet(j) else { return false }
                    return min(pair.0-initial.0,pair.1-initial.1)/scale >= drop-0.10
                }
            } else {
                marks[.landing] = i
            }
            break
        }
        if marks[.dip] == nil, let takeoff = toeLift(after: off, scale: scale, end: marks[.landing] ?? frames.count) {
            marks[.takeoff] = takeoff
        }
        let start = marks[.takeoff] ?? off
        let airborne = flight.filter {
            $0 >= start && $0 < (marks[.landing] ?? frames.count) && (clearance($0) ?? 0) > 0.07
        }
        func hip(_ i: Int) -> Double? { pose(i).points[.hip].map { Double($0.y) } }
        guard let peak = airborne.filter({ hip($0) != nil }).min(by: { hip($0)! < hip($1)! }),
              peak > start, let h = hip(peak), let up = hip(start), up-h > scale*0.04,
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

extension PhaseDetector {
    /// A side view can hide the shooting wrist behind the guide hand. Either
    /// visible wrist may support possession. Never substitute it in joint angles.
    func profileShot() -> (lift: Int?, release: Int, confirmed: Int)? {
        let aspect = frames.first?.right.aspect ?? 1
        func body(_ i: Int) -> BodyCandidate {
            BodyCandidate(left: frames[i].left, right: frames[i].right)
        }
        func gap(_ i: Int, _ ball: Ball) -> Double? {
            [frames[i].left,frames[i].right].compactMap {
                $0.points[.wrist].map { ball.distance(to: $0, aspect: aspect) }
            }.min()
        }
        let indices = path.keys.sorted()
        guard indices.count >= 8 else { return nil }
        for n in 6..<(indices.count-1) {
            let a = indices[n-1], b = indices[n], c = indices[n+1]
            guard time(c)-time(a) < 0.115, near(a,b), near(b,c),
                  let prior = path[a], let ball = path[b], let next = path[c],
                  let shoulder = body(b).midpoint(.shoulder) ?? body(a).midpoint(.shoulder) else { continue }
            let lead = window(b,0.42,0).filter { $0 < b }
            let sizes = lead.compactMap { body($0).size }.sorted()
            guard sizes.count >= 5 else { continue }
            let unit = sizes[sizes.count/2]
            let radii = [prior.radius,ball.radius,next.radius].sorted()
            let radius = radii[1]
            guard radii[0] >= 0.1*unit, radii[2] <= 0.34*unit, radii[2] <= 1.75*radii[0],
                  shoulder.y-ball.center.y > 1.1*unit,
                  ball.distance(to: shoulder, aspect: aspect) > 1.26*unit,
                  next.distance(to: shoulder, aspect: aspect) > 1.52*unit,
                  let separation = gap(b,ball), separation > 2.5*radius else { continue }
            let rise = prior.center.y-ball.center.y, further = ball.center.y-next.center.y
            let dx = (ball.center.x-prior.center.x)*aspect
            let dx2 = (next.center.x-ball.center.x)*aspect
            let speed = hypot(dx,rise), speed2 = hypot(dx2,further)
            guard rise > 0.5*radius, further > 0.5*radius, rise+further > 0.41*unit,
                  (dx*dx2+rise*further) > 0.65*speed*speed2,
                  rise+further > 0.5*(speed+speed2),
                  gap(c,next).map({ $0 > separation+0.20*radius }) ?? true else { continue }
            // Reject a high fake, a disconnected background object or a catch.
            let recent = lead.filter { i in
                guard let p = path[i], let d = gap(i,p) else { return false }
                return d < 2.65*p.radius
            }
            let returning = window(b,0,0.16).contains { i in
                guard i > c, let p = path[i], let d = gap(i,p) else { return false }
                return d < 2.5*p.radius && p.center.y < shoulder.y
            }
            // The guide wrist may fall behind the ball before the far hand
            // releases it. Require a high wrist visible in both adjacent
            // frames and growing separation from that same wrist.
            let highWrist = Hand.allCases.contains { side in
                guard let start = frames[a].pose(side).points[.wrist],
                      let end = frames[b].pose(side).points[.wrist],
                      shoulder.y-end.y > 0.40*unit else { return false }
                let gapBefore = prior.distance(to: start, aspect: aspect)
                return gapBefore < 3.25*radius && separation-gapBefore > 0.4*radius
            }
            guard !returning, highWrist, recent.count >= 3, let last = recent.last,
                  time(b)-time(last) <= 0.26,
                  recent.contains(where: { (path[$0]?.center.y ?? 0)-ball.center.y > 0.65*unit }) else { continue }
            let climb = indices.prefix(n).filter { time(b)-time($0) <= 0.36 }
            guard climb.count >= 6,
                  zip(climb,climb.dropFirst()).allSatisfy({ i,j in
                      near(i,j) && path[j]!.center.y-path[i]!.center.y < 0.18*unit
                  }) else { continue }

            // Work back to the last low hold. Require wrist support there and
            // a sustained rise. Release can stand on its own when lift is hidden.
            let held = indices.prefix(n).filter { i in
                let dt = time(b)-time(i)
                guard (0.15...0.85).contains(dt), let p = path[i], let d = gap(i,p),
                      let s = body(i).midpoint(.shoulder) else { return false }
                return d < 2.6*p.radius && p.center.y >= s.y-0.2*unit
            }
            var lift: Int?
            if let low = held.max(by: { path[$0]!.center.y < path[$1]!.center.y }) {
                let base = path[low]!.center.y
                // A set shot can start slowly. End the search at a higher
                // observed hold, rather than requiring a fixed lifting speed.
                let rising = indices.filter { $0 > low && $0 < b && time($0)-time(low) <= 0.45 }
                if let end = rising.first(where: { i in
                    guard let p = path[i], let d = gap(i,p) else { return false }
                    return base-p.center.y > 0.5*unit && d < 2.65*p.radius
                }) {
                    let ascent = rising.prefix { $0 <= end }
                    if ascent.count >= 3,
                       zip([low] + ascent, ascent).allSatisfy({ near($0,$1) }),
                       ascent.allSatisfy({ path[$0]!.center.y <= base+0.18*unit }) {
                        lift = ascent.first { base-path[$0]!.center.y >= 0.12*unit }
                    }
                }
            }
            return (lift,b,c)
        }
        return nil
    }
}

extension PhaseDetector {
    /// Near the rim a rising ball may leave the frame before the wrist
    /// reaches its peak. Search observations around the hand, independently
    /// of the best full-length track (which may follow a second ball).
    func upwardExit() -> (release: Int, observations: [Int:Ball])? {
        let sizes = frames.indices.compactMap(torso).sorted()
        guard sizes.count >= 8 else { return nil }
        let unit = sizes[sizes.count/2]
        func wrist(_ i: Int) -> CGPoint? { pose(i).points[.wrist] }
        func gap(_ i: Int, _ ball: Ball) -> Double {
            wrist(i).map { ball.distance(to: $0, aspect: pose(i).aspect) } ?? .infinity
        }
        func high(_ i: Int) -> Bool {
            guard let w = wrist(i), let s = pose(i).points[.shoulder] else { return false }
            return s.y-w.y > 0.58*unit
        }
        let options = frames.map { f in
            f.candidates.filter { (0.11...0.31).contains($0.radius/unit) }
        }
        // Trace backward from the hand. The guide hand can help locate
        // a low hold, but only the shooting wrist can establish separation.
        func possession(endingAt b: Int, launch: Ball) -> [Int:Ball]? {
            var observed = [b:launch]
            var last = b, later = launch
            for i in window(b,0.65,0).reversed() where i < b {
                guard near(i,last) else { break }
                let dt = time(last)-time(i)
                let body = BodyCandidate(left: frames[i].left, right: frames[i].right)
                let center = high(i) ? wrist(i) : body.midpoint(.wrist)
                var best: Ball?
                var cost = Double.infinity
                for ball in options[i] {
                    let distance = ball.distance(to: later.center, aspect: pose(i).aspect)
                    guard distance < (0.23+10*dt)*unit,
                          ball.center.y > later.center.y-0.20*unit,
                          (0.55...1.85).contains(ball.radius/later.radius) else { continue }
                    let handGap = center.map { ball.distance(to: $0, aspect: pose(i).aspect) } ?? 0.5*unit
                    guard handGap <= 0.58*unit else { continue }
                    let value = (distance+handGap)/unit + 0.25*abs(log(ball.radius/later.radius))
                        - 0.14*ball.quality + (ball.source == .patch ? 0.38 : 0)
                    if value < cost { cost = value; best = ball }
                }
                if let best {
                    observed[i] = best
                    last = i
                    later = best
                }
            }
            let held = observed.filter { i,ball in i < b && gap(i,ball) <= 2.5*ball.radius }
            guard held.count >= 5, let contact = held.keys.max(), near(contact,b),
                  let prior = held[contact], gap(b,launch)-gap(contact,prior) > 0.07*unit,
                  prior.center.y > launch.center.y+0.06*unit,
                  held.values.contains(where: { $0.center.y-launch.center.y > 0.88*unit }),
                  held.values.filter({ $0.source != .patch }).count >= 2 else { return nil }
            return observed
        }

        for b in frames.indices where b > 3 && b+1 < frames.count && high(b) {
            guard let w = wrist(b),
                  let shoulder = pose(b).points[.shoulder],
                  window(b,0,0.18).filter(high).count >= 3 else { continue }
            for launch in options[b] {
                let firstGap = gap(b,launch)
                guard launch.center.y < 0.20, shoulder.y-launch.center.y > unit,
                      w.y-launch.center.y > 0.25*unit,
                      firstGap > 1.55*launch.radius, firstGap < 0.85*unit else { continue }
                // The ball and wrist can move together for one more sample.
                for c in (b+1)...min(b+2,frames.count-1) where high(c) && near(b,c) {
                    guard let follow = wrist(c) else { continue }
                    for next in options[c] {
                        let rise = launch.center.y-next.center.y
                        let travel = launch.distance(to: next.center, aspect: pose(b).aspect)
                        guard rise > 0.09*unit, rise > 0.45*travel, travel < 0.78*unit,
                              follow.y-next.center.y > 0.30*unit,
                              gap(c,next) > firstGap+0.035*unit,
                              (0.58...1.7).contains(next.radius/launch.radius) else { continue }
                        guard var observed = possession(endingAt: b, launch: launch) else { continue }
                        observed[c] = next
                        // A ball returning to the raised hand is not free flight.
                        let returns = window(b,0,0.18).contains { j in
                            j > b && near(c,j) && high(j) && options[j].contains {
                                $0.source != .patch && gap(j,$0) < 1.4*$0.radius
                            }
                        }
                        if !returns { return (b,observed) }
                    }
                }
            }
        }
        return nil
    }

    /// Find the end of a descending pass before an overhead catch. An
    /// earlier hand movement during the pass cannot be the ball lift.
    func catchReversal(before release: Int) -> (lift: Int, incoming: [Int:Ball])? {
        guard let unit = torso(release) else { return nil }
        for i in window(release,0.38,0).reversed() where i+2 < release && i >= 4 {
            guard let wrist = pose(i).points[.wrist], let s = pose(i).points[.shoulder],
                  let after = path[i+2] else { continue }
            for ball in frames[i].candidates where ball.source != .patch {
                guard ball.distance(to: wrist, aspect: pose(i).aspect) < 2.4*ball.radius,
                      ball.center.y < s.y+0.3*unit, ball.center.y-after.center.y > 0.3*unit,
                      ball.center.y > s.y-0.85*unit else { continue }
                var descending = [i:ball]
                var later = ball
                for j in window(i,0.26,0).reversed() where j < i {
                    guard near(j,j+1), let prev = frames[j].candidates.filter({ candidate in
                        let dy = later.center.y-candidate.center.y
                        return candidate.source != .patch && dy > 0.08*unit &&
                            dy > 0.75*candidate.distance(to: later.center,aspect: pose(j).aspect) &&
                            dy < 1.05*unit && (0.6...1.7).contains(candidate.radius/ball.radius)
                    }).min(by: { $0.distance(to: later.center,aspect: pose(j).aspect) <
                                  $1.distance(to: later.center,aspect: pose(j).aspect) }) else { break }
                    descending[j] = prev
                    later = prev
                }
                if descending.count >= 5, ball.center.y-later.center.y > 1.4*unit,
                   near(i,i+1), near(i+1,i+2), let rising = path[i+1],
                   rising.distance(to: ball.center, aspect: pose(i).aspect) < 1.1*unit {
                    // At contact the hand can partially cover the ball. Keep
                    // the local track if it overlaps the incoming observation
                    // and is closer to the catching wrist.
                    let aspect = pose(i).aspect
                    if let local = path[i], local.distance(to: ball.center, aspect: aspect) < local.radius+ball.radius,
                       local.distance(to: wrist, aspect: aspect) < ball.distance(to: wrist, aspect: aspect) {
                        descending[i] = local
                    }
                    return (i+1,descending)
                }
            }
        }
        return nil
    }
}

extension PhaseDetector {
    /// After an interrupted two-hand hold, use the same raised wrist on
    /// both sides of separation. The flight shortcut only limits the search.
    func recoveredRelease(nearFlight flight: Int) -> Int? {
        let range = window(flight,0.17,0.23)
        let radii = range.compactMap { path[$0]?.radius }.sorted()
        guard radii.count >= 5 else { return nil }
        let r = radii[radii.count/2]
        guard r > 0 else { return nil }
        for side in [hand, hand == .right ? .left : .right] {
            func gap(_ i: Int) -> Double? {
                let p = frames[i].pose(side)
                let body = BodyCandidate(left: frames[i].left,right: frames[i].right)
                guard let w = p.points[.wrist], let s = body.midpoint(.shoulder),
                      let unit = body.size, s.y-w.y > 0.35*unit,
                      let ball = path[i], (0.55...1.65).contains(ball.radius/r) else { return nil }
                return ball.distance(to: w,aspect: p.aspect)
            }
            let seen = range.filter { gap($0) != nil }
            for (a,b) in zip(seen,seen.dropFirst()) where near(a,b) {
                guard abs(time(b)-time(flight)) <= 0.11, let first = path[a], let ball = path[b],
                      let w = frames[b].pose(side).points[.wrist],
                      let heldGap = gap(a), heldGap <= 1.8*r, let separation = gap(b),
                      separation > 1.85*r, separation-heldGap > 0.55*r,
                      w.y-ball.center.y > 1.25*r, first.center.y-ball.center.y > 0.48*r,
                      seen.contains(where: { $0 < a && time(a)-time($0) <= 0.13 && (gap($0) ?? .infinity) <= 1.8*r }),
                      let c = seen.first(where: { $0 > b }), near(b,c),
                      let next = path[c], let confirmation = gap(c),
                      confirmation-separation > 0.5*r,
                      ball.center.y-next.center.y > 0.55*r,
                      [first,ball,next].filter({ $0.source != .patch }).count >= 2 else { continue }
                // A return to either hand, or a reversal of the upward
                // path, can indicate a fake or a mistaken association.
                let tail = window(b,0,0.14).filter { $0 > b }
                let reversal = tail.contains { i in
                    guard let hit = path[i] else { return false }
                    if hit.center.y > ball.center.y+0.3*r { return true }
                    return [frames[i].left,frames[i].right].contains { pose in
                        guard let wrist = pose.points[.wrist] else { return false }
                        return hit.distance(to: wrist,aspect: pose.aspect) < 1.5*r
                    }
                }
                if !reversal { return b }
            }
        }
        return nil
    }
}

extension PhaseDetector {
    /// Require continued separation from the same elevated wrist and at
    /// least one independent ball detection around the launch.
    func separation(near top: Int, scale: Double) -> Int? {
        let indices = path.keys.sorted()
        for side in [hand,hand == .right ? Hand.left : .right] {
            func gap(_ i: Int) -> Double? {
                let p = frames[i].pose(side)
                guard let s = p.points[.shoulder], let w = p.points[.wrist],
                      s.y-w.y > 0.22*scale, let ball = path[i] else { return nil }
                return ball.distance(to:w,aspect:p.aspect)/scale
            }
            let seen = indices.filter { gap($0) != nil && abs(time($0)-time(top)) <= 0.24 }
            // Sample the change over time. At 60 fps adjacent frames
            // may differ by much less than the minimum separation.
            for b in seen {
                guard let apart = gap(b), apart > 0.51,
                      let a = seen.last(where: { i in
                          guard i < b, time(b)-time(i) <= 0.115, let close = gap(i) else { return false }
                          return close < 0.49 && apart-close > 0.13
                      }), let w = frames[b].pose(side).points[.wrist],
                      let held = path[a], let ball = path[b], w.y-ball.center.y > 0.38*scale,
                      held.center.y-ball.center.y > 0.12*scale,
                      seen.contains(where:{ $0 < a && time(a)-time($0) < 0.15 && (gap($0) ?? 1) < 0.45 }),
                      let c = seen.first(where: { $0 > b && (gap($0) ?? 0) > apart+0.10 }),
                      time(c)-time(b) <= 0.115, let next = path[c],
                      ball.center.y-next.center.y > 0.12*scale,
                      indices.contains(where:{ $0 >= a && time($0)-time(c) <= 0.135 && path[$0]?.source != .patch })
                else { continue }
                // The flight search only links rising detections. A pump
                // fake can return to either hand outside that path.
                let returns = window(b,0,0.15).contains { i in
                    guard i > b else { return false }
                    return [frames[i].left,frames[i].right].contains { p in
                        guard let wrist = p.points[.wrist] else { return false }
                        return frames[i].candidates.contains { hit in
                            hit.source != .patch && (0.65...1.5).contains(hit.radius/held.radius) &&
                                hit.distance(to:wrist,aspect:p.aspect) < 1.45*hit.radius
                        }
                    }
                }
                if !returns { return b }
            }
        }
        return nil
    }

    func associatedLift(before top: Int, scale: Double) -> Int? {
        func wrist(_ i: Int) -> CGPoint? {
            BodyCandidate(left:frames[i].left,right:frames[i].right).midpoint(.wrist)
        }
        let lead = window(top,0.85,0).filter { wrist($0) != nil }
        guard let high = wrist(top), let ball = path[top] else { return nil }
        // Use the end of the last stable hold, before either hand
        // accelerates upward. Ignore pauses higher up at the set point.
        let lows = lead.filter { i in
            guard let w = wrist(i), let s = pose(i).points[.shoulder] else { return false }
            return w.y-s.y > 0.23*scale && w.y-high.y > 0.68*scale
        }
        for a in lows.reversed() {
            let history = lead.filter { $0 < a && time(a)-time($0) <= 0.17 }.compactMap { wrist($0)?.y }
            guard let low = wrist(a), history.count >= 2,
                  low.y >= history.sorted()[history.count/2]-0.01*scale else { continue }
            let after = lead.filter { $0 > a && time($0)-time(a) <= 0.25 }
            let visible = after.compactMap { path[$0] }
            guard after.count >= 3, let end = after.last, let raised = wrist(end),
                  low.y-raised.y > 0.23*scale, visible.count >= 2,
                  let base = visible.first, base.center.y-ball.center.y > 0.55*scale,
                  base.center.y-(visible.last?.center.y ?? 1) > 0.16*scale else { continue }
            return a
        }
        return nil
    }
}

extension PhaseDetector {
    // This branch has only a short upper-body track. A moving patch alone
    // cannot identify a release. Require approach, separation from one
    // observed wrist and a sustained, compact flight away from both hands.
    func overheadRelease() -> Int? {
        let indices = path.keys.sorted()
        guard indices.count >= 7 else { return nil }
        for b in indices {
            guard let ball = path[b] else { continue }
            let r = ball.radius
            let before = indices.filter { $0 < b && time(b)-time($0) <= 0.18 }
            let after = indices.filter { $0 > b && time($0)-time(b) <= 0.17 }
            guard before.count >= 3, after.count >= 2,
                  let low = before.first.flatMap({ path[$0] }),
                  let high = after.last.flatMap({ path[$0] }),
                  low.center.y-ball.center.y > 1.8*r,
                  ball.center.y-high.center.y > 2.0*r else { continue }
            let run = before + [b] + after
            guard zip(run,run.dropFirst()).allSatisfy({ a,c in
                guard let p = path[a], let q = path[c] else { return false }
                let dt = time(c)-time(a)
                return dt > 0 && dt < 0.085 && p.center.y-q.center.y >= -0.5*r &&
                    abs(p.center.x-q.center.x)*pose(b).aspect < (0.65+20*dt)*r
            }), run.filter({ (path[$0]?.quality ?? 0) > 1 }).count >= 6 else { continue }
            for side in Hand.allCases {
                let current = frames[b].pose(side)
                guard let w = current.points[.wrist], let s = current.points[.shoulder],
                      s.y-w.y > 1.6*r, w.y-ball.center.y > 2.45*r,
                      abs(w.x-ball.center.x)*current.aspect < 2.2*r,
                      before.contains(where: { a in
                          guard time(b)-time(a) <= 0.105, let held = path[a],
                                let wrist = frames[a].pose(side).points[.wrist] else { return false }
                          return held.distance(to:wrist,aspect:current.aspect) <= 2.8*r &&
                              held.center.y-ball.center.y > r && abs(wrist.x-w.x)*current.aspect < 1.8*r
                      }), after.contains(where: { c in
                          guard let next = path[c], let wrist = frames[c].pose(side).points[.wrist] else { return false }
                          return wrist.y-next.center.y > w.y-ball.center.y+r &&
                              abs(wrist.x-w.x)*current.aspect < 2.2*r
                      }) else { continue }
                // The guide hand can separate early. A ball still within
                // reach of the other wrist is not a confirmed departure.
                let returns = window(b,0,0.18).contains { i in
                    [frames[i].left,frames[i].right].contains { p in
                        guard let wrist = p.points[.wrist] else { return false }
                        if let hit = path[i], hit.distance(to:wrist,aspect:p.aspect) < 2.5*r { return true }
                        return frames[i].candidates.contains { hit in
                            guard hit.source == .model || hit.source == .both,
                                  hit.distance(to:wrist,aspect:p.aspect) < 1.8*hit.radius else { return false }
                            // A small box around a curled hand is not a return
                            // when the model separately sees the flying ball.
                            if let flying = path[i], flying.center.y < ball.center.y-r,
                               frames[i].candidates.contains(where: { other in
                                   (other.source == .model || other.source == .both) &&
                                   other.radius > 1.8*hit.radius && (0.75...1.5).contains(other.radius/r) &&
                                   other.distance(to:flying.center,aspect:p.aspect) < 0.65*r &&
                                   other.distance(to:wrist,aspect:p.aspect) > 3*other.radius
                               }) { return false }
                            return true
                        }
                    }
                }
                if !returns { return b }
            }
        }
        return nil
    }
}
