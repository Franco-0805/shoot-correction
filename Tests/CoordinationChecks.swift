import Foundation

extension Checks {
    static func coordinationChecks() {
        let times = (0...18).map { Double($0)*33.3333 }
        let ramp = times.map { 90 + 65/(1+exp(-($0-300)/34)) }
        for channel in MotionChannel.allCases {
            let result = Coordination.estimate(channel, times: times, values: ramp, offset: 7)
            precondition(result?.frame == 16, "Expected center peak")
        }
        let irregular = times.enumerated().map { i,t in t + (i%2 == 0 ? 4 : 0) }
        let curve = irregular.map { 90 + 65/(1+exp(-($0-300)/34)) }
        let irregularPeak = Coordination.estimate(.knee, times: irregular, values: curve, offset: 0)
        precondition(abs(irregularPeak!.timeMS - 300) <= 35)
        var staticPose = [Double?](repeating: 90,count: times.count)
        staticPose[9] = 160
        precondition(Coordination.estimate(.knee,times: times,values: staticPose,offset: 0) == nil)
        precondition(Coordination.estimate(.knee,times: times,values: times.map { $0/10 },offset: 0) == nil)
        for i in 6...12 { staticPose[i] = nil }
        precondition(Coordination.estimate(.wrist,times: times,values: staticPose,offset: 0) == nil)

        func clip(_ hand: Hand, _ rate: Double = 1) -> Clip {
            let samples = times.map { t -> Sample in
                let thigh = 90 + 55/(1+exp(-(t-150)/25))
                let arm = 75 + 90/(1+exp(-(t-440)/25))
                let hipY = 0.64-0.14/(1+exp(-(t-190)/30))
                let k = CGPoint(x: 0.42, y: hipY+0.15)
                let a = CGPoint(x: k.x+0.16*sin(thigh * .pi/180), y: k.y-0.16*cos(thigh * .pi/180))
                let e = CGPoint(x: 0.53,y: hipY-0.25)
                let w = CGPoint(x: e.x-0.12*cos(arm * .pi/180),y: e.y+0.12*sin(arm * .pi/180))
                let p = Pose(points: [.hip:CGPoint(x:k.x,y:hipY),.knee:k,.ankle:a,.shoulder:CGPoint(x:k.x,y:e.y),.elbow:e,.wrist:w],aspect:1)
                let empty = Pose(points: [:],aspect:1)
                return Sample(seconds:t*rate/1000,jpeg:Data(),right:hand == .right ? p : empty,left:hand == .left ? p : empty)
            }
            var c = Clip(frames:samples)
            c.marks = [.dip:0,.release:18]
            return c
        }
        for hand in Hand.allCases {
            let c = clip(hand)
            let seq = Coordination(c,hand:hand,view:.right)!
            let lag = PeakPair.kneeElbow.lag(seq)!
            precondition(abs(lag.ms-290) <= 40 && lag.ms > lag.margin)
            let front = Coordination(c,hand:hand,view:.front)!
            precondition(front.peaks.allSatisfy { !$0.channel.angular })
            precondition(Coordination(c,hand:hand,view:.hands) == nil)
            let slower = ShotSummary(clip(hand,1.2),hand:hand,view:.right,type:.practice)
            let ref = PeakPair.kneeElbow.reference([slower],duration:seq.durationMS)!
            precondition(abs(ref.ms-lag.ms) < 40)
            var truncated = c
            truncated.marks[.release] = 4
            precondition(Coordination(truncated,hand:hand,view:.right) == nil)
            precondition(Coordination(clip(hand,4),hand:hand,view:.right) == nil)
        }

        var clutter = jumpShot()
        for i in clutter.indices {
            let p = BodyCandidate(left:clutter[i].left,right:clutter[i].right)
            var other = p
            other = BodyCandidate(left:other.left,right:Pose(points:other.right.points.mapValues {
                CGPoint(x:$0.x-0.35,y:$0.y)
            },aspect:1))
            clutter[i].people = i%2 == 0 ? [other,p] : [p,other]
        }
        let selected = Shooter.resolve(clutter)
        precondition(selected.allSatisfy { $0.right.points[.hip]?.x == 0.40 })
        for i in clutter.indices { clutter[i].candidates = [] }
        precondition(Shooter.resolve(clutter).allSatisfy { $0.right.points.isEmpty })
        // A spectator entering mid-shot must not erase the shooter's ball-free track.
        let spectator = BodyCandidate(left: clutter[0].left, right: Pose(
            points: clutter[0].right.points.mapValues { CGPoint(x: $0.x+0.4, y: $0.y) }, aspect: 1))
        for i in clutter.indices {
            let shooter = BodyCandidate(left: clutter[i].left, right: clutter[i].right)
            clutter[i].people = (8...28).contains(i) ? (i%2 == 0 ? [spectator,shooter] : [shooter,spectator]) : [shooter]
        }
        precondition(Shooter.resolve(clutter).allSatisfy { $0.right.points[.hip]?.x == 0.40 })
        // A larger foreground body is visible throughout. A smaller shooter
        // briefly appears behind it with both wrists supporting a high ball.
        let high = Pose(points: [.hip: CGPoint(x: 0.35,y: 0.50),
                                 .shoulder: CGPoint(x: 0.35,y: 0.40),
                                 .wrist: CGPoint(x: 0.35,y: 0.31)], aspect: 1)
        let background = BodyCandidate(left: high, right: high)
        for i in clutter.indices {
            clutter[i].people = [spectator]
            if (20...27).contains(i) {
                clutter[i].people.append(background)
                clutter[i].candidates = [Ball(center: CGPoint(x: 0.35,y: 0.29), radius: 0.015, quality: 1)]
            }
        }
        let resolved = Shooter.resolve(clutter)
        precondition(resolved[21].right.points[.hip]?.x == 0.35 && resolved[19].right.points.isEmpty)
        for i in 21...27 { clutter[i].candidates = [] }
        precondition(Shooter.resolve(clutter)[21].right.points[.hip] == spectator.right.points[.hip])
        print("PASS · motion peaks, unequal timestamps, flat motion, spikes, gaps, view gating, pace and shooter continuity")
    }
}
