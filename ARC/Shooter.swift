import Foundation

struct BodyCandidate: Codable, Sendable {
    let left: Pose
    let right: Pose

    func midpoint(_ joint: Joint) -> CGPoint? {
        let points = [left.points[joint], right.points[joint]].compactMap { $0 }
        guard !points.isEmpty else { return nil }
        return CGPoint(x: points.map { $0.x }.reduce(0,+)/CGFloat(points.count),
                       y: points.map { $0.y }.reduce(0,+)/CGFloat(points.count))
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(Double(a.x-b.x)*right.aspect,Double(a.y-b.y))
    }

    var size: Double? {
        guard let s = midpoint(.shoulder), let h = midpoint(.hip) else { return nil }
        let len = distance(s,h)
        return len > 0.055 ? len : nil
    }

    func change(from prev: BodyCandidate) -> Double? {
        guard let current = size, let old = prev.size, (0.55...1.8).contains(current/old),
              let s = midpoint(.shoulder), let ps = prev.midpoint(.shoulder),
              let h = midpoint(.hip), let ph = prev.midpoint(.hip) else { return nil }
        return (distance(s,ps)+distance(h,ph))/(old+current)+abs(log(current/old))*0.28
    }

    func possession(_ ball: Ball) -> Double {
        guard let size, (0.075...0.40).contains(ball.radius/size) else { return 0 }
        let gaps = [left,right].compactMap { pose in
            pose.points[.wrist].map { ball.distance(to: $0, aspect: pose.aspect)/ball.radius }
        }
        guard let closest = gaps.min(), closest < 2.8 else { return 0 }
        return (3-closest) + ((gaps.max() ?? 9) < 2.8 && gaps.count == 2 ? 0.75 : 0)
    }
}

enum Shooter {
    // First associate torsos across frames, with no ball or handedness required.
    // Rank whole tracks afterwards, so even one extra person entering the frame
    // cannot invalidate the subject's earlier poses.
    private struct Track {
        var samples: [(i: Int, body: BodyCandidate)]
        var last: (i: Int, body: BodyCandidate) { samples.last! }

        func score(in frames: [Sample]) -> Double {
            guard samples.count >= 3 else { return 0 }
            var support = 0.0, held = 0, reach = 0, high = 0, lowTime: Double?
            var overhead = 0
            for (i, body) in samples {
                guard let size = body.size, let shoulder = body.midpoint(.shoulder) else { continue }
                let time = frames[i].seconds
                support += min(size, 0.24)
                if frames[i].candidates.contains(where: { body.possession($0) > 0.6 }) { held += 1 }
                let wrists = [body.left, body.right].compactMap { $0.points[.wrist]?.y }
                guard let top = wrists.min() else { continue }
                if top > shoulder.y + 0.15 * size { lowTime = time }
                if shoulder.y - top > 0.38 * size, shoulder.y - top < 1.8 * size {
                    high += 1
                    if wrists.count == 2, wrists.allSatisfy({ shoulder.y-$0 > 0.38*size }),
                       frames[i].candidates.contains(where: { ball in
                           ball.center.y < top && body.possession(ball) > 0.35
                       }) { overhead += 1 }
                    if let lowTime, time - lowTime < 1.2 { reach += 1 }
                }
            }
            let visible = support / Double(frames.count)
            let possession = held >= 3 ? min(1, Double(held)/10) : 0
            let motion = reach >= 3 ? min(1, Double(reach)/6) : 0
            // A background shooter may be visible for less time than a
            // foreground spectator. Require repeated ball support overhead.
            let shooting = overhead >= 2 && high >= 5 ? min(0.36, Double(overhead)*0.10) : 0
            return visible * (1 + 2 * possession + 2 * motion + min(1, Double(high)/10)) + shooting
        }

