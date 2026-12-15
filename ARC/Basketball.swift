import Foundation
import CoreGraphics
import ImageIO

/// A small second-stage detector trained on basketball patches. The radial
/// descriptor is rotation invariant and uses the same code at training time.
struct Basketball {
    let width: Int
    let height: Int
    private let pixels: [UInt8]

    init?(_ jpeg: Data) {
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let scale = min(1.0, 360.0 / Double(max(image.width,image.height)))
        let w = Int(Double(image.width)*scale), h = Int(Double(image.height)*scale)
        guard w >= 16, h >= 16,
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: 4*w, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        width = w
        height = h
        pixels = Array(UnsafeBufferPointer(start: data, count: w*h*4))
    }

    struct Ring {
        let offsets: [(Int,Int,Int,Int)]
        let pad: Int
        let radius: Int
        init(radius: Int, width: Int) {
            self.radius = radius
            pad = Int(ceil(1.5*Double(radius)))
            offsets = (0..<16).map { i in
                let theta = Double(i) * .pi / 8
                func offset(_ r: Double) -> Int {
                    let distance = r * Double(radius)
                    let x = Int((cos(theta)*distance).rounded())
                    let y = Int((sin(theta)*distance).rounded())
                    return 4*(x+y*width)
                }
                return (offset(0.45),offset(0.80),offset(1.18),offset(1.48))
            }
        }
    }

    func features(_ x: Int, _ y: Int, _ ring: Ring) -> [Double] {
        let index = 4*(x+y*width)
        func contrast(_ a: Int, _ b: Int) -> Double {
            let delta = abs(Int(pixels[a])-Int(pixels[b])) + abs(Int(pixels[a+1])-Int(pixels[b+1]))
                + abs(Int(pixels[a+2])-Int(pixels[b+2]))
            return min(1, Double(delta)/180)
        }
        func warmth(_ i: Int) -> Double {
            let red = Int(pixels[i]), green = Int(pixels[i+1]), blue = Int(pixels[i+2])
            return max(-1, min(1, Double(2*red-green-blue)/95))
        }
        var previous = 0, tangent = 0.0, radial = 0.0
        var inner = 0.0, boundary = 0.0, outer = 0.0, peak = 0.0
        var color = 0.0, surround = 0.0, strong = 0.0, red = 0.0, texture = 0.0
        for (a,b,c,d) in ring.offsets {
            let first = contrast(index+a,index+b)
            let edge = contrast(index+b,index+c)
            let last = contrast(index+c,index+d)
            let warm = warmth(index+a)
            if previous != 0 {
                let along = contrast(previous, index+b)
                tangent += along
                radial += max(0,edge-along)
            }
            previous = index+b
            inner += first
            boundary += edge
            outer += last
            peak += max(0,edge-max(first,last))
            if edge > 0.30 { strong += 1 }
            color += warm
            if warm > 0.24 { red += 1 }
            surround += warmth(index+d)
            texture += contrast(index,index+a)
        }
        return [inner,boundary,outer,peak,strong,color,red,surround,texture,tangent,radial].map { $0/16 }
    }

    // Coefficients from scripts/train-basketball.swift. Scores rank candidates,
    // they are not calibrated probabilities of possession or release.
    static let weights: [Double] = [-1.17407, -0.42966, 2.10096, 1.49318, -0.17232, 3.6835, 11.64687, -8.82029, -3.56197, 0.45503, -9.39804, 0.02111]

    func score(_ x: Int, _ y: Int, _ ring: Ring) -> Double {
        let vector = features(x,y,ring)
        var value = Self.weights[0]
        for i in vector.indices { value += vector[i] * Self.weights[i+1] }
        return value
    }
}

