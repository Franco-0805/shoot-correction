import Foundation
import CoreGraphics

struct Ball: Sendable {
    let center: CGPoint
    // All distances use frame height as the unit. Centers are normalized per axis.
    let radius: Double
    let quality: Double
    var source: BallSource = .color

    func distance(to p: CGPoint, aspect: Double) -> Double {
        hypot((center.x-p.x)*aspect, center.y-p.y)
    }
}

enum BallDetector {
    // Search a small upright RGB raster. Join thin seam gaps, but measure the
    // original color mask for coverage so a thin rim cannot become a solid ball.
    static func candidates(in image: CGImage) -> [Ball] {
        let scale = min(1.0, 384.0 / Double(max(image.width, image.height)))
        let w = Int(Double(image.width)*scale), h = Int(Double(image.height)*scale)
        guard min(w,h) >= 20 else { return [] }
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 4*w, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info),
              let rgb = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var orange = [Bool](repeating: false, count: w*h)
        var mask = orange
        // Padding also makes the four-neighbour walk bounds-safe.
        for y in 2..<(h-2) {
            for x in 2..<(w-2) {
                let i = y*w+x
                let r = Int(rgb[4*i]), g = Int(rgb[4*i+1]), b = Int(rgb[4*i+2])
                let span = r-b
                guard r >= 58, span >= 40, 100*span >= 46*r,
                      100*(g-b) >= 10*span, 100*(g-b) <= 66*span else { continue }
                orange[i] = true
                mask[i] = true
                mask[i-1] = true; mask[i+1] = true
                mask[i-w] = true; mask[i+w] = true
            }
        }
        var balls = [Ball]()
        var queue = [Int]()
        for seed in mask.indices where mask[seed] {
            queue.removeAll(keepingCapacity: true)
            queue.append(seed)
            mask[seed] = false
            var x0 = w, x1 = 0, y0 = h, y1 = 0, count = 0, cursor = 0
            while cursor < queue.count {
                let i = queue[cursor]
                cursor += 1
                if orange[i] {
                    let x = i%w, y = i/w
                    x0 = min(x0,x); x1 = max(x1,x)
                    y0 = min(y0,y); y1 = max(y1,y)
                    count += 1
                }
                for j in [i-1,i+1,i-w,i+w] where mask[j] {
                    mask[j] = false
                    queue.append(j)
                }
            }
            let width = x1-x0+1, height = y1-y0+1
            let diameter = Double(width+height)/2
            guard count >= 20, diameter >= 6, diameter <= 0.26*Double(min(w,h)) else { continue }
            let roundness = Double(min(width,height))/Double(max(width,height))
            let fill = Double(count)/Double(width*height)
            guard roundness >= 0.64, fill >= 0.33, fill < 0.94 else { continue }
            let cx = Double(x0+x1+1)/2, cy = Double(y0+y1+1)/2
            var outside = 0, sumX = 0, sumY = 0
            for i in queue where orange[i] {
                sumX += i%w; sumY += i/w
                let dx = (Double(i%w)+0.5-cx)/Double(width)
                let dy = (Double(i/w)+0.5-cy)/Double(height)
                if dx*dx+dy*dy > 0.28 { outside += 1 }
            }
            guard Double(outside)/Double(count) < 0.09 else { continue }
            let quality = roundness * (1-abs(fill-0.74))
            // Blend the box center and color centroid to damp compression noise at the edge.
            let x = (cx + Double(sumX)/Double(count)+0.5)/2
            let y = (cy + Double(sumY)/Double(count)+0.5)/2
            balls.append(Ball(center: CGPoint(x: x/Double(w), y: y/Double(h)),
                              radius: diameter/(2*Double(h)), quality: quality))
        }
        return Array(balls.sorted { $0.quality > $1.quality }.prefix(16))
    }
}

/// Constant-velocity Kalman filter with a shared 2x2 covariance for x/y.
/// Coordinates use image height as the unit. Only observations enter path.
struct BallMotion: Sendable {
    let position: CGPoint
    let velocity: CGPoint
    private let pp: Double, pv: Double, vv: Double

