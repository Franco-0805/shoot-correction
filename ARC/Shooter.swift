import Foundation

struct BodyCandidate: Sendable {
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
    // First find a ball trajectory without assuming which person is shooting.
    // Seed a person track only after repeated evidence of possession. Continue
    // by torso motion in both directions, including the frames after release.
    static func resolve(_ input: [Sample]) -> [Sample] {
        guard input.contains(where: { $0.people.count > 1 }) else { return input }
        var frames = input
        for i in frames.indices {
            frames[i].left.points.removeAll()
            frames[i].right.points.removeAll()
        }
        let path = Tracking.analyze(frames, hand: .right).path
        let candidates = input.indices.map { i -> [(BodyCandidate,Double)] in
            return input[i].people.compactMap { p in
                let local = input[i].candidates.map { p.possession($0) * min($0.quality,1.5) }.max() ?? 0
                let weight = local + (path[i].map { p.possession($0) } ?? 0)
                return weight > 0 ? (p,weight) : nil
            }
        }
        var seed: (Int,BodyCandidate)?
        var best = 0.0
        for i in input.indices {
            for (p,_) in candidates[i] {
                var votes = 0, score = 0.0
                for j in input.indices where abs(input[j].seconds-input[i].seconds) < 0.28 {
                    let strengths = candidates[j].compactMap { other, weight -> Double? in
                        guard let cost = other.change(from: p), cost < 0.50 else { return nil }
                        return weight/(1+cost)
                    }
                    if let top = strengths.max() { votes += 1; score += top }
                }
                if votes >= 3 && score > best { seed = (i,p); best = score }
            }
        }
        guard let (start,body) = seed else { return frames }
        frames[start].left = body.left
        frames[start].right = body.right
        for direction in [-1,1] {
            var prev = body, last = start
            var i = start+direction
            while frames.indices.contains(i) {
                let dt = abs(input[i].seconds-input[last].seconds)
                if dt > 0.25 { break }
                let options = input[i].people.compactMap { other -> (BodyCandidate,Double)? in
                    guard let change = other.change(from: prev), change < min(0.62,0.25+dt*3) else { return nil }
                    return (other,change)
                }.sorted { $0.1 < $1.1 }
                if let (winner,_) = options.first, options.count == 1 || options[1].1-options[0].1 > 0.045 {
                    frames[i].left = winner.left
                    frames[i].right = winner.right
                    last = i
                    prev = winner
                }
                i += direction
            }
        }
        return frames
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