        func rise(in frames: [Sample]) -> Possession? {
            // Seed only with repeated, independently recognized sports balls
            // supported by both wrists. A nearby dribble is insufficient.
            var held = [Int:Ball]()
            for (i,body) in samples {
                guard let shoulder = body.midpoint(.shoulder), let unit = body.size,
                      let l = body.left.points[.wrist], let r = body.right.points[.wrist] else { continue }
                let matches = frames[i].candidates.filter { b in
                    (b.source == .model || b.source == .both) &&
                        (0.10...0.32).contains(b.radius/unit) &&
                        b.center.y > shoulder.y && b.center.y < shoulder.y+1.3*unit &&
                        max(b.distance(to: l,aspect: body.left.aspect),
                            b.distance(to: r,aspect: body.right.aspect)) < 2.8*b.radius
                }
                if matches.count == 1 { held[i] = matches[0] }
            }
            guard held.count >= 4, let start = held.keys.max(), let seed = held[start],
                  let body = samples.first(where: { $0.i == start })?.body,
                  let shoulder = body.midpoint(.shoulder), let unit = body.size else { return nil }
            let aspect = body.right.aspect
            let radius = seed.radius
            var path = [start:seed]
            var last = start
            for i in held.keys.sorted(by: >) where i < start {
                let dt = frames[last].seconds-frames[i].seconds
                guard dt > 0, dt <= 0.11, let prior = held[i], let next = path[last],
                      prior.distance(to: next.center,aspect: aspect) <= radius*(0.75+18*dt) else { break }
                path[i] = prior
                last = i
            }
            guard path.count >= 4 else { return nil }
            // Allow brief missed boxes near the face. Use frame times and
            // the original ball scale to avoid switching to a second ball.
            last = start
            var previous = seed
            for i in frames.indices where i > start {
                let dt = frames[i].seconds-frames[last].seconds
                guard dt > 0, dt <= 0.15, frames[i].seconds-frames[start].seconds <= 1.35 else { break }
                let matches = frames[i].candidates.compactMap { ball -> (Ball,Double)? in
                    let ratio = ball.radius/radius
                    let dx = abs(ball.center.x-previous.center.x)*aspect
                    let dy = previous.center.y-ball.center.y
                    guard (0.54...1.65).contains(ratio), dy >= -0.42*radius,
                          dy <= (0.55+40*dt)*radius, dx < (0.38+14*dt)*radius,
                          abs(ball.center.x-seed.center.x)*aspect < 1.35*unit else { return nil }
                    let cost = (dx+0.35*abs(dy))/radius + abs(log(ratio)) - 0.15*ball.quality
                    return (ball,cost)
                }.sorted { $0.1 < $1.1 }
                guard let (ball,cost) = matches.first else { continue }
                if matches.dropFirst().contains(where: {
                    $0.1-cost < 0.15 && $0.0.distance(to: ball.center,aspect: aspect) > radius
                }) { break }
                path[i] = ball
                last = i
                previous = ball
            }
            let keys = path.keys.sorted()
            let upper = keys.filter { $0 > start && path[$0]!.center.y < shoulder.y-0.55*unit }
            guard upper.count >= 4, previous.center.y < shoulder.y-1.45*unit,
                  keys.contains(where: { abs(path[$0]!.center.y-shoulder.y) < 0.45*unit }),
                  !samples.contains(where: { $0.i >= upper[0] && $0.i <= last &&
                      $0.body.midpoint(.wrist) != nil }) else { return nil }
            // Require sustained ascent while there is still wrist evidence.
            let lift = zip(keys, keys.dropFirst()).first { a,i in
                guard i <= start, let before = held[a], let now = held[i],
                      frames[i].seconds-frames[a].seconds <= 0.085,
                      before.center.y-now.center.y > 0.18*radius else { return false }
                let after = keys.filter { $0 > i && frames[$0].seconds-frames[i].seconds <= 0.16 }
                return after.count >= 2 && after.allSatisfy { path[$0]!.center.y < now.center.y } &&
                    after.contains { before.center.y-path[$0]!.center.y > 1.15*radius }
            }?.1
            // Navigation only. The first sustained fast climb above the
            // head is a useful place for a human to inspect the release.
            let flight = upper.first { i in
                guard let a = keys.last(where: { $0 < i }), let b = keys.first(where: { $0 > i }) else { return false }
                func rises(_ x: Int,_ y: Int) -> Bool {
                    let dt = frames[y].seconds-frames[x].seconds
                    return dt <= 0.09 && path[x]!.center.y-path[y]!.center.y > 0.14*radius+dt*2.8*unit
                }
                return rises(a,i) && rises(i,b)
            }
            guard let lift, let flight else { return nil }
            return Possession(path: Basketball.bridge(path, in: frames, seed: start), lift: lift, flight: flight)
        }
    }