#if !TRAIN_BASKETBALL
extension Basketball {
    // The center of a moving ball changes against both nearby backgrounds.
    // Contrast with the surrounding annulus suppresses pans and large moving
    // objects. Use a two-frame separation to tolerate duplicated video frames.
    func motion(_ x: Int, _ y: Int, _ ring: Ring, _ before: Basketball, _ after: Basketball) -> Double {
        let center = 4*(x+y*width)
        func change(_ index: Int) -> Double {
            func distance(_ other: Basketball) -> Int {
                abs(Int(pixels[index])-Int(other.pixels[index])) +
                abs(Int(pixels[index+1])-Int(other.pixels[index+1])) +
                abs(Int(pixels[index+2])-Int(other.pixels[index+2]))
            }
            return min(1, Double(min(distance(before),distance(after)))/170)
        }
        var core = change(center), outside = 0.0
        for k in stride(from: 0, to: 16, by: 2) {
            let (a,b,_,d) = ring.offsets[k]
            core += change(center+a) + change(center+b)
            outside += change(center+d)
        }
        return core/17 - 0.75*outside/8
    }

    // Search near hands and the upward flight corridor. All boxes come from
    // observed image pixels. No synthetic points are returned to the tracker.
    func candidates(for frame: Sample, torso: Double, before: Basketball?, after: Basketball?,
                    sideAnchor: CGPoint?) -> [Ball] {
        let aspect = frame.right.aspect
        let unit = torso * Double(height)
        let body = BodyCandidate(left: frame.left, right: frame.right)
        guard let s = sideAnchor ?? body.midpoint(.shoulder), unit >= 18 else { return [] }
        let wrists = [frame.left,frame.right].compactMap { $0.points[.wrist] }
        let high = wrists.contains { $0.y < s.y } || wrists.isEmpty
        let anchors = wrists.isEmpty ? [s] : wrists
        // The near arm can mask the far wrist in profile. Continue searching
        // the area above the torso, without filling in any missing joints.
        let left, right, top, bottom: Double
        if sideAnchor != nil {
            left = s.x*Double(width)-1.65*unit
            right = s.x*Double(width)+1.65*unit
            top = s.y*Double(height)-2.65*unit
            bottom = s.y*Double(height)+1.30*unit
        } else {
            left = Double(width) * anchors.map(\.x).min()! - (high ? 1.1 : 0.55)*unit
            right = Double(width) * anchors.map(\.x).max()! + (high ? 1.1 : 0.55)*unit
            top = Double(height) * anchors.map(\.y).min()! - (high ? 1.55 : 0.6)*unit
            bottom = Double(height) * anchors.map(\.y).max()! + (wrists.isEmpty ? 1.35 : 0.5)*unit
        }
        var proposals = [Ball]()
        for scale in [0.16,0.20,0.245] {
            let radius = max(4, Int((scale*unit).rounded()))
            let ring = Ring(radius: radius, width: width)
            let step = max(2, Int(Double(radius)*0.40))
            let y0 = max(ring.pad,Int(top)), y1 = min(height-ring.pad,Int(bottom))
            let x0 = max(ring.pad,Int(left)), x1 = min(width-ring.pad,Int(right))
            for y in stride(from: y0, to: y1, by: step) {
                for x in stride(from: x0, to: x1, by: step) {
                    var value = score(x,y,ring)
                    if let before, let after {
                        let delta = motion(x,y,ring,before,after)
                        value = min(2.5, max(-1.5,value)) * 0.55 + 6.5*delta
                    }
                    guard value > 1.45 else { continue }
                    let center = CGPoint(x: Double(x)/Double(width), y: Double(y)/Double(height))
                    proposals.append(Ball(center: center, radius: Double(radius)/Double(height),
                                          quality: min(2.1,0.15+0.38*value), source: .patch))
                }
            }
        }
        var selected = [Ball]()
        for candidate in proposals.sorted(by: { $0.quality > $1.quality }) {
            if selected.contains(where: { $0.distance(to: candidate.center, aspect: aspect) < 1.4*candidate.radius }) { continue }
            selected.append(candidate)
            if selected.count >= 6 { break }
        }
        return selected
    }

