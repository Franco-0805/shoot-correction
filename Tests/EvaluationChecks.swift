import Foundation

extension Checks {
    @MainActor static func evaluation() throws {
        func sample(scale: Double = 1, lift: Int? = nil, type: ShotType = .practice,
                    view: Viewpoint = .right, hideKnee: Bool = false) -> ShotSummary {
            let frames = jumpShot().map { f in
                var p = f.right
                if !hideKnee { p.points[.knee] = CGPoint(x: 0.49, y: 0.74) }
                func transform(_ point: CGPoint) -> CGPoint {
                    CGPoint(x: 0.5+(point.x-0.5)*scale, y: 0.5+(point.y-0.5)*scale)
                }
                p.points = p.points.mapValues(transform)
                let balls = f.candidates.map {
                    Ball(center: transform($0.center),radius: $0.radius*scale,quality: $0.quality)
                }
                var left = f.left
                left.points = left.points.mapValues(transform)
                return Sample(seconds: f.seconds, jpeg: Data("private-frame".utf8), right: p, left: left, candidates: balls)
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
        precondition(first.readings.count == 12)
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
        precondition(report.focus.count == 2)
        precondition(report.rows.first { $0.id == .liftOffset }!.delta > 160)
        precondition(report.rows.first { $0.id == .liftDuration }!.delta < -160)
        print("PASS · 12 readings, scale invariance, missing joints, self/view/type exclusions, signed timing and review bands")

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
        let loaded = ReferenceLibrary(file: file)
        precondition(loaded.profiles.count == 2)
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