    /// A ball can hide the player's face and interrupt the pose track during
    /// the lift. Keep the last unambiguous two-hand hold tied to that person.
    /// A fast rising ball alone cannot establish fingertip separation.
    struct Possession: Sendable {
        let path: [Int:Ball]
        let lift: Int
        let flight: Int
    }

    /// Require a single torso near the person who held the ball. A hand
    /// alone or two overlapping plausible bodies cannot establish identity.
    static func match(_ candidates: [BodyCandidate], to anchor: BodyCandidate) -> BodyCandidate? {
        guard let unit = anchor.size, let hip = anchor.midpoint(.hip), let shoulder = anchor.midpoint(.shoulder)
            else { return nil }
        let aspect = anchor.right.aspect
        func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
            hypot((a.x-b.x)*aspect,a.y-b.y)/unit
        }
        let close = candidates.filter { body in
            guard let size = body.size, (0.72...1.42).contains(size/unit),
                  let s = body.midpoint(.shoulder), let h = body.midpoint(.hip) else { return false }
            return distance(s,shoulder) < 0.55 && distance(h,hip) < 0.48 && h.y-s.y > 0.65*unit
        }
        return close.count == 1 ? close.first : nil
    }

    static func recover(_ input: [Sample]) -> (frames: [Sample], run: Possession)? {
        guard input.contains(where: { $0.people.count > 1 }) else { return nil }
        let matches = tracks(in: input).compactMap { track -> (Track, Possession)? in
            guard let run = track.rise(in: input) else { return nil }
            return (track,run)
        }
        // Do not choose arbitrarily between two simultaneous shooters.
        guard matches.count == 1, let (track, run) = matches.first else { return nil }
        var poses = Dictionary(uniqueKeysWithValues: track.samples.map { ($0.i,$0.body) })
        // A missing hip can interrupt association for a few frames. Retain
        // a unique pair of observed shoulders consistent with the last torso.
        for (i,body) in track.samples {
            guard let unit = body.size, let l = body.left.points[.shoulder],
                  let r = body.right.points[.shoulder] else { continue }
            let aspect = body.right.aspect
            for j in (i+1)..<input.count {
                guard input[j].seconds-input[i].seconds <= 0.10, poses[j] == nil else { break }
                let close = input[j].people.filter { person in
                    guard person.size == nil, let a = person.left.points[.shoulder],
                          let b = person.right.points[.shoulder] else { return false }
                    return max(hypot((l.x-a.x)*aspect,l.y-a.y),
                               hypot((r.x-b.x)*aspect,r.y-b.y)) < 0.30*unit
                }
                if close.count == 1 { poses[j] = close[0] }
            }
        }
        var selected = input
        for i in selected.indices {
            let empty = Pose(points: [:], aspect: input[i].right.aspect)
            selected[i].right = poses[i]?.right ?? empty
            selected[i].left = poses[i]?.left ?? empty
            selected[i].people = []
        }
        return (selected,run)
    }

    private static func tracks(in input: [Sample]) -> [Track] {
        var tracks = [Track]()
        for (i, frame) in input.enumerated() {
            let bodies = frame.people.filter { $0.size != nil }
            var edges = [(cost: Double, track: Int, body: Int)]()
            for t in tracks.indices {
                let previous = tracks[t].last
                let dt = frame.seconds - input[previous.i].seconds
                guard dt > 0, dt <= 0.25 else { continue }
                for b in bodies.indices {
                    guard let cost = bodies[b].change(from: previous.body),
                          cost < min(0.62, 0.25 + dt*3) else { continue }
                    edges.append((cost + 0.6 * dt, t, b))
                }
            }
            edges.sort { $0.cost < $1.cost }
            var used = Set<Int>(), matched = Set<Int>()
            for (index, edge) in edges.enumerated() {
                guard !used.contains(edge.track), !matched.contains(edge.body) else { continue }
                // Skip ambiguous crossings. A track may rejoin after a short gap.
                let tied = edges.dropFirst(index+1).prefix { $0.cost-edge.cost < 0.045 }.contains {
                    ($0.track == edge.track || $0.body == edge.body) &&
                    !used.contains($0.track) && !matched.contains($0.body)
                }
                used.insert(edge.track)
                if tied { continue }
                tracks[edge.track].samples.append((i, bodies[edge.body]))
                matched.insert(edge.body)
            }
            for b in bodies.indices where !matched.contains(b) {
                tracks.append(Track(samples: [(i,bodies[b])]))
            }
        }
        return tracks
    }

    static func resolve(_ input: [Sample]) -> [Sample] {
        guard input.contains(where: { $0.people.count > 1 }) else { return input }
        let tracks = tracks(in: input)
        var result = input
        for i in result.indices {
            result[i].left.points.removeAll()
            result[i].right.points.removeAll()
        }
        let ranked = tracks.map { ($0, $0.score(in: input)) }.sorted { $0.1 > $1.1 }
        guard let (winner, score) = ranked.first, score > 0,
              ranked.count == 1 || ranked[1].1 < 0.88 * score else { return result }
        for (i, body) in winner.samples {
            result[i].left = body.left
            result[i].right = body.right
        }
        return result
    }
}