    // Recover short, bracketed gaps only. The time-weighted position limits
    // the search. The center must match the held ball's appearance, with
    // visible contrast outside the ball. Never return the prediction alone.
    static func bridge(_ path: [Int:Ball], in frames: [Sample], seed: Int) -> [Int:Ball] {
        guard let held = path[seed], let image = Basketball(frames[seed].jpeg) else { return path }
        let color = image.coreColor(held)
        guard !color.isEmpty else { return path }
        var result = path
        let indices = path.keys.sorted()
        for (a,b) in zip(indices,indices.dropFirst()) where a >= seed && b > a+1 {
            let span = frames[b].seconds-frames[a].seconds
            guard span > 0, span <= 0.15, let from = path[a], let to = path[b] else { continue }
            for i in (a+1)..<b {
                let t = (frames[i].seconds-frames[a].seconds)/span
                guard t > 0, t < 1, let current = Basketball(frames[i].jpeg) else { continue }
                let center = CGPoint(x: from.center.x+t*(to.center.x-from.center.x),
                                     y: from.center.y+t*(to.center.y-from.center.y))
                let radius = min(held.radius,from.radius+t*(to.radius-from.radius))
                result[i] = current.match(color, near: center, radius: radius)
            }
        }
        return result
    }

    /// Look back from an assisted lift for a visible low hold. Limit the
    /// search to observed wrists and require consistent ball appearance in
    /// at least three nearby frames. This pass never changes event times.
    static func restoreHold(_ path: [Int:Ball], in frames: [Sample], lift: Int) -> [Int:Ball] {
        guard let first = path.keys.min(), first > 0, first <= lift,
              frames[lift].seconds-frames[first].seconds < 0.16 else { return path }
        let aspect = frames[lift].right.aspect
        func wrist(_ i: Int) -> CGPoint? {
            BodyCandidate(left: frames[i].left,right: frames[i].right).midpoint(.wrist)
        }
        var colors = [[Int]](), sizes = [Double]()
        for i in path.keys.sorted() where i >= lift && frames[i].seconds-frames[lift].seconds < 0.20 {
            guard let ball = path[i], let w = wrist(i), ball.distance(to: w, aspect: aspect) < 2*ball.radius,
                  let image = Basketball(frames[i].jpeg) else { continue }
            let sample = image.coreColor(ball)
            guard !sample.isEmpty else { continue }
            colors.append(sample)
            sizes.append(ball.radius)
            if colors.count == 5 { break }
        }
        guard colors.count >= 3 else { return path }
        let color = (0..<3).map { c in colors.map { $0[c] }.sorted()[colors.count/2] }
        guard colors.filter({ abs($0[0]-color[0])+abs($0[1]-color[1])+abs($0[2]-color[2]) < 70 }).count >= 3
            else { return path }
        let radius = sizes.sorted()[sizes.count/2]
        var result = path
        var next = first
        for i in (0..<first).reversed() {
            let dt = frames[next].seconds-frames[i].seconds
            guard dt > 0, dt <= 0.085, frames[lift].seconds-frames[i].seconds <= 0.26 else { break }
            guard let w = wrist(i), let image = Basketball(frames[i].jpeg),
                  let ball = image.match(color, near: w, radius: radius), let later = result[next],
                  ball.distance(to: later.center,aspect: aspect) < (0.85+32*dt)*radius else { continue }
            result[i] = ball
            next = i
        }
        return result
    }

    private func coreColor(_ ball: Ball) -> [Int] {
        let x = Int((ball.center.x*Double(width)).rounded())
        let y = Int((ball.center.y*Double(height)).rounded())
        let ring = Ring(radius: Int((ball.radius*Double(height)).rounded()), width: width)
        guard ring.radius >= 4, x >= ring.pad, x < width-ring.pad,
              y >= ring.pad, y < height-ring.pad else { return [] }
        let index = 4*(x+y*width)
        return (0..<3).map { channel in
            let samples = ring.offsets.map { Int(pixels[index+$0.0+channel]) }.sorted()
            return samples[samples.count/2]
        }
    }

