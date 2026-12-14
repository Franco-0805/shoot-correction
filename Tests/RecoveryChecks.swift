import Foundation
import CoreGraphics

extension Checks {
    static func recoveryChecks() {
        func body(_ x: Double) -> BodyCandidate {
            let pose = Pose(points: [.shoulder: CGPoint(x:x,y:0.50),
                                     .hip: CGPoint(x:x,y:0.70)],aspect: 1)
            return BodyCandidate(left: pose,right: pose)
        }
        let anchor = body(0.18)
        for size in [CGSize(width: 320,height: 480), CGSize(width: 720,height: 360)] {
            let window = Video.PoseWindow(size: size,anchor: body(0.08))!
            precondition(window.crop.minX == 0 && window.original(.zero) == nil)
            let center = window.original(CGPoint(x:0.5,y:0.5))!
            precondition(abs(center.x*size.width-window.crop.midX) < 0.001)
            precondition(abs(center.y*size.height-window.crop.midY) < 0.001)
        }
        precondition(Shooter.match([body(0.78)],to:anchor) == nil)
        precondition(Shooter.match([body(0.19),body(0.20)],to:anchor) == nil)
        precondition(Shooter.match([body(0.19),body(0.78)],to:anchor)?.midpoint(.hip)?.x == 0.19)
        print("PASS · padded pose coordinates, clipped crops and ambiguous shooter rejection")

        let heights = [0.44,0.40,0.365,0.35,0.33,0.282,0.23,0.19,0.15,0.12,0.10]
        var frames = [Sample]()
        var path = [Int:Ball]()
        for (i,y) in heights.enumerated() {
            var arm = body(0.5).right
            arm.points[.wrist] = CGPoint(x:0.5,y:0.35)
            let ball = Ball(center: CGPoint(x:0.5,y:y),radius:0.03,quality:1.2,source:i == 5 ? .patch : .model)
            path[i] = ball
            frames.append(Sample(seconds:Double(i)/30,jpeg:Data(),right:arm,left:body(0.5).left,candidates:[ball]))
        }
        func release(_ observed: [Sample], _ balls: [Int:Ball]) -> Int? {
            PhaseDetector(frames:observed,hand:.right,path:balls).recoveredRelease(nearFlight:4)
        }
        precondition(release(frames,path) == 5)
        var swapped = frames
        for i in 5..<frames.count {
            swapped[i].left.points[.wrist] = swapped[i].right.points.removeValue(forKey:.wrist)
        }
        precondition(release(swapped,path) == nil)
        var fake = path
        fake[7] = path[4]
        precondition(release(frames,fake) == nil)
        var hidden = frames
        for i in 5...8 { hidden[i].right.points[.wrist] = nil }
        precondition(release(hidden,path) == nil)
        var horizontal = path
        for i in 5..<frames.count {
            horizontal[i] = Ball(center:CGPoint(x:0.5+Double(i-4)*0.07,y:0.33),radius:0.03,quality:1.2)
        }
        precondition(release(frames,horizontal) == nil)
        precondition(release(frames,path.mapValues { b in var patch = b; patch.source = .patch; return patch }) == nil)
        var clip = Clip(frames:frames)
        clip.possession = Shooter.Possession(path:path,lift:1,flight:4)
        clip.track(hand:.right)
        precondition(clip.marks[.release] == 5 && clip.tracking.assisted == [.lift,.release])
        precondition(clip.needsTimingReview)
        clip.index = 6
        precondition(clip.mark(.release))
        clip.track(hand:.left)
        precondition(clip.marks[.release] == 6 && !clip.automatic.contains(.release))
        print("PASS · recovered wrist release, hand swaps, returns, passes, patch-only tracks and manual edits")

        var landing = jumpShot()
        for i in 34..<landing.count {
            let y = 0.90 + min(0.06,Double(i-34)*0.015)
            landing[i].left.points[.ankle]?.y = y
            landing[i].right.points[.ankle]?.y = y
        }
        let observed = Tracking.analyze(landing,hand:.right)
        precondition(observed.suggestions[.landing] == 37)
        let truncated = Tracking.analyze(Array(landing.prefix(38)),hand:.right)
        precondition(truncated.suggestions[.landing] == nil)
        var longDrop = landing
        for i in 34..<longDrop.count {
            let y = 0.90 + min(0.096,Double(i-34)*0.016)
            longDrop[i].left.points[.ankle]?.y = y
            longDrop[i].right.points[.ankle]?.y = y
        }
        precondition(Tracking.analyze(longDrop,hand:.right).suggestions[.landing] == 39)
        let ctx = CGContext(data:nil,width:240,height:240,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        func edge() -> Double? {
            let sample = Video.sample(ctx.makeImage()!,seconds:0,detect:false,network:nil)!
            return Basketball(sample.jpeg)!.sole(below: CGPoint(x:0.5,y:0.7),torso:0.2)
        }
        for bg in [0.1,0.9] {
            ctx.setFillColor(gray:bg,alpha:1)
            ctx.fill(CGRect(x:0,y:0,width:240,height:240))
            precondition(edge() == nil)
            ctx.setFillColor(gray:1-bg,alpha:1)
            ctx.fill(CGRect(x:108,y:55,width:24,height:21))
            precondition(abs(edge()!*240-184) <= 1)
        }
        print("PASS · continued ankle descent, truncated touchdown, light and dark shoes and blank floor")
    }
}
