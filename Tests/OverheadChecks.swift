import Foundation
import CoreGraphics

extension Checks {
    static func overheadChecks() throws {
        let empty = Pose(points:[:],aspect:1)
        func subject(_ x: Double) -> BodyCandidate {
            func arm(_ sign: Double) -> Pose {
                Pose(points:[.shoulder:CGPoint(x:x+sign*0.04,y:0.57),
                             .wrist:CGPoint(x:x+sign*0.022,y:0.40)],aspect:1)
            }
            return BodyCandidate(left:arm(-1),right:arm(1))
        }
        func sequence(_ moving: Bool, speed: Int = 5) -> [Sample] {
            (0..<24).map { i in
                let ctx = CGContext(data:nil,width:240,height:240,bitsPerComponent:8,bytesPerRow:0,
                                    space:CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
                ctx.setFillColor(red:0.13,green:0.17,blue:0.29,alpha:1)
                ctx.fill(CGRect(x:0,y:0,width:240,height:240))
                ctx.setFillColor(red:0.67,green:0.48,blue:0.43,alpha:1)
                let y = moving ? 123+i*speed : 100
                ctx.fillEllipse(in:CGRect(x:112,y:y-8,width:16,height:16))
                let frame = Video.sample(ctx.makeImage()!,seconds:Double(i)/30,detect:false,network:nil)!
                return Sample(seconds:frame.seconds,jpeg:frame.jpeg,right:empty,left:empty,
                              people:[subject(0.5)])
            }
        }
        let input = sequence(true)
        guard let reach = Shooter.overhead(input) else { fatalError("Overhead reach without hips") }
        let path = try Basketball.movingPath(reach,hand:.right)
        var clip = Clip(frames:reach.frames)
        clip.overheadPath = path
        for hand in Hand.allCases {
            clip.track(hand:hand)
            guard let i = clip.marks[.release] else { fatalError("Lost visible motion") }
            precondition((8...10).contains(i) && clip.marks.count == 1 && clip.needsTimingReview)
            precondition(clip.tracking.assisted == [.release] && clip.frames[i].pose(hand).points[.hip] == nil)
        }
        var held = Clip(frames:reach.frames)
        held.overheadPath = path
        held.track(hand:.right)
        let anchor = held.marks[.release]!
        held.overheadLift = (2,anchor+1)
        held.track(hand:.right)
        precondition(held.marks[.lift] == nil)
        held.overheadLift = (2,anchor)
        held.track(hand:.right)
        precondition(held.marks[.lift] == 2 && held.tracking.assisted == [.lift,.release])
        precondition(held.needsTimingReview)
        held.clear(.lift)
        held.track(hand:.left)
        precondition(held.marks[.lift] == nil)
        held.track(hand:.right)
        precondition(held.restore(.lift))
        held.index = 3
        precondition(held.mark(.lift))
        held.track(hand:.right)
        precondition(held.marks[.lift] == 3 && !held.automatic.contains(.lift))

        // The player dips for six frames, then one wrist disappears at the
        // start of the rise. The patch has a visible seam to measure motion.
        func dip(_ i: Int, shift: Int, wrist: Bool = true, pan: Bool = false) -> Sample {
            let ctx = CGContext(data:nil,width:240,height:240,bitsPerComponent:8,bytesPerRow:0,
                                space:CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
            let y = 160+min(i,5)*2-(i == 6 ? shift : 0)
            ctx.setFillColor(red:0.8,green:0.39,blue:0.16,alpha:1)
            ctx.fillEllipse(in:CGRect(x:112,y:240-y-8,width:16,height:16))
            ctx.setFillColor(red:0.15,green:0.11,blue:0.08,alpha:1)
            ctx.fill(CGRect(x:112,y:240-y-1,width:16,height:2))
            let sample = Video.sample(ctx.makeImage()!,seconds:Double(i)/30,detect:false,network:nil)!
            func arm(_ sign: Double) -> Pose {
                let rise = i == 6 ? 4 : 0
                var pose = Pose(points:[.shoulder:CGPoint(x:0.5+sign*0.04,
                                  y:Double(130+min(i,5)*2-(pan ? rise : 0))/240)],aspect:1)
                if i < 6 || (wrist && sign > 0) {
                    pose.points[.wrist] = CGPoint(x:0.5+sign*0.03,y:Double(154+min(i,5)*2-rise)/240)
                }
                return pose
            }
            var s = sample
            if i <= 6 { s.people = [BodyCandidate(left:arm(-1),right:arm(1))] }
            return s
        }
        // Use a late reach. The earlier fixture keeps only its opening frames.
        var lateFrames = input
        for i in 17...23 {
            lateFrames[i].left = subject(0.5).left
            lateFrames[i].right = subject(0.5).right
        }
        let late = Shooter.Reach(frames:lateFrames,center:reach.center,radius:reach.radius,first:17,last:23)
        func observed(_ frames: [Sample]) -> Int? {
            Shooter.occludedLift(in:frames,reach:late,release:20)
        }
        var low = input.indices.map { dip($0,shift:4) }
        precondition(observed(low) == 6)
        for invalid in [dip(6,shift:0),dip(6,shift:-4),dip(6,shift:4,wrist:false),dip(6,shift:4,pan:true)] {
            low[6] = invalid
            precondition(observed(low) == nil)
        }
        low[6] = dip(6,shift:4)
        low[4].people.append(low[4].people[0])
        precondition(observed(low) == nil)
        print("PASS · assisted dip recovery, competing players, missing wrists, camera rise and manual overrides")
        clip.clear(.release)
        clip.track(hand:.right)
        precondition(clip.marks.isEmpty)
        let still = try Basketball.movingPath(Shooter.overhead(sequence(false))!,hand:.right)
        precondition(still.isEmpty)
        var ambiguous = input
        for i in ambiguous.indices { ambiguous[i].people.append(subject(0.8)) }
        precondition(Shooter.overhead(ambiguous) == nil)
        func release(_ frames: [Sample], _ trail: [Int:Ball]) -> Int? {
            PhaseDetector(frames:frames,hand:.right,path:trail).overheadRelease()
        }
        var hidden = reach.frames, fake = reach.frames, touching = reach.frames
        for i in hidden.indices {
            hidden[i].right = empty
            hidden[i].left = empty
            if let b = path[i] { touching[i].left.points[.wrist] = b.center }
        }
        fake[11].candidates = [Ball(center:CGPoint(x:0.5,y:0.4),radius:reach.radius,quality:1,source:.model)]
        precondition(release(hidden,path) == nil && release(fake,path) == nil && release(touching,path) == nil)
        // A second box on a wrist is ignorable only with an independently
        // detected, much larger ball on the moving path in that very frame.
        var tiny = reach.frames
        let small = Ball(center:CGPoint(x:0.522,y:0.4),radius:reach.radius*0.46,quality:1,source:.model)
        let flying = Ball(center:path[11]!.center,radius:reach.radius,quality:1,source:.both)
        tiny[11].candidates = [small]
        precondition(release(tiny,path) == nil)
        tiny[11].candidates.append(flying)
        precondition(release(tiny,path) == release(reach.frames,path))
        fake[11].candidates.append(flying)
        precondition(release(fake,path) == nil)
        precondition(release(reach.frames,path.filter { $0.key < 10 }) == nil)
        let pass = path.mapValues { b in
            Ball(center:CGPoint(x:b.center.y,y:0.4),radius:b.radius,quality:b.quality,source:.patch)
        }
        precondition(release(reach.frames,pass) == nil)
        // A detached ball near the top of the image can suggest a review
        // frame but must never contribute timing or automatic coaching.
        func flight(_ ys: [Double], source: BallSource = .model) -> [Sample] {
            ys.enumerated().map { i,y in
                let b = Ball(center:CGPoint(x:0.6,y:y),radius:0.03,quality:1.4,source:source)
                return Sample(seconds:Double(i)/30,jpeg:Data(),right:empty,left:empty,candidates:[b])
            }
        }
        let ascending = flight([0.32,0.25,0.18])
        var review = Clip(frames:ascending)
        review.flightReview = Tracking.flightReview(in:ascending)
        review.track(hand:.right)
        precondition(review.flightReviewFrame == 1 && review.marks.isEmpty && review.needsTimingReview)
        precondition(Tracking.flightReview(in:flight([0.18,0.25,0.32])) == nil)
        precondition(Tracking.flightReview(in:flight([0.32,0.25,0.18],source:.color)) == nil)
        precondition(Tracking.flightReview(in:flight([0.80,0.73,0.66])) == nil)
        precondition(Tracking.flightReview(in:flight([0.32,0.25,0.18] + Array(repeating:0.8,count:10) +
                                                     [0.32,0.25,0.18])) == nil)
        var quick = sequence(true, speed:12)
        let seed = Ball(center:CGPoint(x:0.5,y:57.0/240),radius:8.0/240,quality:0.86,source:.color)
        quick[5].candidates = [seed]
        let launch = try Basketball.reviewFlight(in:quick)
        precondition(launch?.index == 5 && launch?.neighbors(in:quick) == [3,4,5,6,7])
        var fixed = Array(repeating:quick[5], count:quick.count)
        for i in fixed.indices {
            fixed[i] = Sample(seconds:quick[i].seconds,jpeg:quick[5].jpeg,right:empty,left:empty,
                              candidates:i == 5 ? [seed] : [])
        }
        let falseCue = try Basketball.reviewFlight(in:fixed)
        let short = try Basketball.reviewFlight(in:[])
        precondition(falseCue == nil && short == nil)
        for aspect in [0.55,1.8] {
            let edge = Ball(center:CGPoint(x:0.99,y:0.02),radius:0.03,quality:1,source:.color)
            let detail = FlightReview(index:0,ball:edge)
            let rect = detail.crop(aspect:aspect)
            precondition(rect.minY == 0 && rect.maxX <= 1 && rect.contains(edge.center))
            precondition(abs(rect.width*aspect-rect.height) < 0.0001)
            precondition(detail.neighbors(in:ascending) == [0,1,2] && detail.neighbors(in:[]).isEmpty)
        }
        let bystander = Pose(points:[.shoulder:CGPoint(x:0.2,y:0.5),.elbow:CGPoint(x:0.4,y:0.5),
                                     .wrist:CGPoint(x:0.4,y:0.3),.hip:CGPoint(x:0.2,y:0.8)],aspect:1)
        var manual = Clip(frames:ascending.map {
            Sample(seconds:$0.seconds,jpeg:Data(),right:bystander,left:empty)
        })
        manual.flightReview = review.flightReview
        precondition(manual.uncertainShooter && manual.mark(.lift))
        manual.index = 2
        precondition(manual.mark(.release) && bystander.elbow != nil)
        let report = ShotSummary(manual,hand:.right,view:.right,type:.practice)
        precondition(report.reading(.elbowRelease) == nil && report.reading(.liftDuration) != nil)
        manual.flightReview = nil
        precondition(ShotSummary(manual,hand:.right,view:.right,type:.practice).reading(.elbowRelease) != nil)
        print("PASS · moving ball cue, fixed decoy, edge crops and timing-only bystander protection")
        print("PASS · flight review never marks a release, ambiguous or descending tracks rejected")
        print("PASS · pixel motion, no hips, stable background, ambiguity, pump fake, guide hand, horizontal pass and manual dismissal")
    }
}