    private func match(_ color: [Int], near point: CGPoint, radius: Double) -> Ball? {
        let r = Int((radius*Double(height)).rounded())
        guard r >= 4 else { return nil }
        let ring = Ring(radius: r, width: width)
        let cx = Int((point.x*Double(width)).rounded()), cy = Int((point.y*Double(height)).rounded())
        func distance(_ p: Int) -> Int {
            abs(Int(pixels[p])-color[0])+abs(Int(pixels[p+1])-color[1])+abs(Int(pixels[p+2])-color[2])
        }
        var best: Ball?
        var bestScore = -Double.infinity
        for y in (cy-r)...(cy+r) where y >= ring.pad && y < height-ring.pad {
            for x in (cx-r)...(cx+r) where x >= ring.pad && x < width-ring.pad {
                let delta = hypot(Double(x-cx),Double(y-cy))/Double(r)
                guard delta <= 0.8 else { continue }
                let index = 4*(x+y*width)
                var core = 0, edge = 0, outside = 0
                for (a,b,_,d) in ring.offsets {
                    if distance(index+a) < 96 { core += 1 }
                    if distance(index+b) < 110 { edge += 1 }
                    if distance(index+d) >= 110 { outside += 1 }
                }
                guard core >= 12, edge >= 7, outside >= 8 else { continue }
                let score = Double(2*core+edge+outside)-10*delta
                guard score > bestScore else { continue }
                bestScore = score
                let center = CGPoint(x: Double(x)/Double(width),y: Double(y)/Double(height))
                best = Ball(center: center, radius: radius, quality: score/64, source: .patch)
            }
        }
        return best
    }

    // Estimate the visible lower edge of a shoe against a locally uniform
    // floor. Use either contrast polarity and reject isolated edges or
    // textured floor patches. Coordinates are relative to frame height.
    func sole(below ankle: CGPoint, torso: Double) -> Double? {
        let unit = torso*Double(height)
        let x = Int((ankle.x*Double(width)).rounded()), y = Int((ankle.y*Double(height)).rounded())
        let spread = Int(0.12*unit), depth = Int(0.76*unit)
        guard spread >= 3, x-spread >= 0, x+spread < width, y >= 0, y+depth+4 < height else { return nil }
        func light(_ i: Int, _ j: Int) -> Int {
            let k = 4*(i+j*width)
            return (Int(pixels[k])+2*Int(pixels[k+1])+Int(pixels[k+2]))/4
        }
        var edges = [Int]()
        for col in (x-spread)...(x+spread) {
            let floor = light(col,y+depth+3)
            guard abs(floor-light(col,y+depth+1)) < 30 else { continue }
            for row in stride(from: y+depth-1, through: y+Int(0.08*unit), by: -1) {
                let contrast = light(col,row)-floor
                if abs(contrast) > 65 && contrast*(light(col,row-1)-floor) > 3000 {
                    edges.append(row)
                    break
                }
            }
        }
        guard edges.count >= spread else { return nil }
        edges.sort()
        let edge = edges[edges.count*3/4]
        guard edge-y < depth-1, edges.filter({ abs($0-edge) <= 2 }).count >= spread/2 else { return nil }
        return Double(edge)/Double(height)
    }

    static func supplement(_ frames: inout [Sample], sideView: Bool) throws {
        let sizes = frames.compactMap { BodyCandidate(left: $0.left,right: $0.right).size }.sorted()
        guard sizes.count >= 5 else { return }
        let torso = sizes[sizes.count/2]
        var cache = [Int:Basketball]()
        var previous: (time: Double, shoulder: CGPoint)?
        for i in frames.indices {
            try Task.checkCancellation()
            cache.removeValue(forKey: i-3)
            for j in [i-2,i,i+2] where frames.indices.contains(j) && cache[j] == nil {
                cache[j] = Basketball(frames[j].jpeg)
            }
            guard let image = cache[i] else { continue }
            func nearby(_ j: Int) -> Basketball? {
                guard let other = cache[j], other.width == image.width, other.height == image.height,
                      abs(frames[i].seconds-frames[j].seconds) <= 0.11 else { return nil }
                return other
            }
            let observed = frames[i].candidates
            let aspect = frames[i].right.aspect
            let body = BodyCandidate(left: frames[i].left, right: frames[i].right)
            if let shoulder = body.midpoint(.shoulder) { previous = (frames[i].seconds, shoulder) }
            let anchor = previous.flatMap { sideView && frames[i].seconds-$0.time <= 0.20 ? $0.shoulder : nil }
            let extra = image.candidates(for: frames[i], torso: torso, before: nearby(i-2),
                                         after: nearby(i+2), sideAnchor: anchor).filter { patch in
                !observed.contains { $0.distance(to: patch.center,aspect: aspect) < 0.75*patch.radius }
            }
            frames[i].candidates += extra
        }
    }
}
#endif

