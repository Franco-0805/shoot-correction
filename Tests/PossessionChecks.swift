import Foundation

extension Checks {
    static func possessionChecks() {
        // The player disappears behind the ball. A second, larger body and
        // its ball remain visible. Alternate person order every frame.
        func movie(secondShot: Bool = false, offset: Double = 0) -> [Sample] {
            let heights = [0.58,0.58,0.58,0.57,0.55,0.53,0.50,0.47,0.44,0.41,
                           0.38,0.35,0.32,0.29,0.26,0.23,0.20,0.17,0.14,0.11]
            let empty = Pose(points: [:], aspect: 1)
            return heights.enumerated().map { i,y in
                func body(_ x: Double, _ height: Double) -> BodyCandidate {
                    func pose(_ side: Double) -> Pose {
                        Pose(points: [.hip: CGPoint(x: x,y: 0.6),
                                      .shoulder: CGPoint(x: x+side*0.05,y: 0.44),
                                      .wrist: CGPoint(x: x+side*0.025,y: height+0.01)], aspect: 1)
                    }
                    return BodyCandidate(left: pose(-1),right: pose(1))
                }
                func ball(_ x: Double, _ h: Double) -> Ball {
                    Ball(center: CGPoint(x: x,y: h),radius: 0.034,quality: 1.5,source: .model)
                }
                let x = 0.32+offset
                var people = [BodyCandidate]()
                if i <= 6 { people.append(body(x,y)) }
                if !secondShot || i <= 6 { people.append(body(0.78,secondShot ? y : 0.58)) }
                if i%2 == 0 { people.reverse() }
                return Sample(seconds: Double(i)/30, jpeg: Data(), right: empty, left: empty,
                              candidates: [ball(0.78,secondShot ? y : 0.58),ball(x,y)], people: people)
            }
        }
        for offset in [-0.14,0.0,0.11] {
            let input = movie(offset: offset)
            guard let result = Shooter.recover(input) else { fatalError("Lost the two-hand hold") }
            let run = result.run
            precondition(run.path.count == input.count && run.path.values.allSatisfy { $0.center.x == 0.32+offset })
            precondition(result.frames[0].right.points[.hip]?.x == 0.32+offset)
            precondition(result.frames[run.flight].right.points.isEmpty)
            var clip = Clip(frames: result.frames)
            clip.possession = run
            clip.track(hand: .right)
            precondition(clip.automatic == [.lift] && clip.tracking.assisted == [.lift])
            precondition(clip.marks[.release] == nil && clip.tracking.suggestions[.release] == nil)
            clip.index = run.flight
            precondition(clip.mark(.release))
            clip.track(hand: .left)
            precondition(clip.marks[.release] == run.flight && !clip.automatic.contains(.release))
        }
        precondition(Shooter.recover(movie(secondShot: true)) == nil)
        var lost = movie()
        for i in 8...13 { lost[i].candidates.removeLast() }
        precondition(Shooter.recover(lost) == nil)
        var dribble = movie()
        for i in 7..<dribble.count { dribble[i].candidates[1] = dribble[0].candidates[1] }
        precondition(Shooter.recover(dribble) == nil)
        var noModel = movie()
        for i in noModel.indices { noModel[i].candidates[1].source = .patch }
        precondition(Shooter.recover(noModel) == nil)
        print("PASS · two-ball possession, ambiguity, long gaps, dribbles and review-only flight")
    }
}
