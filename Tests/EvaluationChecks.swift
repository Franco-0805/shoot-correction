import Foundation

extension Checks {
    @MainActor static func evaluation() throws {
        func sample(scale: Double = 1, lift: Int? = nil, type: ShotType = .practice,
                    view: Viewpoint = .right, hideKnee: Bool = false, pace: Double = 1, gap: Bool = false, jitter: Bool = false) -> ShotSummary {
            let frames = jumpShot().map { f in
                var p = f.right
                if !hideKnee { p.points[.knee] = CGPoint(x: 0.49, y: 0.74) }
                func transform(_ point: CGPoint) -> CGPoint {
                    CGPoint(x: 0.5+(point.x-0.5)*scale, y: 0.5+(point.y-0.5)*scale)
                }
                p.points = p.points.mapValues(transform)
                if abs(f.seconds - 10.0/30) < 0.001 && jitter {
                    p.points[.knee] = CGPoint(x: 0.68, y: 0.74)
                }
                if abs(f.seconds - 9.0/30) < 0.001 && gap { p.points[.knee] = nil }
                let balls = f.candidates.map {
                    Ball(center: transform($0.center),radius: $0.radius*scale,quality: $0.quality)
                }
                var left = f.left
                left.points = left.points.mapValues(transform)
                return Sample(seconds: f.seconds*pace, jpeg: Data("private-frame".utf8), right: p, left: left, candidates: balls)
            }
            var clip = Clip(frames: frames)
            clip.track(hand: .right)
            if let lift {
                clip.index = lift
                precondition(clip.mark(.lift))
            }
            return ShotSummary(clip, hand: .right, view: view, type: type)
        }

        let first = sample()
        let reduced = sample(scale: 0.65)
        precondition(first.readings.count == 30)
        for m in Metric.allCases {
            precondition(abs(first.reading(m)!.value-reduced.reading(m)!.value) < 0.001, m.label)
        }
        precondition(sample(hideKnee: true).reading(.knee) == nil)
        precondition(sample(view: .front).readings.allSatisfy { $0.metric.group != .body })
        precondition(sample(view: .hands).readings.isEmpty)
        let solo = PlayerProfile(name: "Style A", shot: first)
        precondition(Report(shot: first,profile: solo).rows.isEmpty)
        precondition(Report(shot: sample(type: .freeThrow),profile: solo).rows.isEmpty)
        precondition(Report(shot: sample(view: .left),profile: solo).rows.isEmpty)
        precondition(Report(shot: reduced,profile: solo).focus.isEmpty)
        precondition(Report(shot: sample(lift: 12),profile: solo).focus.isEmpty)
        let late = sample(lift: 16)
        let report = Report(shot: late,profile: solo)
        precondition(report.focus.count == 1 && report.focus[0].id == .liftOffset)
        precondition(report.focus[0].evidence == .single)
        precondition(report.rows.first { $0.id == .liftOffset }!.delta > 160)
        precondition(report.rows.first { $0.id == .liftDuration }!.delta < -160)
        print("PASS · 30 readings, scale invariance, missing joints, self/view/type exclusions, signed timing and review bands")

        precondition(first.angleStages == [.dip,.lift,.drive,.set,.release])
        precondition(first.preferredAngleStage == .release)
        precondition(sample(view: .front).preferredAngleStage == nil)
        var partial = jumpShot()
        partial[25].right.points[.elbow] = nil
        var selectedClip = Clip(frames: partial)
        selectedClip.index = 19
        precondition(selectedClip.mark(.set))
        selectedClip.index = 25
        precondition(selectedClip.mark(.release))
        let partialShot = ShotSummary(selectedClip, hand: .right, view: .right, type: .practice)
        precondition(partialShot.preferredAngleStage == .set && partialShot.reading(.elbowRelease) == nil)
        for stage in first.angleStages {
            let joints = first.readings.compactMap { $0.metric.event == stage ? $0.metric.angle?.joint : nil }
            precondition(joints == JointAngle.allCases)
        }
        precondition(abs(first.reading(.elbowSet)!.value - 90) < 0.001)
        precondition(abs(first.reading(.elbowRelease)!.value - 168) < 0.001)
        precondition(first.reading(.liftVsDrive)?.value == 0)
        precondition(late.reading(.liftVsDrive)?.value == 167)
        precondition(sample(lift: 8).reading(.liftVsDrive)?.value == -100)
        precondition(abs(first.reading(.driveHeight)!.value - 100*(0.6004-0.54)/0.235) < 0.001)
        precondition(sample(view: .back).angleStages.isEmpty)
        let pose = Pose(points: [.hip: CGPoint(x: 0.6, y: 0.5), .shoulder: CGPoint(x: 0.5, y: 0.3),
                                 .elbow: CGPoint(x: 0.4, y: 0.5)], aspect: 2)
        precondition(abs(JointAngle.shoulder.degrees(in: pose)! - 90) < 0.001)
        precondition(JointAngle.elbow.degrees(in: pose) == nil)
        var manual = Clip(frames: jumpShot(hand: .left))
        manual.index = 19
        precondition(manual.mark(.set))
        func leftShot(_ clip: Clip) -> ShotSummary {
            ShotSummary(clip, hand: .left, view: .left, type: .practice)
        }
        precondition(leftShot(manual).angleStages == [.set])
        precondition(leftShot(manual).reading(.elbowSet)?.sensitivity != nil)
        manual.index = 20
        precondition(manual.mark(.set))
        precondition(abs(leftShot(manual).reading(.elbowSet)!.value - 103) < 0.001)
        manual.action = .pass
        precondition(leftShot(manual).readings.isEmpty)
        print("PASS · five angle stages, shoulder aspect correction, left-hand edits, signed drive offset and ball height")

        let slower = sample(pace: 1.5)
        let aligned = Report(shot: slower,profile: solo)
        let duration = aligned.rows.first { $0.id == .liftDuration }!
        precondition(duration.delta > 200 && abs(duration.paceDelta!) < 2)
        precondition(duration.evidence == .pace && aligned.focus.isEmpty)
        let jitter = Report(shot: sample(jitter: true),profile: solo)
        let spike = jitter.rows.first { $0.id == .knee }!
        precondition(abs(spike.delta) > 20 && spike.evidence == .uncertain)
        let missing = Report(shot: sample(gap: true),profile: solo)
        precondition(missing.rows.first { $0.id == .knee }?.evidence == .uncertain)

        var refs = solo
        refs.shots += [sample(),sample()]
        var mine = PlayerProfile(name: "Practice",shot: sample(lift: 15))
        mine.shots += [sample(lift: 16),first,late,late]
        let repeated = Report(shot: late,profile: refs,history: mine)
        precondition(repeated.historyCount == 2)
        precondition(repeated.focus.count == 1 && repeated.focus[0].evidence == .repeated)
        precondition(repeated.focus[0].usableRefs == 3 && repeated.focus[0].support == 3)
        mine.shots.append(sample())
        precondition(Report(shot: late,profile: refs,history: mine).focus.first?.evidence == .repeated)
        mine.shots.append(sample(lift: 6))
        let variable = Report(shot: late,profile: refs,history: mine)
        precondition(variable.focus.isEmpty && variable.rows.first { $0.id == .liftOffset }?.evidence == .variable)
        var slowHistory = PlayerProfile(name: "Pace",shot: sample(pace: 1.5))
        slowHistory.shots.append(sample(pace: 1.6))
        let shorter = Report(shot: late,profile: refs,history: slowHistory)
        precondition(shorter.rows.first { $0.id == .liftDuration }?.support == 1)
        let longer = Report(shot: sample(lift: 6),profile: refs,history: slowHistory)
        precondition(longer.rows.first { $0.id == .liftDuration }?.support == 1)
        let legacy = try JSONDecoder().decode(Reading.self,from: Data(#"{"metric":"knee","value":90,"automatic":true,"samplingMS":0}"#.utf8))
        precondition(legacy.sensitivity == nil && legacy.cycleMS == nil)
        print("PASS · tempo matching, shared event suppression, missing frames, jitter, overlapping samples, repeatability and legacy readings")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("test.json")
        let library = ReferenceLibrary(file: file)
        let id = try library.save(first, as: " Style A ")
        try library.save(reduced, as: "STYLE A")
        try library.save(late, as: "Style A")
        do { try library.save(late, as: "Style A"); fatalError("Duplicate accepted") } catch LibraryError.duplicate {}
        do { try library.save(sample(view: .hands), as: "Hands"); fatalError("Empty shot accepted") } catch LibraryError.empty {}
        try library.save(sample(type: .freeThrow), as: "Style A")
        let threeID = try library.save(sample(type: .threePoint), as: "Style A")
        let loaded = ReferenceLibrary(file: file)
        precondition(loaded.profiles.count == 3)
        let threes = loaded.profiles.first { $0.id == threeID }!
        let three = sample(lift: 16, type: .threePoint)
        precondition(Report(shot: three, profile: threes).rows.count == 30)
        precondition(Report(shot: sample(type: .freeThrow), profile: threes).rows.isEmpty)
        precondition(Report(shot: three, profile: solo).rows.isEmpty)
        try loaded.remove(threeID)
        print("PASS · three-point profiles reload and stay separate from free throws and form shots")
        let merged = loaded.profiles.first { $0.id == id }!
        precondition(merged.shots.count == 3)
        precondition(merged.samples(for: late).count == 2)
        let median = Report(shot: sample(),profile: merged).rows.first { $0.id == .liftOffset }!
        precondition(median.count == 3 && median.target == 33 && median.distance == 0)
        let text = try String(contentsOf: file, encoding: .utf8)
        precondition(!text.contains("jpeg") && !text.contains("frames") && !text.contains("candidates"))
        try loaded.remove(id)
        precondition(ReferenceLibrary(file: file).profiles.count == 1)
        try Data("{".utf8).write(to: file)
        let damaged = ReferenceLibrary(file: file)
        do { try damaged.save(first, as: "A"); fatalError("Overwrote corrupt data") } catch LibraryError.unavailable {}
        let preserved = try Data(contentsOf: file)
        precondition(preserved == Data("{".utf8))
        print("PASS · library round trip, deduplication, robust median, deletion, no frame storage and corrupt-file protection")
    }
}