    init(_ ball: Ball, aspect: Double) {
        position = CGPoint(x: ball.center.x*aspect, y: ball.center.y)
        velocity = .zero
        pp = pow(0.35*ball.radius,2)
        pv = 0
        vv = pow(45*ball.radius,2)
    }

    private init(_ p: CGPoint, _ v: CGPoint, _ a: Double, _ b: Double, _ c: Double) {
        position = p
        velocity = v
        pp = a
        pv = b
        vv = c
    }

    func update(_ ball: Ball, aspect: Double, dt: Double) -> (state: BallMotion, residual: Double) {
        let x = position.x + dt*velocity.x, y = position.y + dt*velocity.y
        let dx = ball.center.x*aspect-x, dy = ball.center.y-y
        // White acceleration over a time step allows a quick change at release.
        let q = pow(550*ball.radius*dt,2)
        let a = pp + dt*(2*pv + dt*(vv + q/4))
        let b = pv + dt*(vv + q/2)
        let c = vv + q
        let variance = a + pow(0.35*ball.radius,2)
        let gain = a/variance, rate = b/variance
        let corrected = CGPoint(x: x + gain*dx, y: y + gain*dy)
        let speed = CGPoint(x: velocity.x + rate*dx, y: velocity.y + rate*dy)
        let state = BallMotion(corrected, speed, (1-gain)*a, (1-gain)*b, c-rate*b)
        return (state, hypot(dx,dy)/sqrt(variance))
    }
}

struct Tracking: Sendable {
    var path: [Int:Ball] = [:]
    var suggestions: [Moment:Int] = [:]
    var assisted = Set<Moment>()
    var usedProfile = false

    private struct Node {
        let i: Int
        let ball: Ball
        var motion: BallMotion
        var score: Double
        var parent: Int?
        var first: Int
        var top: Double
        var bottom: Double
    }

    static func analyze(_ frames: [Sample], hand: Hand, sideView: Bool = false) -> Tracking {
        guard let aspect = frames.first?.right.aspect else { return Tracking() }
        var result = linkedPath(frames, hand: hand, aspect: aspect)
        var anchors = result.events(frames, hand: hand, aspect: aspect)
        let patchTrack = result.path.values.contains { $0.source == .patch }
        if patchTrack {
            let detector = PhaseDetector(frames: frames, hand: hand, path: result.path)
            if let peak = detector.reach(), let flight = detector.flight(at: peak) {
                if anchors[.release] == nil {
                    anchors[.release] = peak
                    // Discard late distractors, leaving gaps between actual observations.
                    result.path = result.path.filter { $0.key < flight[0].0 }
                    for (i,ball) in flight { result.path[i] = ball }
                }
            } else if anchors[.release] == nil {
                anchors.removeValue(forKey: .lift)
            }
            if let release = anchors[.release], let gather = detector.gather(before: release) {
                anchors[.lift] = gather
            }
            if sideView, anchors[.release] == nil, let shot = detector.profileShot() {
                anchors[.lift] = shot.lift
                anchors[.release] = shot.release
                result.path = result.path.filter { $0.key <= shot.confirmed }
                result.usedProfile = true
            }
        }
        // Supplementary boxes may confirm a short exit without winning the
        // full-track ranking. Search those observations before discarding them.
        if anchors[.release] == nil, frames.contains(where: { $0.candidates.contains { $0.source == .patch } }),
           let exit = PhaseDetector(frames: frames, hand: hand, path: result.path).upwardExit(),
           let first = exit.observations.keys.min() {
            // Keep a connected approach to the hold, never an unrelated
            // earlier track separated by a long gap or a jump in position.
            var next = first
            let lead = result.path.keys.filter { $0 < first }.sorted(by: >)
            for i in lead {
                let dt = frames[next].seconds-frames[i].seconds
                guard dt > 0, dt <= 0.09, let ball = result.path[i],
                      let later = exit.observations[next] ?? result.path[next],
                      ball.distance(to: later.center, aspect: aspect) < (1+85*dt)*later.radius
                    else { break }
                next = i
            }
            result.path = result.path.filter { $0.key >= next && $0.key < first }
            result.path.merge(exit.observations) { _, new in new }
            anchors[.release] = exit.release
            anchors[.lift] = PhaseDetector(frames: frames, hand: hand, path: result.path)
                .gather(before: exit.release)
            result.assisted.insert(.release)
        }
        if patchTrack || !result.assisted.isEmpty {
            if let release = anchors[.release],
               let caught = PhaseDetector(frames: frames, hand: hand, path: result.path)
                    .catchReversal(before: release),
               (anchors[.lift] ?? -1) < caught.lift {
                anchors[.lift] = caught.lift
                result.path = result.path.filter { $0.key >= caught.lift }
                result.path.merge(caught.incoming) { _, new in new }
            }
            if let release = anchors[.release] {
                result.followFlight(frames, release: release, aspect: aspect)
            }
            result.assisted = Set(anchors.keys)
            if anchors.isEmpty {
                // The secondary pass did not find a shot. Do not display a
                // speculative trail of hand, clothing or background patches.
                var original = frames
                for i in original.indices { original[i].candidates.removeAll { $0.source == .patch } }
                return analyze(original, hand: hand)
            }
        }
        result.suggestions = PhaseDetector(frames: frames, hand: hand, path: result.path).detect(anchors: anchors)
        return result
    }