#if !TRAIN_BASKETBALL
extension Basketball {
    // A fast ball can lose its saturated orange color in video compression.
    // Look for a compact change against both neighboring images, with a
    // coherent core and a quieter surround. Score in decoded pixels only.
    func movingDisks(near point: CGPoint, radius: Double, before: Basketball, after: Basketball) -> [Ball] {
        guard before.width == width, after.width == width, before.height == height,
              after.height == height else { return [] }
        let r = Int((radius*Double(height)).rounded())
        guard r >= 4 else { return [] }
        let ring = Ring(radius:r,width:width)
        let x0 = Int(point.x*Double(width)), y0 = Int(point.y*Double(height))
        let step = max(2,r/3)
        var hits = [Ball]()
        for y in stride(from:max(ring.pad,y0-13*r), to:min(height-ring.pad,y0+5*r), by:step) {
            for x in stride(from:max(ring.pad,x0-5*r), to:min(width-ring.pad,x0+5*r), by:step) {
                let at = 4*(x+y*width)
                var red = 0, blue = 0, light = 0, texture = 0
                for (a,_,_,_) in ring.offsets {
                    red += Int(pixels[at+a])
                    blue += Int(pixels[at+a+2])
                    light += Int(pixels[at+a+1])
                    texture += abs(Int(pixels[at+a+1])-Int(pixels[at+1]))
                }
                guard red >= blue-16*24, light > 16*30, light < 16*214, texture < 16*55 else { continue }
                let contrast = motion(x,y,ring,before,after)
                guard contrast > 0.14 else { continue }
                let warmth = min(1,Double(red-blue)/800)
                let quality = 3*contrast + 0.45*warmth - Double(texture)/1600
                guard quality > 0.53 else { continue }
                let center = CGPoint(x:Double(x)/Double(width),y:Double(y)/Double(height))
                hits.append(Ball(center:center,radius:radius,quality:quality,source:.patch))
            }
        }
        var selected = [Ball]()
        for b in hits.sorted(by: { $0.quality > $1.quality }) {
            if selected.contains(where: { b.distance(to:$0.center,aspect:Double(width)/Double(height)) < 1.25*radius }) { continue }
            selected.append(b)
            if selected.count == 6 { break }
        }
        return selected
    }

    // Compare a patch covering the ball and lower hands before a crossing.
    // Compete with stationary, downward and lateral shifts as well as upward
    // ones. A uniform or disappearing patch supplies no motion evidence.
    func risingPatch(near point: CGPoint, radius: Double, next: Basketball,
                     shoulderRise: Double) -> Bool {
        let r = Int((radius * Double(height)).rounded())
        let x = Int((point.x * Double(width)).rounded())
        let y = Int((point.y * Double(height)).rounded())
        guard width == next.width, height == next.height, r >= 4,
              x >= 2*r, x < width-2*r, y >= 2*r, y < height-2*r else { return false }
        // Limit the influence of foreground edges crossing the ball. Sample
        // the inner disk only and bound the cost for large close-ups.
        let step = max(1,r/8)
        var samples = [Int]()
        for j in stride(from:-r, through:r, by:step) {
            for k in stride(from:-r, through:r, by:step) where j*j+k*k <= r*r/4 {
                samples.append(4*((y+j)*width+x+k))
            }
        }
        var up = Int.max, other = Int.max, bestRise = 0
        let minRise = max(0.20*Double(r), shoulderRise*Double(height) + 0.15*Double(r))
        for dy in -r...r {
            for dx in (-r/2)...(r/2) {
                let offset = 4*(dy*width+dx)
                var error = 0
                for i in samples {
                    for c in 0..<3 {
                        error += min(20,abs(Int(pixels[i+c])-Int(next.pixels[i+c+offset])))
                    }
                }
                if dy < 0 {
                    if error < up { up = error; bestRise = -dy }
                } else {
                    other = min(other,error)
                }
            }
        }
        return Double(bestRise) >= minRise && up < samples.count*3*15 && up < other
    }

