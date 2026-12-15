import Foundation
import CoreGraphics

extension Checks {
    static func separationChecks() throws {
        // Independent of the orange detector. The same flight has no
        // timing evidence when the shape below it disappears or follows it.
        enum Support { case opening, absent, touching, exit }
        func sequence(_ support: Support) -> ([Sample], FlightReview) {
            let empty = Pose(points:[:],aspect:1)
            let edge = support == .exit
            let origin = edge ? 36 : 64
            let radius = 10.0 / 240
            var frames = [Sample]()
            for i in 0..<18 {
                let ctx = CGContext(data:nil,width:240,height:240,bitsPerComponent:8,bytesPerRow:0,
                                    space:CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
                ctx.setFillColor(red:0.08,green:0.11,blue:0.20,alpha:1)
                ctx.fill(CGRect(x:0,y:0,width:240,height:240))
                let y = origin - (i-8)*(edge ? 30 : 18)
                if (7...9).contains(i) {
                    ctx.setFillColor(red:0.85,green:0.34,blue:0.12,alpha:1)
                    ctx.fillEllipse(in:CGRect(x:110,y:240-y-10,width:20,height:20))
                    if support != .absent {
                        let gap = i == 7 || support == .touching || (edge && i == 8) ? y+8 : origin+26
                        ctx.setFillColor(red:0.45,green:0.78,blue:0.85,alpha:1)
                        ctx.fill(CGRect(x:113,y:240-gap-27,width:14,height:27))
                    }
                }
                let f = Video.sample(ctx.makeImage()!,seconds:Double(i)/30,detect:false,network:nil)!
                var frame = Sample(seconds:f.seconds,jpeg:f.jpeg,right:empty,left:empty)
                if edge && (8...10).contains(i) {
                    let raised = Pose(points:[.wrist:CGPoint(x:0.5,y:0.19)],aspect:1)
                    frame.people = [BodyCandidate(left:raised,right:empty)]
                }
                frames.append(frame)
            }
            func ball(_ k: Int) -> Ball {
                let y = origin - (k-8)*(edge ? 30 : 18)
                return Ball(center:CGPoint(x:0.5,y:Double(y)/240),radius:radius,quality:1,source:.model)
            }
            return (frames,FlightReview(index:8,ball:ball(8),prior:.init(index:7,ball:ball(7)),
                                        later:.init(index:9,ball:ball(9))))
        }
        func check(_ input: ([Sample],FlightReview), _ index: Int?) throws {
            let result = try Basketball.separation(input.1,in:input.0)
            precondition(result?.index == index, "Unexpected separation: \(String(describing:result))")
        }
        let (frames,flight) = sequence(.opening)
        try check((frames,flight),8)
        try check(sequence(.absent),nil)
        try check(sequence(.touching),nil)
        try check((Array(frames.prefix(10)),flight),nil)
        var returning = frames
        returning[11].candidates = [flight.ball]
        try check((returning,flight),nil)
        var exit = sequence(.exit)
        try check(exit,9)
        exit.0[10].people.removeAll()
        try check(exit,nil)
        var clip = Clip(frames:frames)
        clip.flightReview = flight
        clip.separation = try Basketball.separation(flight,in:frames)
        clip.track(hand:.right)
        clip.finishDetection(crowded:true)
        precondition(clip.marks.isEmpty && clip.tracking.suggestions.isEmpty && clip.automatic.isEmpty)
        precondition(clip.action == .review && clip.uncertainShooter && clip.needsTimingReview && clip.flightReviewFrame == 8)
        clip.track(hand:.left)
        precondition(clip.marks.isEmpty && !clip.restore(.release) && !clip.mark(.release))
        clip.action = .shot
        precondition(clip.marks.isEmpty && clip.mark(.lift))
        clip.index = 9
        precondition(clip.mark(.release))
        clip.track(hand:.right)
        precondition(clip.uncertainShooter && !clip.needsTimingReview && clip.marks == [.lift:0,.release:9])
        func summary(_ clip: Clip) -> ShotSummary {
            ShotSummary(clip,hand:.right,view:.right,type:.threePoint)
        }
        precondition(summary(clip).readings.map { $0.metric } == [.liftDuration])
        for action in ClipAction.allCases where action != .shot {
            clip.action = action
            precondition(clip.needsTimingReview && !clip.mark(.release))
            precondition(clip.sampleIndex(around:.release,offsetMS:0) == nil)
            precondition(clip.milliseconds(from:.lift,to:.release) == nil)
            precondition(summary(clip).readings.isEmpty && summary(clip).coordination == nil)
        }
        clip.action = .shot
        precondition(clip.marks[.release] == 9 && summary(clip).reading(.liftDuration) != nil)
        let (edgeFrames,edgeFlight) = sequence(.exit)
        var edge = Clip(frames:edgeFrames)
        edge.flightReview = edgeFlight
        edge.separation = try Basketball.separation(edgeFlight,in:edgeFrames)
        edge.track(hand:.right)
        precondition(edge.marks.isEmpty && edge.flightReviewFrame == 9)
        var unknown = Clip(frames:frames)
        unknown.finishDetection(crowded:false)
        precondition(unknown.isShot && !unknown.uncertainShooter)
        unknown.finishDetection(crowded:true)
        precondition(unknown.action == .review && unknown.uncertainShooter)
        print("PASS · ball separation is navigation only, action review gates timing and preserves manual marks")
    }
}
