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
