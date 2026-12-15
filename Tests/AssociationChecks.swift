import Foundation

extension Checks {
    static func associationChecks() {
        // A long set, a panning camera and a more confident spare ball.
        // The shooter's hips disappear behind a second player during the lift.
        func movie(fps: Double = 30, twoShooters: Bool = false) -> [Sample] {
            let empty = Pose(points: [:], aspect: 1)
            var frames = [Sample]()
            for i in 0...Int(1.6*fps) {
                let t = Double(i)/fps
                let pan = t*0.04
                let y = 0.62-max(0,t-0.7)*0.6
                func body(_ x: Double, height: Double) -> BodyCandidate {
                    func pose(_ side: Double) -> Pose {
                        var points: [Joint: CGPoint] = [
                            .shoulder: CGPoint(x:x+side*0.05,y:0.45),
                            .wrist: CGPoint(x:x+side*0.025,y:max(0.29,height+0.02))]
                        if !(1.06...1.22).contains(t) { points[.hip] = CGPoint(x:x,y:0.65) }
                        return Pose(points:points,aspect:1)
                    }
                    return BodyCandidate(left:pose(-1),right:pose(1))
                }
                let other = twoShooters ? y : 0.63
                var people = [body(0.2+pan,height:other),body(0.62+pan,height:y)]
                var balls = [Ball(center:CGPoint(x:0.2+pan,y:other),radius:0.038,quality:2,source:.both),
                             Ball(center:CGPoint(x:0.62+pan,y:y),radius:0.038,quality:1,source:.model)]
                if i%2 == 0 { people.reverse(); balls.reverse() }
                frames.append(Sample(seconds:t,jpeg:Data(),right:empty,left:empty,candidates:balls,people:people))
            }
            return frames
        }

        for fps in [24.0,30,60] {
            guard let frames = Shooter.raisedSubject(in:movie(fps:fps)) else { fatalError("Missing shooter") }
            let hidden = frames[Int(1.15*fps)].right
            precondition(hidden.points[.hip] == nil && hidden.points[.wrist] != nil)
            var clip = Clip(frames:frames)
            clip.useRaisedSubject = true
            for hand in Hand.allCases {
                clip.track(hand:hand)
                guard let lift = clip.marks[.lift], let release = clip.marks[.release] else {
                    fatalError("Missing assisted event at \(fps) fps")
                }
                precondition(abs(frames[lift].seconds-0.7) <= 1/fps)
                precondition(abs(frames[release].seconds-1.42) <= 1/fps)
                precondition(clip.tracking.path[0] != nil)
                precondition(clip.tracking.path.values.allSatisfy { $0.center.x > 0.6 })
                precondition(clip.tracking.assisted == [.lift,.release] && clip.needsTimingReview)
            }
            clip.clear(.release)
            clip.track(hand:.left)
            precondition(clip.marks[.release] == nil)
        }
        precondition(Shooter.raisedSubject(in:movie(twoShooters:true)) == nil)
        precondition(Shooter.raisedSubject(in:Array(movie().prefix(20))) == nil)
        var occluded = movie()
        for i in 21...29 { occluded[i].people = [] }
        let resumed = Shooter.raisedSubject(in:occluded)!
        precondition(resumed[20].right.points.isEmpty && !resumed[30].right.points.isEmpty)
        let frames = Shooter.raisedSubject(in:movie())!
        var spare = frames, patches = frames, cropped = frames, fake = frames
        for i in frames.indices {
            spare[i].candidates.removeAll { $0.center.x > 0.5 }
            for j in patches[i].candidates.indices { patches[i].candidates[j].source = .patch }
            if i >= 40 { cropped[i].candidates = spare[i].candidates }
            if i >= 45 {
                fake[i].candidates = spare[i].candidates + [Ball(center:frames[i].right.points[.wrist]!,
                                                               radius:0.038,quality:1,source:.model)]
            }
        }
        precondition(Tracking.associated(spare,hand:.right) == nil)
        precondition(Tracking.associated(patches,hand:.right) == nil)
        for partial in [cropped,fake] {
            let result = Tracking.associated(partial,hand:.right)
            precondition(result?.suggestions[.lift] != nil && result?.suggestions[.release] == nil)
        }
        print("PASS · raised hands, spare ball, hip occlusion, ambiguity, return veto and assisted timing at 24/30/60 fps")
    }
}