    static func movingPath(_ reach: Shooter.Reach, hand: Hand) throws -> [Int:Ball] {
        var frames = reach.frames
        let start = frames[reach.first].seconds-0.32
        let end = frames[reach.last].seconds+0.25
        var cache = [Int:Basketball]()
        for i in frames.indices {
            frames[i].candidates = []
            let t = frames[i].seconds
            guard t >= start, t <= end,
                  let a = frames.indices.last(where:{ frames[$0].seconds <= t-0.085 }),
                  let b = frames.indices.first(where:{ frames[$0].seconds >= t+0.085 }),
                  t-frames[a].seconds <= 0.15, frames[b].seconds-t <= 0.15 else { continue }
            try Task.checkCancellation()
            cache = cache.filter { $0.key >= a }
            for j in [a,i,b] where cache[j] == nil { cache[j] = Basketball(frames[j].jpeg) }
            guard let old = cache[a], let now = cache[i], let next = cache[b] else { continue }
            frames[i].candidates = now.movingDisks(near:reach.center,radius:reach.radius,before:old,after:next)
        }
        return Tracking.linkedPath(frames,hand:hand,aspect:frames[0].right.aspect,rising:true).path
    }
}
#endif

#if !TRAIN_BASKETBALL
extension Basketball {
    /// A brief glimpse of the ball can be useful even with no torso.
    /// Only offer navigation. Never infer contact or pose from these pixels.
    static func reviewFlight(in frames: [Sample]) throws -> FlightReview? {
        guard let aspect = frames.first?.right.aspect, frames.count >= 9 else { return nil }
        var found: FlightReview?
        var cache = [Int:Basketball]()
        var searches = 0
        for i in frames.indices {
            try Task.checkCancellation()
            let f = frames[i]
            for b in f.candidates where b.source == .color && b.quality > 0.62 &&
                (0.016...0.10).contains(b.radius) && (0.12...0.36).contains(b.center.y) {
                // Ignore fixed signs and faces that repeat near the same spot.
                let r = b.radius
                if [i-3,i+3].contains(where: { k in
                    frames.indices.contains(k) && frames[k].candidates.contains {
                        b.distance(to:$0.center,aspect:aspect) < 0.65*r
                    }
                }) { continue }
                searches += 1
                guard searches <= 16 else { return nil }
                cache = cache.filter { $0.key >= i-8 }
                func disks(_ k: Int) -> [Ball] {
                    guard frames.indices.contains(k) else { return [] }
                    let t = frames[k].seconds
                    guard let a = frames.indices.last(where:{ frames[$0].seconds <= t-0.08 }),
                          let c = frames.indices.first(where:{ frames[$0].seconds >= t+0.08 }),
                          t-frames[a].seconds < 0.15, frames[c].seconds-t < 0.15 else { return [] }
                    for j in [a,k,c] where cache[j] == nil { cache[j] = Basketball(frames[j].jpeg) }
                    guard let old = cache[a], let now = cache[k], let next = cache[c] else { return [] }
                    return now.movingDisks(near:b.center,radius:r,before:old,after:next)
                }
                guard disks(i).contains(where: { $0.quality > 1.5 && b.distance(to:$0.center,aspect:aspect) < r }),
                      let a = frames.indices.last(where: { frames[$0].seconds <= f.seconds-0.025 }),
                      let c = frames.indices.first(where: { frames[$0].seconds >= f.seconds+0.025 }),
                      f.seconds-frames[a].seconds <= 0.075, frames[c].seconds-f.seconds <= 0.075 else { continue }
                let prior = disks(a).filter { $0.quality > 1 && $0.center.y > b.center.y+0.45*r }
                guard !prior.isEmpty else { continue }
                var next = disks(c).filter { $0.quality > 1.2 }
                // A cropped disk at the top has no complete surround. Use
                // a visible wrist near the prior ball as a separate check.
                if f.people.contains(where: { p in
                    [p.left,p.right].contains { arm in
                        guard let w = arm.points[.wrist] else { return false }
                        return b.distance(to:w,aspect:aspect) < 1.8*r
                    }
                }) {
                    next += frames[c].candidates.filter {
                        $0.source == .color && $0.center.y < 1.3*$0.radius &&
                            (0.55...1.4).contains($0.radius/r)
                    }
                }
                let t = (f.seconds-frames[a].seconds)/(frames[c].seconds-frames[a].seconds)
                var match: FlightReview?
                for high in next where high.center.y < b.center.y-0.8*r {
                    guard let low = prior.first(where: { low in
                        let rise = (low.center.y-high.center.y)/r
                        let middle = CGPoint(x:low.center.x+t*(high.center.x-low.center.x),
                                             y:low.center.y+t*(high.center.y-low.center.y))
                        return (2.1...7).contains(rise) && b.distance(to:middle,aspect:aspect) < 1.05*r &&
                            abs(high.center.x-low.center.x)*aspect < (rise+1)*r
                    }) else { continue }
                    match = FlightReview(index:i,ball:b,prior:.init(index:a,ball:low),later:.init(index:c,ball:high))
                    break
                }
                guard let match else { continue }
                if let previous = found {
                    if f.seconds-frames[previous.index].seconds > 0.18 ||
                        b.distance(to:previous.ball.center,aspect:aspect) > 5*r { return nil }
                } else { found = match }
            }
        }
        return found
    }
}
#endif

