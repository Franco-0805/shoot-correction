import SwiftUI
import ImageIO

struct Still: View {
    let frame: Sample
    let hand: Hand
    let skeleton: Bool
    var ball: Ball? = nil
    var trail: [Ball?] = []

    var body: some View {
        let pose = frame.pose(hand)
        ZStack {
            if let source = CGImageSourceCreateWithData(frame.jpeg as CFData, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                Image(decorative: image, scale: 1).resizable()
            }
            if ball != nil || !trail.isEmpty {
                Canvas { context, size in
                    func location(_ ball: Ball) -> CGPoint {
                        CGPoint(x: ball.center.x*size.width, y: ball.center.y*size.height)
                    }
                    var path = Path()
                    var connected = false
                    for hit in trail {
                        guard let hit else { connected = false; continue }
                        if connected { path.addLine(to: location(hit)) } else { path.move(to: location(hit)) }
                        connected = true
                    }
                    context.stroke(path, with: .color(.black.opacity(0.5)), lineWidth: 4)
                    context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 2, dash: [4,3]))
                    if let ball {
                        let p = location(ball)
                        let r = ball.radius*size.height+3
                        let ring = Path(ellipseIn: CGRect(x: p.x-r, y: p.y-r, width: 2*r, height: 2*r))
                        context.stroke(ring, with: .color(.black.opacity(0.65)), lineWidth: 5)
                        context.stroke(ring, with: .color(.white), lineWidth: 2)
                    }
                }
            }
            if skeleton {
                Canvas { context, size in
                    func point(_ joint: Joint) -> CGPoint? {
                        guard let p = pose.points[joint] else { return nil }
                        return CGPoint(x: p.x * size.width, y: p.y * size.height)
                    }
                    var path = Path()
                    for (a,b) in Joint.edges {
                        if let start = point(a), let end = point(b) {
                            path.move(to: start)
                            path.addLine(to: end)
                        }
                    }
                    context.stroke(path, with: .color(.black.opacity(0.6)), lineWidth: 5)
                    context.stroke(path, with: .color(Palette.orange), lineWidth: 3)
                    for joint in Joint.allCases {
                        if let p = point(joint) {
                            context.fill(Path(ellipseIn: CGRect(x: p.x-3, y: p.y-3, width: 6, height: 6)), with: .color(.white))
                        }
                    }
                }
            }
        }.aspectRatio(pose.aspect, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 15))
    }
}

func degrees(_ value: Double?) -> String {
    value.map { "\(Int($0.rounded()))°" } ?? "—"
}

struct Review: View {
    @Binding var clip: Clip
    let hand: Hand
    let angle: Viewpoint
    @Binding var moment: Moment
    @State private var playing = false
    @State private var skeleton = true
    @State private var invalid = false
    @State private var showBall = true