    /// Match actual observations to the initial flight. The forecast is
    /// only a search center. A gap never adds a predicted ball to the path.
    mutating func followFlight(_ frames: [Sample], release: Int, aspect: Double) {
        let second = path.keys.filter { $0 > release }.min() ?? release
        var start = second == release ? release-1 : release
        var end = second
        guard var a = path[start], var b = path[end] else { return }
        for i in (release+1)..<frames.count {
            let dt = frames[end].seconds-frames[start].seconds
            let t = frames[i].seconds-frames[start].seconds
            let dy = b.center.y-a.center.y
            guard dt > 0, dt <= 0.09, dy < -0.25*b.radius,
                  frames[i].seconds-frames[release].seconds <= 0.26,
                  t-dt <= 0.085 else { break }
            if i == second { continue }
            let target = CGPoint(x: a.center.x+(b.center.x-a.center.x)*t/dt,
                                 y: a.center.y+dy*t/dt)
            func error(_ ball: Ball) -> Double { ball.distance(to: target, aspect: aspect) }
            let match = frames[i].candidates.filter { ball in
                (i < second || ball.source != .patch) && (0.60...1.65).contains(ball.radius/b.radius) &&
                    ball.center.y < (i < second ? a : b).center.y-0.20*b.radius &&
                    error(ball) < 1.15*b.radius
            }.min { error($0) < error($1) }
            if path[i] == nil { path[i] = match }
            if i > second, let ball = path[i] {
                guard error(ball) < 1.15*b.radius else { break }
                a = b
                b = ball
                start = end
                end = i
            }
        }
    }

