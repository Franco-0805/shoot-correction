import Foundation

extension Checks {
    static func framingChecks() {
        // Same physical motion with a horizontal translation, a reflection
        // or more space around the player. All offsets use frame height.
        func trial(x: Double, scale: Double, aspect: Double, reflected: Bool) -> ([Sample], Tracking) {
            func point(_ dx: Double,_ dy: Double) -> CGPoint {
                CGPoint(x:x+(reflected ? -dx : dx)*scale/aspect,y:0.5+dy*scale)
            }
            func player(_ y: Double) -> BodyCandidate {
                func arm(_ d: Double) -> Pose {
                    Pose(points:[.wrist:point(d,y),.shoulder:point(d,0.05)],aspect:aspect)
                }
                return BodyCandidate(left:arm(0.04),right:arm(-0.04))
            }
            let frames = (0..<25).map { i -> Sample in
                let y = i <= 7 ? 0.14 : max(-0.11, 0.14-Double(i-7)*0.02)
                let p = player(y)
                return Sample(seconds:Double(i)/30,jpeg:Data(),right:p.right,left:p.left,people:[p])
            }
            func ball(_ y: Double) -> Ball {
                Ball(center:point(0,y),radius:0.03*scale,quality:1,source:.model)
            }
            let track = Tracking(path:[16:ball(-0.04),21:ball(-0.19)],
                                 suggestions:[.lift:16,.release:21],assisted:[.lift,.release])
            return (frames,track)
        }
        for mirrored in [false,true] {
            for (x,scale,aspect) in [(0.5,1.0,0.6),(0.65,0.76,1.0),(0.32,0.8,1.4)] {
                let (frames,track) = trial(x:x,scale:scale,aspect:aspect,reflected:mirrored)
                func estimate(_ input: [Sample], _ t: Tracking) -> Int? {
                    Shooter.earlierLift(in:input,selected:frames,tracking:t)
                }
                precondition(estimate(frames,track) == 8)
                var noShot = track
                noShot.assisted.remove(.release)
                precondition(estimate(frames,noShot) == nil)
                var ambiguous = frames, oneHand = frames, movingCamera = frames
                for i in frames.indices {
                    ambiguous[i].people.append(frames[i].people[0])
                    var left = frames[i].left, right = frames[i].right
                    right.points.removeValue(forKey:.wrist)
                    oneHand[i].people = [BodyCandidate(left:left,right:right)]
                    right = frames[i].right
                    let shift = frames[i].left.points[.wrist]!.y - frames[0].left.points[.wrist]!.y
                    left.points[.shoulder]!.y += shift
                    right.points[.shoulder]!.y += shift
                    movingCamera[i].people = [BodyCandidate(left:left,right:right)]
                }
                precondition(estimate(ambiguous,track) == nil && estimate(oneHand,track) == nil)
                precondition(estimate(movingCamera,track) == nil)
            }
        }
        print("PASS · paired lift across scale, framing and mirror, ambiguous players, moving camera and missing wrist")
    }
}
