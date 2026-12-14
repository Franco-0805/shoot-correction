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
    }

    static func resolve(_ input: [Sample]) -> [Sample] {
        guard input.contains(where: { $0.people.count > 1 }) else { return input }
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