    private func events(_ frames: [Sample], hand: Hand, aspect: Double) -> [Moment:Int] {
        struct Point {
            let i: Int, time: Double, ball: Ball
            let wristGap: Double?
            let aboveShoulder: Bool
            var held: Bool { (wristGap ?? .infinity) <= 2.5 }
            var y: Double { ball.center.y }
        }
        let points: [Point] = path.keys.sorted().map { i in
            let frame = frames[i], ball = path[i]!, pose = frame.pose(hand)
            let gap = pose.points[.wrist].map { ball.distance(to: $0, aspect: aspect)/ball.radius }
            let high = pose.points[.shoulder].map { ball.center.y < $0.y-ball.radius } ?? false
            return Point(i: i, time: frame.seconds, ball: ball, wristGap: gap, aboveShoulder: high)
        }
        guard points.count >= 5 else { return [:] }
        var release: Int?
        // The first separated frame must be followed by increasing separation.
        // A missing wrist is unknown, never evidence that the ball was released.
        for j in 2..<(points.count-1) {
            let a = points[j-1], b = points[j]
            // A missing confirmation frame can be skipped, never used as a
            // release. Both the estimate and its confirmation require a wrist.
            let k = points[j+1].wristGap == nil ? j+2 : j+1
            guard k < points.count else { continue }
            let c = points[k]
            guard let gap = b.wristGap, let next = c.wristGap,
                  a.held, b.aboveShoulder, gap > 2.5, next > gap+0.25,
                  b.time-a.time <= 0.085, c.time-b.time <= 0.085,
                  a.y-b.y > 0.12*b.ball.radius, a.y-c.y > 0.6*b.ball.radius,
                  points[max(0,j-4)..<j].filter({ $0.held }).count >= 2 else { continue }
            // A brief wrist swap or a shrinking box can look like separation.
            // Check the physical gap using one shared radius, then veto an
            // immediate return to the hand when subsequent frames are present.
            let scale = [a.ball.radius,b.ball.radius,c.ball.radius].sorted()[1]
            guard let prevGap = a.wristGap,
                  gap*b.ball.radius - prevGap*a.ball.radius > 0.16*scale,
                  next*c.ball.radius - gap*b.ball.radius > 0.15*scale else { continue }
            let returns = points.dropFirst(k+1).prefix { $0.time-b.time <= 0.135 }
            if returns.contains(where: { $0.held }) { continue }
            release = j
            break
        }

        // Scan back from the release (or highest held position) to the last
        // low point before a sustained rise. Let a short set-point pause pass.
        var marks: [Moment:Int] = [:]
        if let release { marks[.release] = points[release].i }
        let held = points.indices.filter { $0 < (release ?? points.count) && points[$0].held }
        guard let peak = held.min(by: { points[$0].y < points[$1].y }) else { return marks }
        let high = points[peak]
        // A dribble can rise several radii while still below the chest.
        // Without a confirmed release require a held ball at shoulder height.
        if release == nil && !held.contains(where: { j in
            let p = points[j]
            guard abs(p.time-high.time) < 0.15,
                  let shoulder = frames[p.i].pose(hand).points[.shoulder] else { return false }
            return p.y <= shoulder.y + p.ball.radius
        }) { return marks }
        var bottom = peak
        for j in (0..<peak).reversed() {
            let p = points[j]
            // Do not let a dribble rebound or pass before the gather become
            // the start of a shot. Retain short occlusions during the lift.
            if !p.held && !points[j+1].held { break }
            if high.time-p.time > 1.35 || points[bottom].y-p.y > 0.7*p.ball.radius { break }
            if p.y > points[bottom].y { bottom = j }
        }
        let low = points[bottom]
        guard low.y-high.y >= low.ball.radius*2.4, peak-bottom >= 3,
              held.filter({ $0 >= bottom && $0 <= peak }).count >= 3 else { return marks }
        for j in max(1,bottom)..<peak {
            let p = points[j], prior = points[j-1]
            let window = points[j...peak].prefix { $0.time-p.time <= 0.18 }
            guard window.count >= 3, let last = window.last, prior.time < p.time, p.time-prior.time <= 0.085, prior.held,
                  prior.y >= p.y+low.ball.radius*0.07,
                  prior.y-last.y > low.ball.radius*0.85,
                  window.prefix(3).contains(where: { $0.held }),
                  window.allSatisfy({ $0.y <= prior.y+0.15*low.ball.radius }) else { continue }
            marks[.lift] = p.i
            break
        }
        return marks
    }
}