/// Search raw bodies for a sustained overhead reach preceded by a low wrist.
/// A reach can also be a pass. Use it only to navigate manual review, even
/// when the ball-based person tracker could not select a player.
struct WristReview {
    let rise: Int
    let high: Int

    static func find(in frames: [Sample], hand: Hand) -> WristReview? {
        func wrist(_ p: BodyCandidate) -> CGPoint? {
            (hand == .right ? p.right : p.left).points[.wrist]
        }
        var best: WristReview?
        var bestScore = 0.0
        for i in frames.indices {
            for body in frames[i].people {
                guard let scale = body.size, let shoulder = body.midpoint(.shoulder),
                      let peak = wrist(body), shoulder.y - peak.y > 0.60 * scale else { continue }
                var previous = body, last = i
                var trail = [(index: Int, y: Double)]()
                for j in (0..<i).reversed() {
                    let gap = frames[last].seconds - frames[j].seconds
                    if gap > 0.15 || frames[i].seconds - frames[j].seconds > 0.95 { break }
                    let matches = frames[j].people.compactMap { person -> (BodyCandidate, Double)? in
                        guard let cost = person.change(from: previous), cost < 0.25 + gap * 2 else { return nil }
                        return (person, cost)
                    }.sorted { $0.1 < $1.1 }
                    guard let match = matches.first,
                          matches.count == 1 || matches[1].1 - match.1 > 0.045 else { continue }
                    previous = match.0
                    last = j
                    guard let w = wrist(previous) else { continue }
                    if frames[trail.last?.index ?? i].seconds - frames[j].seconds > 0.20 { break }
                    trail.append((j, w.y))
                }
                guard trail.count >= 5,
                      trail.prefix(3).contains(where: { $0.y < shoulder.y - 0.40 * scale }),
                      let low = trail.indices.max(by: { trail[$0].y < trail[$1].y }),
                      low >= 3, trail[low].y > shoulder.y + 0.20 * scale else { continue }
                // Work forward from the low point and skip a steady hold.
                guard let rise = (0..<low).reversed().first(where: { k in
                    trail[low].y - trail[k].y > 0.05 * scale &&
                    (k == 0 || trail[k-1].y < trail[k].y)
                }), frames[i].seconds - frames[trail[rise].index].seconds >= 0.12 else { continue }
                let score = (shoulder.y - peak.y) / scale - abs(shoulder.x - 0.5)
                if score > bestScore {
                    bestScore = score
                    best = WristReview(rise: trail[rise].index, high: i)
                }
            }
        }
        return best
    }
}

