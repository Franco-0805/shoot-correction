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