extension Tracking {
    /// Retry a missed shot on a single raised-arm track. Only the portion
    /// moving with the wrists can accumulate possession evidence. Later
    /// flight boxes cannot outvote a shorter, better supported hold.
    static func associated(_ frames: [Sample], hand: Hand) -> Tracking? {
        let bodies = frames.map { BodyCandidate(left:$0.left, right:$0.right) }
        let sizes = bodies.compactMap(\.size).sorted()
        guard sizes.count >= 3, let aspect = frames.first?.right.aspect else { return nil }
        let unit = sizes[sizes.count/2]
        func time(_ i: Int) -> Double { frames[i].seconds }
        func gap(_ ball: Ball, _ point: CGPoint) -> Double {
            ball.distance(to: point,aspect:aspect)/unit
        }
        struct Link {
            let index: Int
            let ball: Ball
            let near: Bool
            var score: Double
            var parent: Int?
        }
        var nodes = [Link]()
        var winner: Int?
        var confirmed: Int?
        for (i,f) in frames.enumerated() {
            let end = nodes.count
            let body = bodies[i]
            let wrist = body.midpoint(.wrist)
            for ball in f.candidates {
                let radius = ball.radius/unit
                guard (0.115...0.32).contains(radius) else { continue }
                let d = wrist.map { gap(ball,$0) } ?? .infinity
                let held = d < min(0.5,2.65*radius)
                let independent = ball.source != .patch
                let high = wrist.map { $0.y < (body.midpoint(.shoulder)?.y ?? 0) } ?? false
                let offset = high ? 0.17*unit : 0
                let error = wrist.map { gap(ball,CGPoint(x:$0.x,y:$0.y-offset)) } ?? 1
                // At full extension, fingertips and moving sleeves often
                // generate patch boxes. Do not reward these for lingering.
                let patch = high && !independent
                let support = held ? (patch ? 1.05 : 2.3)-6*error : -1.6
                let evidence = support + (independent ? 1.05 : 0) + 0.3*ball.quality
                var node = Link(index:i, ball:ball, near:held, score:evidence, parent:nil)
                for j in (0..<end).reversed() {
                    let prev = nodes[j], dt = time(i)-time(prev.index)
                    if dt > 0.14 { break }
                    let travel = gap(ball,prev.ball.center)
                    let rise = (prev.ball.center.y-ball.center.y)/unit
                    guard dt > 0, rise >= -0.14, travel < 0.18+8*dt,
                          abs(ball.center.x-prev.ball.center.x)*aspect/unit < 0.16+4*dt else { continue }
                    let cost = 0.7*abs(log(ball.radius/prev.ball.radius)) + 2*(travel-rise)
                        + 0.5*Double(i-prev.index-1)
                    let score = prev.score + evidence + rise - cost
                    if score > node.score { node.score = score; node.parent = j }
                }
                if held, let s = body.midpoint(.shoulder), let w = wrist,
                   s.y-w.y > 0.24*unit, w.y-ball.center.y > (independent ? -0.06 : 0.09)*unit,
                   node.score > (winner.map { nodes[$0].score } ?? 0) {
                    winner = nodes.count
                    if independent { confirmed = winner }
                }
                nodes.append(node)
            }
        }
        // Once the real ball exits, a follow-through can generate many
        // wrist patches. Prefer the last verified overhead contact.
        if let confirmed { winner = confirmed }
        guard let end = winner else { return nil }
        var path = [Int:Ball](), contact = [Int]()
        while let j = winner {
            let node = nodes[j]
            path[node.index] = node.ball
            if node.near { contact.append(node.index) }
            winner = node.parent
        }
        let top = nodes[end].index
        contact.reverse()
        guard contact.count >= 4, let start = contact.first,
              time(top)-time(start) >= 0.09, let first = path[start],
              first.center.y-nodes[end].ball.center.y > 0.42*unit,
              let shoulder = bodies[top].midpoint(.shoulder),
              contact.contains(where: { i in
                  guard let w = bodies[i].midpoint(.wrist), let s = bodies[i].midpoint(.shoulder),
                        let high = bodies[top].midpoint(.wrist) else { return false }
                  return (w.y-s.y)-(high.y-shoulder.y) > 0.35*unit
              }) else { return nil }
        // Continue up from the last contact, with bounded gaps and scale.
        // A second ball moving horizontally across the hands must not win.
        var last = top
        for i in frames.indices where i > top {
            let dt = time(i)-time(last)
            guard dt > 0, dt <= 0.115, time(i)-time(top) <= 0.30, let prior = path[last] else { break }
            let previous = path.keys.filter { $0 < last }.max().flatMap { path[$0] }
            let matches = frames[i].candidates.compactMap { b -> (Ball,Double)? in
                let rise = (prior.center.y-b.center.y)/unit
                let dx = abs(b.center.x-prior.center.x)*aspect/unit
                guard (0.115...0.32).contains(b.radius/unit), (0.55...1.8).contains(b.radius/prior.radius),
                      rise > 0.025, rise <= 0.16+16*dt, dx < 0.12+5*dt, dx < rise+0.08 else { return nil }
                if let previous, b.source == .patch {
                    let v = (prior.center.x-previous.center.x)*aspect/unit
                    if abs(v) > 0.09 && dx > 0.11 && v*(b.center.x-prior.center.x) < 0 { return nil }
                }
                return (b,dx + 0.15*abs(log(b.radius/prior.radius)) - 0.1*b.quality + (b.source == .patch ? 0.22 : 0))
            }.sorted { $0.1 < $1.1 }
            guard let (b,cost) = matches.first else { continue }
            if matches.dropFirst().contains(where: { $0.1 < cost+0.07 && gap(b,$0.0.center) > 0.24 }) { break }
            path[i] = b
            last = i
        }
        guard path.values.contains(where: { $0.source != .patch }) else { return nil }
        path = Basketball.bridge(path,in:frames,seed:top)
        let detector = PhaseDetector(frames:frames, hand:hand, path:path)
        let release = detector.separation(near:top, scale:unit)
        // When the ball exits the frame, a verified rise can stand alone.
        // Require non-patch evidence near the hands for lift-only estimates.
        let solid = contact.filter { path[$0]?.source != .patch }
        guard release != nil || solid.contains(where: { time(top)-time($0) < 0.14 }) else { return nil }
        var marks = [Moment:Int]()
        if let release { marks[.release] = release }
        if let lift = detector.associatedLift(before:top, scale:unit) {
            marks[.lift] = lift
        }
        guard !marks.isEmpty else { return nil }
        return Tracking(path:path, suggestions:detector.detect(anchors:marks), assisted:Set(marks.keys))
    }
}

