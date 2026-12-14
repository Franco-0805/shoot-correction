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