    private var trail: [Ball?] {
        guard showBall && !clip.tracking.path.isEmpty else { return [] }
        return (max(0,clip.index-18)...clip.index).map { clip.tracking.path[$0] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            #if targetEnvironment(simulator) && DEBUG
            if clip.current.replayedPose {
                Label("Simulator preview · Poses from Mac", systemImage: "desktopcomputer")
                    .font(.caption.bold()).foregroundStyle(Palette.rust)
            } else if clip.frames.allSatisfy({ $0.poseFailed }) {
                Text("Body tracking unavailable in this simulator. Use the Mac preview or a physical iPhone to test posture.")
                    .font(.footnote).foregroundStyle(Palette.rust)
            }
            #else
            if clip.frames.allSatisfy({ $0.poseFailed }) {
                Text("Body tracking failed. Mark the events manually or try reopening the clip.")
                    .font(.footnote).foregroundStyle(Palette.rust)
            }
            #endif
            Still(frame: clip.current, hand: hand, skeleton: skeleton,
                  ball: showBall ? clip.tracking.path[clip.index] : nil, trail: trail)
                .frame(maxWidth: .infinity, maxHeight: 370)
            controls
            if angle != .hands {
                trackingPanel
                if let run = clip.possession, clip.marks[.release] == nil {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Review ball flight", systemImage: "basketball").font(.subheadline.bold())
                        Text("The hands became unclear. Check when the ball leaves the fingertips, then tap Mark here. This shortcut won’t set the release time.")
                            .font(.caption)
                        Button("Inspect rising ball") { inspect(.release, run.flight) }.buttonStyle(.bordered)
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
                } else if let review = clip.wristReviews[hand], clip.marks[.lift] == nil || clip.marks[.release] == nil {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Review wrist motion", systemImage: "hand.raised").font(.subheadline.bold())
                        Text("Check the player and ball. Step to the correct frame, then tap Mark here. These shortcuts are excluded from your report.")
                            .font(.caption)
                        HStack {
                            if clip.marks[.lift] == nil {
                                Button("Wrist rising") { inspect(.lift, review.rise) }
                            }
                            if clip.marks[.release] == nil {
                                Button("Wrist high") { inspect(.release, review.high) }
                            }
                        }.buttonStyle(.bordered)
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
                }
                Toggle("Show tracked joints", isOn: $skeleton).toggleStyle(.switch)
                if angle.isSide {
                    let pose = clip.current.pose(hand)
                    HStack {
                        tile("Elbow", degrees(pose.elbow))
                        tile("Knee", degrees(pose.knee))
                    }
                    Text("2D angles at this frame. A dash means a joint is unclear. Check the overlay before comparing.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Front and back views are for visual alignment. Joint angles require a side view.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if angle != .hands {
                PhaseTimeline(clip: clip, moment: $moment) { event in
                    playing = false
                    moment = event
                    if let i = clip.marks[event] { clip.index = i }
                }
            }
            Picker("Review event", selection: $moment) {
                ForEach(Moment.allCases) { event in
                    Text(event.rawValue + (clip.marks[event] == nil ? "" : " ✓")).tag(event)
                }
            }.pickerStyle(.menu)
            if clip.automatic.contains(moment) {
                let assisted = clip.tracking.assisted.contains(moment)
                Label(assisted ? "Assisted estimate · Verify the frame" : "Auto estimate · Check the frame", systemImage: "scope")
                    .font(.subheadline.bold()).foregroundStyle(Palette.rust)
                if moment == .takeoff || moment == .landing {
                    Text("Estimated from ankle motion and visible shoe edges when available. Check toe contact manually.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if assisted && moment == .release && clip.possession != nil {
                    Text("A closer view recovered a raised wrist after the pose was lost. Either hand may support this estimate. Check the fingertips, then use Mark here to confirm or move the marker.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if assisted && clip.tracking.usedProfile {
                    Text("Side view. The shooting wrist was unclear. Check the ball and both hands, then use Mark here to confirm or correct the estimate.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if assisted {
                    Text("The first pass had limited ball evidence. Check the ball and wrist before comparing times. Use Mark here to confirm or move the marker.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if moment == .release {
                    Text("Estimated from the growing gap between ball and wrist. Fingertip contact can end earlier.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else if clip.tracking.suggestions[moment] != nil {
                Button("Restore estimate") {
                    playing = false
                    invalid = !clip.restore(moment)
                    if !invalid, let i = clip.marks[moment] { clip.index = i }
                }.foregroundStyle(Palette.rust)
            }
            Text(moment.instruction).font(.subheadline)
            HStack {
                Button {
                    playing = false
                    invalid = !clip.mark(moment)
                } label: {
                    Label(clip.marks[moment] == nil || clip.automatic.contains(moment) ? "Mark here" : "Move here", systemImage: "scope")
                        .font(.subheadline.bold()).foregroundStyle(Palette.rust)
                }
                Spacer()
                if let index = clip.marks[moment] {
                    Button(String(format: "Go to %.2fs", clip.frames[index].seconds)) {
                        playing = false
                        clip.index = index
                    }.font(.footnote.monospacedDigit())
                    Button { clip.clear(moment); invalid = false } label: {
                        Image(systemName: "xmark.circle").padding(6)
                    }.accessibilityLabel("Clear marker")
                }
            }
            if invalid { Text("This conflicts with the order of other markers. Move or clear the conflicting marker first.").foregroundStyle(Palette.rust) }
            if let offset = clip.milliseconds(from: .dip, to: .lift) {
                Text("Lift relative to low point: \(signed(offset))").font(.subheadline.bold())
            }
            if let elapsed = clip.milliseconds(from: .lift, to: .release) {
                Text("Lift to release: \(elapsed) ms").font(.subheadline.bold())
            }
        }
        .onChange(of: moment) { _, event in
            playing = false
            invalid = false
            if let i = clip.marks[event] { clip.index = i }
        }
        .task(id: playing) {
            guard playing else { return }
            if clip.index == clip.frames.count-1 { clip.index = 0 }
            while clip.index+1 < clip.frames.count {
                let delay = clip.frames[clip.index+1].seconds - clip.current.seconds
                do { try await Task.sleep(for: .seconds(delay*2)) } catch { return }
                guard !Task.isCancelled, playing, clip.index+1 < clip.frames.count else { return }
                clip.index += 1
            }
            playing = false
        }
    }

    private func inspect(_ event: Moment, _ index: Int) {
        playing = false
        invalid = false
        moment = event
        clip.index = index
    }

    private var trackingPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(clip.current.ranModel ? "CORE ML + MOTION" : "COLOR + MOTION")
                    .font(.caption2.monospaced().bold())
                Spacer()
                if let ball = clip.tracking.path[clip.index] {
                    Text(ball.source.rawValue).font(.caption).foregroundStyle(.secondary)
                }
            }
            if clip.tracking.path.isEmpty {
                Label("No clear ball path", systemImage: "eye.slash")
                Text("Check the shooting hand and use an orange ball against a contrasting background. Set times manually below.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Toggle("Show ball path", isOn: $showBall).toggleStyle(.switch)
                if showBall && clip.tracking.path[clip.index] == nil {
                    Text("Ball not tracked in this frame.").font(.footnote)
                }
                HStack {
                    ForEach([Moment.lift, .release]) { event in
                        Button {
                            playing = false
                            moment = event
                            if let i = clip.marks[event] { clip.index = i }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(event.rawValue).font(.subheadline.bold())
                                if let i = clip.marks[event] {
                                    Text(String(format: "%.3f s", clip.frames[i].seconds))
                                        .font(.title3.monospacedDigit().bold())
                                    Text(clip.automatic.contains(event) ? (clip.tracking.assisted.contains(event) ? "Assisted estimate" : "Auto estimate") : "Manual").font(.caption)
                                } else {
                                    Text("Set manually").font(.callout)
                                }
                            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(moment == event ? Palette.orange.opacity(0.17) : Palette.ink.opacity(0.06),
                                            in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
                if clip.marks[.release] == nil && clip.tracking.suggestions[.release] == nil {
                    Text("Couldn’t confirm sustained ball–wrist separation. Check the release manually.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var controls: some View {
        VStack {
            Slider(value: Binding(get: { Double(clip.index) }, set: { playing = false; clip.index = Int($0.rounded()) }),
                   in: 0...Double(clip.frames.count-1), step: 1)
                .accessibilityLabel("Sampled video frame")
            HStack {
                Button { playing.toggle() } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 36, height: 36)
                }.accessibilityLabel(playing ? "Pause" : "Play")
                Text("½×").font(.footnote)
                Spacer()
                Text(String(format: "%.2f s", clip.current.seconds)).monospacedDigit()
                Spacer()
                ForEach([-1,1], id: \.self) { step in
                    Button {
                        playing = false
                        clip.index += step
                    } label: {
                        Image(systemName: step == 1 ? "forward.frame.fill" : "backward.frame.fill").frame(width: 39, height: 39)
                    }.disabled(!clip.frames.indices.contains(clip.index+step))
                }
            }
        }
    }

    private func tile(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading) {
            Text(name.uppercased()).font(.caption.monospaced())
            Text(value).font(.title.bold().monospacedDigit())
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }
}

func signed(_ n: Int) -> String { String(format: "%+d ms", n) }

struct Comparison: View {
    let mine: Clip
    let model: Clip
    let hand: Hand
    let modelHand: Hand
    let angle: Viewpoint
    @State var moment: Moment
    @State private var offsetMS = 0.0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Compare").font(.largeTitle.bold())
                    Spacer()
                    Button("Done") { dismiss() }
                }
                Picker("Moment", selection: $moment) {
                    ForEach(Moment.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu)
                HStack(alignment: .top) {
                    column("My shot", mine, hand)
                    column("Reference", model, modelHand)
                }
                if mine.marks[moment] != nil && model.marks[moment] != nil {
                    VStack(spacing: 9) {
                        HStack {
                            Text("Sync · " + moment.rawValue).font(.headline)
                            Spacer()
                            Button(offsetMS == 0 ? "At event" : signed(Int(offsetMS)) + " ↺") { offsetMS = 0 }
                                .font(.subheadline.monospacedDigit().bold()).foregroundStyle(Palette.rust)
                        }
                        Slider(value: $offsetMS, in: -300...300, step: 10)
                            .accessibilityLabel("Time relative to event in milliseconds")
                        HStack {
                            Text("300 ms before")
                            Spacer()
                            Text("300 ms after")
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("Timing differences").font(.title2.bold())
                timing("Loading time", .down, .dip)
                timing("Lift relative to low point", .dip, .lift)
                timing("Set point to release", .set, .release)
                timing("Lift to release", .lift, .release)
                if mine.marks[.takeoff] != nil || model.marks[.takeoff] != nil {
                    timing("Release relative to jump apex", .apex, .release)
                    timing("Time airborne", .takeoff, .landing)
                }
                Text("Difference = my time − reference time. Check automatic estimates before comparing. Video is sampled at up to 30 frames/s. Small differences can be sampling error. Compare clips recorded at normal speed.")
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding(22)
        }.background(Palette.paper).foregroundStyle(Palette.ink).tint(Palette.rust)
        .onChange(of: moment) { _, _ in offsetMS = 0 }
        #if os(macOS)
        .frame(width: 520, height: 670)
        #endif
    }

    private func column(_ title: String, _ clip: Clip, _ side: Hand) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.headline)
            if let i = clip.sampleIndex(around: moment, offsetMS: Int(offsetMS)) {
                let frame = clip.frames[i]
                Still(frame: frame, hand: side, skeleton: angle != .hands, ball: clip.tracking.path[i])
                if let anchor = clip.marks[moment] {
                    let delta = Int(((frame.seconds - clip.frames[anchor].seconds)*1000).rounded())
                    Text(delta == 0 ? (clip.automatic.contains(moment) ? "Auto estimate" : "Manual") : signed(delta))
                        .font(.caption.bold().monospacedDigit())
                }
                if angle.isSide {
                    Text("Elbow   " + degrees(frame.pose(side).elbow))
                    Text("Knee    " + degrees(frame.pose(side).knee))
                }
            } else if clip.marks[moment] != nil {
                Text("No frame at this time.").font(.subheadline)
            } else { Text("Mark \(moment.rawValue.lowercased()) in this clip first.").font(.subheadline) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func timing(_ label: String, _ a: Moment, _ b: Moment) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.headline)
            if let x = mine.milliseconds(from: a, to: b), let y = model.milliseconds(from: a, to: b) {
                Text(signed(x-y)).font(.title.bold()).foregroundStyle(Palette.rust)
                Text("Mine \(x) ms   /   Reference \(y) ms").font(.caption)
                if mine.automatic.contains(a) || mine.automatic.contains(b) ||
                    model.automatic.contains(a) || model.automatic.contains(b) {
                    Text("Includes auto estimates").font(.caption).foregroundStyle(.secondary)
                }
            } else { Text("Mark both events in both clips.").font(.subheadline) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct PhaseTimeline: View {
    let clip: Clip
    @Binding var moment: Moment
    let select: (Moment) -> Void
    @State private var expanded = false

    private var ordered: [Moment] {
        Moment.allCases.filter { clip.marks[$0] != nil }.sorted {
            (clip.marks[$0] ?? 0) < (clip.marks[$1] ?? 0)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Shot timeline").font(.title3.bold())
                Spacer()
                Text("\(clip.marks.count) marked").font(.caption.monospacedDigit())
            }
            if !ordered.isEmpty {
                Canvas { context, size in
                    let first = clip.frames[0].seconds
                    let duration = max(0.001, (clip.frames.last?.seconds ?? first)-first)
                    func x(_ i: Int) -> Double {
                        6 + (size.width-12)*(clip.frames[i].seconds-first)/duration
                    }
                    let line = CGRect(x: 6, y: 13, width: size.width-12, height: 2)
                    context.fill(Path(line), with: .color(Palette.paper.opacity(0.3)))
                    for (event,index) in clip.marks {
                        let point = CGRect(x: x(index)-4, y: 10, width: 8, height: 8)
                        context.fill(Path(ellipseIn: point), with: .color(clip.automatic.contains(event) ? Palette.orange : Palette.paper))
                    }
                    context.fill(Path(CGRect(x: x(clip.index)-1, y: 0, width: 2, height: 28)), with: .color(.white))
                }.frame(height: 28)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ordered) { event in
                            if let i = clip.marks[event] {
                                Button { select(event) } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(event.rawValue).font(.subheadline.bold())
                                        Text(String(format: "%.3f s", clip.frames[i].seconds)).font(.body.monospacedDigit())
                                        Text(clip.automatic.contains(event) ? (clip.tracking.assisted.contains(event) ? "Assisted" : "Auto") : "Manual").font(.caption)
                                    }.padding(11)
                                        .foregroundStyle(moment == event ? Palette.ink : Palette.paper)
                                        .background(moment == event ? Palette.orange : Color.white.opacity(0.11),
                                                    in: RoundedRectangle(cornerRadius: 12))
                                }
                            }
                        }
                    }
                }
            }
            if clip.marks.count < Moment.allCases.count {
                Button { expanded.toggle() } label: {
                    Label("Unmarked events", systemImage: expanded ? "chevron.up" : "chevron.down")
                        .font(.subheadline.bold())
                }
                if expanded {
                    Text("Only mark visible actions. A grounded shot has no flight events.")
                        .font(.footnote)
                    ForEach(Moment.allCases.filter { clip.marks[$0] == nil }) { event in
                        Button { select(event) } label: {
                            HStack {
                                Text(event.rawValue)
                                Spacer()
                                Text(clip.tracking.suggestions[event] == nil ? "Not detected" : "Not applied")
                                    .font(.caption)
                            }.padding(.vertical, 4)
                        }
                    }
                }
            }
        }.padding(16).foregroundStyle(Palette.paper).background(Palette.ink, in: RoundedRectangle(cornerRadius: 18))
    }
}