extension Tracking {
    // Keep the best predecessor of every candidate. A persistent static object
    // cannot win just because it was visible longer than the shot.
    static func linkedPath(_ frames: [Sample], hand: Hand, aspect: Double, rising: Bool = false) -> Tracking {
        var nodes = [Node]()
        var winner: Int?
        var best = 0.0
        for (i, frame) in frames.enumerated() {
            let pose = frame.pose(hand)
            let end = nodes.count
            for ball in frame.candidates {
                let r = ball.radius
                let y = ball.center.y
                let held = pose.points[.wrist].map { ball.distance(to: $0, aspect: aspect) < 2.65*r } ?? false
                if let s = pose.points[.shoulder], let hip = pose.points[.hip] {
                    let torso = hypot((s.x-hip.x)*aspect,s.y-hip.y)
                    if torso > 0.08 && !(0.09...0.39).contains(r/torso) { continue }
                }
                let base = ball.quality + (held ? (rising ? 0.4 : 2.0) : 0)
                var node = Node(i: i, ball: ball, motion: BallMotion(ball,aspect: aspect), score: base, first: i, top: y, bottom: y)
                for j in (0..<end).reversed() {
                    let prev = nodes[j]
                    let dt = frame.seconds-frames[prev.i].seconds
                    if dt > 0.145 { break }
                    if dt > 0.115 && !held { continue }
                    let size = (r + prev.ball.radius)/2
                    let drift = abs(r-prev.ball.radius)/size
                    let step = prev.ball.distance(to: ball.center, aspect: aspect)/size
                    guard dt > 0, step < 0.85+dt*100, drift < 0.43 else { continue }
                    if rising {
                        let dx = abs(ball.center.x-prev.ball.center.x)*aspect
                        guard y-prev.top < 0.68*r, dx < (0.60+22*dt)*r else { continue }
                    }
                    let update = prev.motion.update(ball, aspect: aspect, dt: dt)
                    let deviation = update.residual
                    if dt > 0.08 && deviation > 3.5 { continue }
                    let rise = min(2, max(0, (prev.ball.center.y-y)/size))
                    let penalty = 1.6*drift + 0.42*deviation + 0.48*Double(i-prev.i-1)
                    let score = prev.score + base + (rising ? 2.0 : 1.0)*rise - penalty
                    if score > node.score {
                        node.score = score
                        node.motion = update.state
                        node.parent = j
                        node.first = prev.first
                        node.top = min(prev.top,y)
                        node.bottom = max(prev.bottom,y)
                    }
                }
                let range = (node.bottom-node.top)/r
                // A long-lived small background blob must not outrank a
                // short, large upward excursion near the hands.
                let rank = node.score * min(1,range/7)
                if range > 1.2, i-node.first >= 3, rank > best {
                    best = rank
                    winner = nodes.count
                }
                nodes.append(node)
            }
        }
        var result = Tracking()
        while let j = winner {
            let node = nodes[j]
            result.path[node.i] = node.ball
            winner = node.parent
        }
        return result
    }
}

