import Foundation

extension Checks {
    // Independent pose tracks, not image recognition accuracy measurements.
    // Angles are generated geometrically and times are read from Sample.seconds.
    static func jumpShot(jump: Bool = true, hand: Hand = .right, hideAnkles: Bool = false,
                         missingArm: Bool = false) -> [Sample] {
        var result: [Sample] = []
        for i in 0..<44 {
            let hip: Double
            switch i {
            case ...4: hip = 0.55
            case 5...10: hip = 0.55+Double(i-4)*0.010
            case 11...26: hip = max(jump ? 0.39 : 0.54, 0.61-0.0096*Double(i-10))
            default: hip = jump ? min(0.55,0.4564+Double(i-26)*0.014) : 0.54
            }
            let ankle = jump ? 0.90-max(0,0.105-abs(Double(i-26))*0.013) : 0.90
            let shoulder = CGPoint(x: 0.40,y: hip-0.235)
            let heldY = 0.515+Double(min(6,max(0,i-4)))*0.010-Double(min(14,max(0,i-10)))*0.035
            let flight = Double(max(0,i-24))
            let ball = Ball(center: CGPoint(x: 0.53+flight*0.086,y: heldY-flight*0.033), radius: 0.042,
                            quality: 1.4, source: .model)
            let wrist = CGPoint(x: 0.53, y: heldY+0.05)
            let radians = (90.0+Double(min(6,max(0,i-19)))*13.0)*Double.pi/180
            let offset = 0.5/tan(radians/2)
            let ex = (shoulder.x+wrist.x)/2 + (shoulder.y-wrist.y)*CGFloat(offset)
            let ey = (shoulder.y+wrist.y)/2 + (wrist.x-shoulder.x)*CGFloat(offset)
            let elbow = CGPoint(x: ex, y: ey)
            var p = Pose(points: [.hip: CGPoint(x: 0.4,y: hip), .shoulder: shoulder, .wrist: wrist], aspect: 1)
            var other = Pose(points: [:], aspect: 1)
            if !missingArm { p.points[.elbow] = elbow }
            if !hideAnkles {
                p.points[.ankle] = CGPoint(x: 0.44,y: ankle)
                other.points[.ankle] = CGPoint(x: 0.36,y: ankle)
            }
            result.append(Sample(seconds: Double(i)/30, jpeg: Data(),
                          right: hand == .right ? p : other, left: hand == .left ? p : other,
                          candidates: i < 27 ? [ball] : []))
        }
        return result
    }