#if !TRAIN_BASKETBALL
/// Local evidence of separation is weaker than a verified shooter track.
/// It only positions the playhead for review. It cannot establish a shot.
struct Separation: Sendable {
    enum Evidence: String, Sendable { case opening, wristExit }
    let index: Int
    let evidence: Evidence
}

extension Basketball {
    static func separation(_ flight: FlightReview, in frames: [Sample]) throws -> Separation? {
        let i = flight.index, ball = flight.ball, r = ball.radius
        guard let a = flight.prior, let c = flight.later,
              frames.indices.contains(a.index), frames.indices.contains(c.index), a.index < i, i < c.index,
              r > 0, a.ball.center.y-ball.center.y > 0.7*r,
              ball.center.y-c.ball.center.y > 0.9*r else { return nil }
        let t = frames[i].seconds, aspect = frames[i].right.aspect
        let run = a.index...c.index
        guard run.dropFirst().allSatisfy({ j in
            (0.001...0.075).contains(frames[j].seconds-frames[j-1].seconds)
        }), frames[c.index].seconds-frames[a.index].seconds <= 0.14 else { return nil }
        // Reject returns to the launch area, e.g. a pump fake.
        for f in frames.dropFirst(c.index+1).prefix(while: { $0.seconds-t <= 0.20 }) {
            if f.candidates.contains(where: {
                ($0.source == .model || $0.source == .both) && (0.6...1.6).contains($0.radius/r) &&
                $0.center.y >= ball.center.y && ball.distance(to:$0.center,aspect:aspect) < 3*r
            }) { return nil }
        }
        // Compare with three time-separated images. Requiring two votes
        // tolerates a moving bystander in one of the background samples.
        var background = [Basketball]()
        for offset in [-0.23,-0.17,0.13] {
            try Task.checkCancellation()
            guard let j = frames.indices.min(by: {
                abs(frames[$0].seconds-t-offset) < abs(frames[$1].seconds-t-offset)
            }), abs(frames[j].seconds-t-offset) <= 0.025,
                  let b = Basketball(frames[j].jpeg) else { return nil }
            background.append(b)
        }
        guard let held = Basketball(frames[a.index].jpeg), let now = Basketball(frames[i].jpeg),
              let away = Basketball(frames[c.index].jpeg), r*Double(now.height) >= 6,
              (background + [held,away]).allSatisfy({ $0.width == now.width && $0.height == now.height })
        else { return nil }

        // Sample horizontal strips in ball radii, y increasing downwards.
        // A flying ball alone also moves. Require another moving region
        // touching its lower rim before the gap, persisting below it after.
        func row(_ image: Basketball, _ center: CGPoint, _ y: Double, _ half: Int) -> Int {
            let v = Int(((center.y+y*r)*Double(image.height)).rounded())
            let u = center.x*Double(image.width)
            var count = 0
            for dx in -half...half {
                let x = Int((u+Double(dx)*r*Double(image.height)/5).rounded())
                guard (0..<image.width).contains(x), (0..<image.height).contains(v) else { continue }
                let p = 4*(v*image.width+x)
                var votes = 0
                for b in background {
                    var change = 0
                    for k in p...p+2 { change += abs(Int(image.pixels[k])-Int(b.pixels[k])) }
                    if change > 95 { votes += 1 }
                }
                if votes >= 2 { count += 1 }
            }
            return count
        }
        func occupied(_ image: Basketball, _ p: CGPoint) -> Bool {
            [-0.25,0,0.25].reduce(0) { $0 + row(image,p,$1,2) } >= 11
        }
        func connected(_ image: Basketball, _ p: CGPoint) -> Bool {
            (5...9).filter { row(image,p,Double($0)/4,4) >= 3 }.count >= 4
        }
        func below(_ image: Basketball) -> Bool {
            // Integrate over a contiguous band instead of thresholding
            // individual scanlines, which shift under scaling or mirroring.
            let rows = (8...18).map { row(image,ball.center,Double($0)/4,6) }
            return (0...rows.count-4).contains { start in
                let band = rows[start..<(start+4)]
                return band.filter { $0 >= 3 }.count >= 3 && band.reduce(0,+) >= 16
            }
        }
        guard occupied(now,ball.center), !occupied(away,ball.center), below(now), below(away) else { return nil }
        if c.ball.center.y < 1.3*c.ball.radius {
            // At the top edge the second disk is incomplete. Require
            // a nearby wrist that stays below the departing ball.
            guard connected(now,ball.center), ball.center.y-c.ball.center.y > 2.5*r,
                  let k = frames.indices.first(where: { $0 > c.index && frames[$0].seconds-frames[c.index].seconds >= 0.025 }),
                  frames[k].seconds-frames[c.index].seconds < 0.075 else { return nil }
            for side in Hand.allCases {
                func wrists(_ j: Int) -> [CGPoint] {
                    frames[j].people.compactMap { (side == .left ? $0.left : $0.right).points[.wrist] }
                }
                let contact = wrists(i).filter { ball.distance(to:$0,aspect:aspect) < 1.8*r }
                guard contact.count == 1, let w = contact.first else { continue }
                func near(_ p: CGPoint,_ q: CGPoint) -> Bool { hypot((p.x-q.x)*aspect,p.y-q.y) < 1.4*r }
                let visible = wrists(c.index).filter { near($0,w) && $0.y-c.ball.center.y > 2.5*r }
                if visible.count == 1, let v = visible.first, wrists(k).filter({ near($0,v) }).count == 1 {
                    return Separation(index:c.index,evidence:.wristExit)
                }
            }
            return nil
        }
        guard occupied(held,a.ball.center), connected(held,a.ball.center),
              occupied(away,c.ball.center),
              (5...7).allSatisfy({ row(now,ball.center,Double($0)/4,4) <= 2 })
        else { return nil }
        return Separation(index:i,evidence:.opening)
    }
}
#endif