extension Shooter {
    /// A foreground body can hide both hips during the set point. Look for
    /// one sustained pair of raised arms and follow its observed shoulders.
    /// This only proposes a subject. Tracking still has to verify a ball.
    static func raisedSubject(in input: [Sample]) -> [Sample]? {
        guard let aspect = input.first?.right.aspect else { return nil }
        func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
            hypot((a.x-b.x)*aspect,a.y-b.y)
        }
        func raised(_ p: BodyCandidate, unit: Double) -> Bool {
            guard let s = p.midpoint(.shoulder), let l = p.left.points[.wrist],
                  let r = p.right.points[.wrist] else { return false }
            return s.y-max(l.y,r.y) > 0.23*unit && distance(l,r) < 0.86*unit &&
                max(distance(l,s),distance(r,s)) < 1.9*unit
        }
        var anchor: (index: Int, body: BodyCandidate, unit: Double)?
        for (i,f) in input.enumerated() {
            if let a = anchor, f.seconds-input[a.index].seconds > 0.2 { break }
            for p in f.people {
                guard let unit = p.size, let s = p.midpoint(.shoulder), raised(p,unit:unit) else { continue }
                var count = 0
                for j in max(0,i-6)...min(input.count-1,i+6) where abs(input[j].seconds-f.seconds) <= 0.2 {
                    let hits = input[j].people.filter { body in
                        guard let q = body.midpoint(.shoulder) else { return false }
                        return distance(s,q) < 0.46*unit && raised(body,unit:unit)
                    }
                    if hits.count == 1 { count += 1 }
                }
                guard count >= 3 else { continue }
                if let a = anchor, let q = a.body.midpoint(.shoulder) {
                    if distance(s,q) > 0.7*max(unit,a.unit) { return nil }
                } else { anchor = (i,p,unit) }
            }
        }
        guard let a = anchor else { return nil }
        var result = input
        for i in result.indices {
            result[i].left.points.removeAll()
            result[i].right.points.removeAll()
            result[i].people = []
        }
        func assign(_ p: BodyCandidate, _ i: Int) {
            result[i].left = p.left
            result[i].right = p.right
        }
        assign(a.body,a.index)
        for step in [-1,1] {
            var last = a.index
            var prev = a.body
            for i in stride(from: a.index+step, to: step > 0 ? input.count : -1, by: step) {
                let dt = abs(input[i].seconds-input[last].seconds)
                guard dt > 0, dt <= 0.135, let s = prev.midpoint(.shoulder) else { break }
                let options = input[i].people.compactMap { p -> (BodyCandidate,Double)? in
                    guard let q = p.midpoint(.shoulder),
                          distance(s,q) < a.unit*(0.23+3.5*dt) else { return nil }
                    if let size = p.size {
                        guard (0.59...1.55).contains(size/a.unit) else { return nil }
                    } else if p.left.points[.shoulder] == nil || p.right.points[.shoulder] == nil ||
                                p.midpoint(.wrist) == nil { return nil }
                    var cost = distance(s,q)/a.unit
                    if let w = p.midpoint(.wrist), let old = prev.midpoint(.wrist) {
                        cost += 0.3*distance(old,w)/a.unit
                    }
                    if let h = p.midpoint(.hip), let hip = prev.midpoint(.hip) {
                        cost += 0.5*distance(h,hip)/a.unit
                    }
                    return (p,cost)
                }.sorted { $0.1 < $1.1 }
                guard let (p,cost) = options.first, options.count == 1 || options[1].1-cost > 0.07 else { continue }
                assign(p,i)
                prev = p
                last = i
            }
        }
        return result
    }
}