extension Tracking {
    /// A short ascending track can help a person find the relevant frames
    /// even when defenders obscure both arms. It cannot establish ownership.
    static func flightReview(in frames: [Sample]) -> FlightReview? {
        flightReviews(in:frames).first
    }

    static func flightReviews(in frames: [Sample]) -> [FlightReview] {
        guard let aspect = frames.first?.right.aspect else { return [] }
        func learned(_ b: Ball) -> Bool { b.source == .model || b.source == .both }
        var candidates = [(review: FlightReview, score: Double)]()
        var first: (frame: Int, ball: Ball)?
        for (j,f) in frames.enumerated() {
            var best: (review: FlightReview, score: Double)?
            for b in f.candidates where learned(b) && b.center.y < 0.36 {
                let r = b.radius
                func neighbors(_ direction: Int) -> [(Int,Ball,Double)] {
                    var result = [(Int,Ball,Double)]()
                    for i in stride(from:j+direction,to:direction > 0 ? frames.count : -1,by:direction) {
                        let dt = abs(frames[i].seconds-f.seconds)
                        if dt > 0.085 { break }
                        guard dt > 0 else { continue }
                        for other in frames[i].candidates where other.source != .patch {
                            let rise = (b.center.y-other.center.y)*Double(direction)/r
                            let dx = abs(b.center.x-other.center.x)*aspect/r
                            guard (0.62...1.55).contains(other.radius/r), rise > 0.65,
                                  (16...105).contains(rise/dt), dx < 0.35+rise else { continue }
                            result.append((i,other,dt))
                        }
                    }
                    return result
                }
                let prior = neighbors(-1), later = neighbors(1)
                for (i,a,dt) in prior {
                    for (k,c,span) in later where learned(a) || learned(c) {
                        let t = dt/(dt+span)
                        let middle = CGPoint(x:a.center.x+(c.center.x-a.center.x)*t,
                                             y:a.center.y+(c.center.y-a.center.y)*t)
                        let deviation = b.distance(to:middle,aspect:aspect)/r
                        let rise = (a.center.y-c.center.y)/r
                        guard deviation < 0.85, rise > 2.4 else { continue }
                        if let seed = first {
                            if f.seconds-frames[seed.frame].seconds > 0.24 ||
                                abs(seed.ball.center.x-b.center.x)*aspect > 6*r { return [] }
                        } else { first = (j,b) }
                        let score = rise/(span+dt) - 15*deviation
                        if score > (best?.score ?? 0) {
                            best = (FlightReview(index:j,ball:b,prior:.init(index:i,ball:a),
                                                 later:.init(index:k,ball:c)),score)
                        }
                    }
                }
            }
            if let best { candidates.append(best) }
        }
        // Peak speed can occur just before the gap opens. Keep adjacent
        // observations of the same flight for an independent pixel check.
        return candidates.sorted { $0.score > $1.score }.map { $0.review }
    }
}