    static func phases() {
        let detection = SportsBall.ball(box: CGRect(x: 0.2,y: 0.5,width: 0.2,height: 0.15),score: 0.8,aspect: 0.75)!
        let orange = Ball(center: CGPoint(x: 0.3,y: 0.425),radius: 0.075,quality: 0.9)
        let fused = SportsBall.fuse(color: [orange],learned: [detection,detection],aspect: 0.75)
        precondition(fused.count == 1 && fused[0].source == .both)
        precondition(SportsBall.fuse(color: [orange], learned: [], aspect: 0.75).first?.source == .color)
        precondition(SportsBall.ball(box: .zero, score: 0.9, aspect: 1) == nil)
        let expected: [Moment:Int] = [.ready:4, .down:5, .dip:10, .lift:11, .drive:11,
                                      .set:19, .extensionStart:20, .takeoff:20, .release:25,
                                      .follow:26, .apex:26, .landing:33]
        for hand in Hand.allCases {
            var clip = Clip(frames: jumpShot(hand: hand))
            clip.track(hand: hand)
            precondition(clip.marks == expected, "Unexpected phase times: \(clip.marks)")
            precondition(clip.automatic == Set(Moment.allCases))
            clip.index = 27
            precondition(!clip.mark(.release))
            clip.clear(.follow)
            precondition(clip.mark(.release))
            clip.index = 9
            precondition(clip.mark(.lift))
            precondition(clip.milliseconds(from: .dip,to: .lift) == -33)
            clip.track(hand: hand)
            precondition(clip.marks[.lift] == 9 && clip.marks[.release] == 27 && clip.marks[.follow] == nil)
        }
        var gap = jumpShot()
        for i in 13...14 { gap[i].candidates = [] }
        let observed = Tracking.analyze(gap, hand: .right).path
        precondition(observed[12] != nil && observed[15] != nil)
        precondition(observed[13] == nil && observed[14] == nil)

        var supplemental = jumpShot()
        for i in supplemental.indices where !supplemental[i].candidates.isEmpty {
            supplemental[i].candidates[0].source = .patch
        }
        var estimate = Clip(frames: supplemental)
        estimate.track(hand: .right)
        precondition(estimate.tracking.assisted.contains(.release))
        let unconfirmed = ShotSummary(estimate, hand: .right, view: .right, type: .threePoint)
        let timing = unconfirmed.reading(.liftDuration)!
        precondition(timing.assisted == true && timing.sensitivity == nil && unconfirmed.coordination == nil)
        for event in [Moment.lift, .release] {
            estimate.index = estimate.marks[event]!
            precondition(estimate.mark(event))
        }
        let reviewed = ShotSummary(estimate, hand: .right, view: .right, type: .threePoint)
        let confirmed = reviewed.reading(.liftDuration)!
        precondition(confirmed.sensitivity != nil && !confirmed.automatic && confirmed.assisted == false)

        let held = Dictionary(uniqueKeysWithValues: (0...24).map { ($0, supplemental[$0].candidates[0]) })
        supplemental[25].candidates = [Ball(center: CGPoint(x: 0.59, y: 0.058), radius: 0.04, quality: 1.4, source: .patch)]
        supplemental[26].candidates = [Ball(center: CGPoint(x: 0.63, y: 0.012), radius: 0.04, quality: 1.4, source: .patch)]
        func flight() -> [(Int,Ball)]? {
            PhaseDetector(frames: supplemental, hand: .right, path: held).flight(at: 24)
        }
        precondition(flight()?.map { $0.0 } == [25,26])
        supplemental[26].candidates = supplemental[25].candidates
        precondition(flight() == nil)
        supplemental[26].candidates = []
        precondition(flight() == nil)
        print("PASS · observed flight, gaps and assisted markers before and after confirmation")
        // Two erroneous wrist positions briefly separate and then return.
        let transient = jumpShot().enumerated().map { i, frame -> Sample in
            var p = frame.right
            if i == 22 || i == 23 {
                p.points[.wrist] = CGPoint(x: 0.53, y: frame.candidates[0].center.y + (i == 22 ? 0.13 : 0.16))
            }
            return Sample(seconds: frame.seconds, jpeg: frame.jpeg, right: p, left: frame.left, candidates: frame.candidates)
        }
        let recovered = Tracking.analyze(transient, hand: .right)
        precondition(recovered.suggestions[.release] == 25)
        let ground = Tracking.analyze(jumpShot(jump: false), hand: .right).suggestions
        let hidden = Tracking.analyze(jumpShot(hideAnkles: true), hand: .right).suggestions
        for event in [Moment.takeoff, .apex, .landing] {
            precondition(ground[event] == nil && hidden[event] == nil)
        }
        let noArm = Tracking.analyze(jumpShot(missingArm: true), hand: .right).suggestions
        precondition(noArm[.set] == nil && noArm[.extensionStart] == nil && noArm[.follow] == nil)
        let short = Tracking.analyze(Array(jumpShot().prefix(27)), hand: .right).suggestions
        precondition(short[.apex] == nil && short[.landing] == nil)
        for hand in Hand.allCases {
            var motion = jumpShot(hand: hand)
            for i in motion.indices {
                motion[i].people = [BodyCandidate(left: motion[i].left, right: motion[i].right)]
                motion[i].candidates = []
            }
            let review = WristReview.find(in: motion, hand: hand)!
            precondition((11...12).contains(review.rise) && review.high > review.rise)
            precondition(WristReview.find(in: motion, hand: hand == .right ? .left : .right) == nil)
            var clip = Clip(frames: motion)
            clip.wristReviews[hand] = review
            clip.track(hand: hand)
            precondition(clip.marks.isEmpty && clip.tracking.suggestions.isEmpty)
            precondition(ShotSummary(clip, hand: hand, view: .front, type: .threePoint).readings.isEmpty)
            for i in 16...23 { motion[i].people = [] }
            precondition(WristReview.find(in: motion, hand: hand) == nil)
        }
        // A long, low rebound resembles a lift if only vertical travel is checked.
        var dribble = Array(jumpShot().prefix(18))
        for i in dribble.indices {
            dribble[i].right.points[.shoulder] = CGPoint(x: 0.4, y: 0.18)
        }
        let rebound = Tracking.analyze(dribble, hand: .right)
        precondition(rebound.path.count >= 10 && rebound.suggestions.isEmpty)
        print("PASS · wrist review stays out of measurements, gaps are respected and low rebounds do not trigger shots")
        print("PASS · all 12 phase landmarks, both hands, grounded shot, truncated flight and missing joints")
    }
}