extension Shooter {
    // When the hips never appear, a short stretch of paired wrists and at
    // least one shoulder span can still anchor a local search. Never borrow
    // the foreground player's hips or infer joints across gaps.
    struct Reach {
        let frames: [Sample]
        let center: CGPoint
        let radius: Double
        let first: Int
        let last: Int
    }

    static func overhead(_ input: [Sample]) -> Reach? {
        guard let aspect = input.first?.right.aspect else { return nil }
        func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
            hypot((a.x-b.x)*aspect,a.y-b.y)
        }
        func span(_ p: BodyCandidate) -> Double? {
            guard let a = p.left.points[.shoulder], let b = p.right.points[.shoulder] else { return nil }
            return distance(a,b)
        }
        var pairs = [(i: Int, body: BodyCandidate, point: CGPoint)]()
        for (i,f) in input.enumerated() {
            for p in f.people {
                guard let l = p.left.points[.wrist], let r = p.right.points[.wrist],
                      let w = p.midpoint(.wrist), let s = p.midpoint(.shoulder),
                      s.y-max(l.y,r.y) > 0.025, distance(l,r) < 1.25*(s.y-w.y) else { continue }
                pairs.append((i,p,w))
            }
        }
        var best = [(i: Int, body: BodyCandidate, point: CGPoint)]()
        for a in pairs {
            guard let width = span(a.body), (0.038...0.26).contains(width) else { continue }
            let group = pairs.filter { b in
                abs(input[b.i].seconds-input[a.i].seconds) <= 0.21 &&
                    distance(a.point,b.point) < width &&
                    (span(b.body).map { (0.6...1.55).contains($0/width) } ?? true)
            }
            guard group.count >= 3 else { continue }
            guard Set(group.map(\.i)).count == group.count else { return nil }
            if !best.isEmpty && !group.contains(where: { b in
                best.contains { $0.i == b.i && distance($0.point,b.point) < 0.35*width }
            }) && distance(a.point,best[best.count/2].point) > 1.5*width { return nil }
            if group.count > best.count { best = group }
        }
        guard let start = best.first, let end = best.last else { return nil }
        let widths = best.compactMap { span($0.body) }.sorted()
        let width = widths[widths.count/2]
        let center = best[best.count/2].point
        let radius = width * 0.42
        var result = input
        for i in input.indices {
            result[i].people = []
            result[i].left.points.removeAll()
            result[i].right.points.removeAll()
            guard input[i].seconds >= input[start.i].seconds-0.20,
                  input[i].seconds <= input[end.i].seconds+0.15 else { continue }
            let matches = input[i].people.filter { p in
                guard let w = p.midpoint(.wrist), let s = p.midpoint(.shoulder) else { return false }
                return distance(w,center) < width*1.65 && abs(s.x-center.x)*aspect < width &&
                    s.y > w.y && s.y-w.y < width*3.2
            }
            guard matches.count == 1, let person = matches.first else { continue }
            result[i].left = person.left
            result[i].right = person.right
        }
        return Reach(frames:result,center:center,radius:radius,first:start.i,last:end.i)
    }

    /// In a crowd the shooter may disappear between the dip and the raised
    /// hands. Require a sustained two-hand hold aligned with that reach and
    /// visible upward motion at the hold. Do not splice bodies or ball paths.
    static func occludedLift(in input: [Sample], reach: Reach, release: Int) -> Int? {
        guard input.indices.contains(release), reach.frames.count == input.count,
              let high = BodyCandidate(left:reach.frames[release].left,
                                       right:reach.frames[release].right).midpoint(.shoulder),
              reach.radius > 0 else { return nil }
        let r = reach.radius, aspect = input[release].right.aspect
        struct Hold {
            let i: Int
            let shoulder: CGPoint
            let wrist: CGPoint
        }
        func risingWrist(from previous: BodyCandidate, to person: BodyCandidate,
                         near hold: Hold, shoulderRise: Double) -> Bool {
            let rises = [(previous.left,person.left),(previous.right,person.right)].compactMap { a,b -> Double? in
                guard let p = a.points[.wrist], let q = b.points[.wrist],
                      abs(p.x-hold.wrist.x)*aspect < 2*r, abs(p.y-hold.wrist.y) < r,
                      abs(q.x-p.x)*aspect < r else { return nil }
                return p.y-q.y
            }
            return rises.contains { $0 > max(0.18*r,shoulderRise+0.10*r) } &&
                rises.allSatisfy { $0 >= -0.25*r }
        }
        var run = [Hold]()
        var candidates = [Int]()
        for i in 0..<release {
            let dt = input[release].seconds-input[i].seconds
            guard (0.24...0.85).contains(dt) else { continue }
            let aligned = input[i].people.filter { p in
                guard let a = p.left.points[.shoulder], let b = p.right.points[.shoulder],
                      let s = p.midpoint(.shoulder) else { return false }
                return abs(s.x-high.x)*aspect < 1.6*r && abs(s.y-high.y) < 7*r &&
                    (1.7...3.3).contains(abs(a.x-b.x)*aspect/r) && abs(a.y-b.y) < r
            }
            if let last = run.last, input[i].seconds-input[last.i].seconds > 0.12 { run.removeAll() }
            if aligned.count > 1 { return nil }
            guard let person = aligned.first, let s = person.midpoint(.shoulder) else { continue }
            if let last = run.last, abs(last.shoulder.x-s.x)*aspect > r || abs(last.shoulder.y-s.y) > r {
                run.removeAll()
            }
            if run.count >= 4, let first = run.first, let last = run.last,
               input[last.i].seconds-input[first.i].seconds >= 0.095,
               last.wrist.y-first.wrist.y > 0.70*r,
               run.allSatisfy({ $0.wrist.y <= last.wrist.y + 0.25*r }),
               i > 0, input[i].seconds-input[i-1].seconds > 0,
               input[i].seconds-input[i-1].seconds <= 0.06 {
                let prior = input[i-1].people.filter { p in
                    guard let prev = p.midpoint(.shoulder) else { return false }
                    return abs(prev.x-s.x)*aspect < r && abs(prev.y-s.y) < r
                }
                if prior.count == 1, let p = prior.first, let prev = p.midpoint(.shoulder),
                   risingWrist(from:p,to:person,near:last,shoulderRise:prev.y-s.y),
                   let old = Basketball(input[i-1].jpeg), let now = Basketball(input[i].jpeg) {
                    let center = CGPoint(x:last.wrist.x, y:last.wrist.y+0.75*r+prev.y-last.shoulder.y)
                    if old.risingPatch(near:center,radius:r,next:now,shoulderRise:prev.y-s.y) {
                        candidates.append(i)
                    }
                }
            }
            guard let a = person.left.points[.wrist], let b = person.right.points[.wrist],
                  let w = person.midpoint(.wrist), abs(w.x-s.x)*aspect < r,
                  (2...5).contains((w.y-s.y)/r), abs(a.y-b.y) < r,
                  (0.9...3.2).contains(abs(a.x-b.x)*aspect/r) else { continue }
            run.append(Hold(i:i,shoulder:s,wrist:w))
        }
        guard let start = candidates.first, let end = candidates.last,
              input[end].seconds-input[start].seconds < 0.12 else { return nil }
        return start
    }
}

extension Shooter {
    /// A short, occluded track can start at the set point. Look back from
    /// the same raised hands for a two-handed hold below the shoulders.
    /// Never assign these earlier joints to the player's body measurements.
    static func earlierLift(in input: [Sample], selected: [Sample], tracking: Tracking) -> Int? {
        guard tracking.assisted.isSuperset(of: [.lift,.release]),
              let lift = tracking.suggestions[.lift], let release = tracking.suggestions[.release],
              input.count == selected.count, input.indices.contains(lift), input.indices.contains(release),
              lift < release, input[release].seconds-input[lift].seconds < 0.40,
              let ball = tracking.path[release], ball.radius > 0 else { return nil }
        let r = ball.radius, aspect = input[release].right.aspect
        func body(_ i: Int) -> BodyCandidate {
            BodyCandidate(left:selected[i].left,right:selected[i].right)
        }
        guard let shoulder = body(release).midpoint(.shoulder),
              let raised = body(release).midpoint(.wrist), shoulder.y-raised.y > 2*r,
              abs(raised.x-ball.center.x)*aspect < 2*r,
              let initial = body(lift).midpoint(.shoulder),
              let start = tracking.path[lift], start.center.y < initial.y+0.5*r else { return nil }

        struct Hold {
            let index: Int
            let center: CGPoint
            let shoulder: CGPoint
            let seenBall: Bool
        }
        func seenBall(_ i: Int, near w: CGPoint) -> Bool {
            input[i].candidates.contains {
                $0.source != .patch && (0.55...1.6).contains($0.radius/r) &&
                $0.distance(to:w,aspect:aspect) < 1.4*r
            }
        }
        var holds = [Hold]()
        for i in 0..<lift {
            let dt = input[release].seconds-input[i].seconds
            guard dt <= 0.85 else { continue }
            let pairs = input[i].people.compactMap { p -> Hold? in
                guard let s = p.midpoint(.shoulder), let w = p.midpoint(.wrist),
                      let a = p.left.points[.wrist], let b = p.right.points[.wrist],
                      abs(s.x-shoulder.x)*aspect < 1.8*r, abs(w.x-s.x)*aspect < 1.5*r,
                      abs(s.y-shoulder.y) < 6*r, w.y-s.y > 1.25*r, w.y-s.y < 5*r,
                      abs(w.x-raised.x)*aspect < 2.2*r, abs(a.y-b.y) < r,
                      (0.85...3.7).contains(abs(a.x-b.x)*aspect/r) else { return nil }
                return Hold(index:i,center:w,shoulder:s,seenBall:seenBall(i,near:w))
            }
            if pairs.count > 1 { return nil }
            if let one = pairs.first { holds.append(one) }
        }
        guard holds.count >= 3 else { return nil }
        for j in holds.indices.dropLast().reversed() {
            let low = holds[j], t = input[low.index].seconds
            guard input[lift].seconds-t > 0.10, input[lift].seconds-t < 0.36,
                  low.center.y-start.center.y > 3*r,
                  abs(low.center.x-start.center.x)*aspect < 2*r else { continue }
            let before = holds[...j].filter { t-input[$0.index].seconds <= 0.12 }
            let after = holds[(j+1)...].filter { input[$0.index].seconds-t <= 0.105 }
            let priorBall = low.index > 0 && low.seenBall && t-input[low.index-1].seconds <= 0.075 &&
                seenBall(low.index-1,near:low.center)
            guard before.count >= 2 || priorBall, let next = after.first, let last = after.last,
                  before.allSatisfy({ $0.center.y <= low.center.y+0.25*r }),
                  low.center.y-next.center.y > 0.15*r, low.center.y-last.center.y > 0.48*r,
                  low.center.y-last.center.y > low.shoulder.y-last.shoulder.y+0.30*r else { continue }
            let group = before + after
            guard group.filter(\.seenBall).count >= 2 || group.count >= 5,
                  zip(group,group.dropFirst()).allSatisfy({ a,b in
                      let dt = input[b.index].seconds-input[a.index].seconds
                      return dt > 0 && dt <= 0.085 && abs(a.center.x-b.center.x)*aspect < 1.2*r &&
                          abs(a.shoulder.x-b.shoulder.x)*aspect < r
                  }) else { continue }
            return next.index
        }
        return nil
    }
}
