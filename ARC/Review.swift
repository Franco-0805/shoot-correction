import SwiftUI
import ImageIO

struct Still: View {
    let frame: Sample
    let hand: Hand
    let skeleton: Bool
    var ball: Ball? = nil
    var trail: [Ball?] = []
    var highlighted: JointAngle? = nil
    var anglePose: Pose? = nil

    var body: some View {
        let pose = anglePose ?? frame.pose(hand)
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
                    if let highlighted, highlighted.degrees(in: pose) != nil {
                        let (a,b,c) = highlighted.joints
                        if let u = point(a), let v = point(b), let w = point(c) {
                            let start = atan2(u.y-v.y,u.x-v.x)
                            let end = atan2(w.y-v.y,w.x-v.x)
                            let turn = atan2(sin(end-start),cos(end-start))
                            let radius = min(26, 0.55 * min(hypot(u.x-v.x,u.y-v.y), hypot(w.x-v.x,w.y-v.y)))
                            var rays = Path()
                            rays.move(to: u)
                            rays.addLine(to: v)
                            rays.addLine(to: w)
                            var arc = Path()
                            arc.addArc(center: v, radius: radius, startAngle: .radians(start),
                                       endAngle: .radians(start+turn), clockwise: turn < 0)
                            var wedge = arc
                            wedge.addLine(to: v)
                            wedge.closeSubpath()
                            context.fill(wedge, with: .color(Palette.orange.opacity(0.6)))
                            rays.addPath(arc)
                            context.stroke(rays, with: .color(.black.opacity(0.7)), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                            context.stroke(rays, with: .color(.white), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            context.fill(Path(ellipseIn: CGRect(x: v.x-4,y: v.y-4,width: 8,height: 8)), with: .color(Palette.orange))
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

private struct ReleaseStrip: View {
    let frames: [Sample]
    let detail: FlightReview
    let selected: Int
    let select: (Int) -> Void

    private func crop(_ frame: Sample) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(frame.jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let scale = CGAffineTransform(scaleX: CGFloat(image.width), y: CGFloat(image.height))
        let rect = detail.crop(aspect: Double(image.width)/Double(image.height))
        return image.cropping(to: rect.applying(scale).integral)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Release close-up", systemImage: "viewfinder").font(.subheadline.bold())
            HStack(spacing: 5) {
                ForEach(detail.neighbors(in: frames), id: \.self) { i in
                    if let image = crop(frames[i]) {
                        Button { select(i) } label: {
                            VStack(spacing: 4) {
                                Image(decorative: image, scale: 1).resizable().aspectRatio(1, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(selected == i ? Palette.orange : Color.clear, lineWidth: 3))
                                Text(String(format: "%.2fs", frames[i].seconds))
                                    .font(.caption2.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Inspect release at " + String(format: "%.3f seconds", frames[i].seconds))
                        .accessibilityAddTraits(selected == i ? .isSelected : [])
                    }
                }
            }.frame(maxWidth: 480)
            Text("Tap a frame to inspect the gap between the ball and fingers. Confirm the time below.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct JointEditor: View {
    @Binding var clip: Clip
    let hand: Hand
    let index: Int
    let angle: JointAngle
    @State private var selected: Joint
    @State private var edits: [Joint:CGPoint]
    @Environment(\.dismiss) private var dismiss

    init(clip: Binding<Clip>, hand: Hand, angle: JointAngle) {
        _clip = clip
        self.hand = hand
        self.angle = angle
        index = clip.wrappedValue.index
        _selected = State(initialValue: angle.joints.1)
        _edits = State(initialValue: clip.wrappedValue.edits(at: index, hand: hand))
    }

    private var preview: Pose {
        var copy = clip
        copy.setEdits(edits, at: index, hand: hand)
        return copy.anglePose(at: index, hand: hand)
    }

    var body: some View {
        let pose = preview
        let (a,b,c) = angle.joints
        VStack(spacing: 12) {
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Text("Adjust joints").font(.headline)
                Spacer()
                Button("Apply") {
                    if clip.setEdits(edits, at: index, hand: hand) { dismiss() }
                }.fontWeight(.bold)
            }
            ScrollView {
                VStack(spacing: 12) {
                    HStack {
                        Text("\(hand.rawValue) \(angle.rawValue.lowercased())")
                        Text(degrees(angle.degrees(in: pose))).font(.title2.bold().monospacedDigit())
                        Spacer()
                        Text(String(format: "%.3f s", clip.frames[index].seconds)).monospacedDigit()
                    }
                    Picker("Joint to adjust", selection: $selected) {
                        ForEach([a,b,c],id:\.self) { joint in
                            Text(joint.rawValue.capitalized).tag(joint)
                        }
                    }.pickerStyle(.segmented).labelsHidden()
                    Text("Tap or drag to place the selected joint. Only mark joints you can see.")
                        .font(.subheadline)
                    Still(frame: clip.frames[index], hand: hand, skeleton: true,
                          highlighted: angle, anglePose: pose)
                        .overlay {
                            GeometryReader { proxy in
                                let size = proxy.size
                                if let point = pose.points[selected] {
                                    Circle().stroke(.black,lineWidth:5)
                                        .overlay(Circle().stroke(Palette.orange,lineWidth:3))
                                        .frame(width: 24,height: 24)
                                        .position(x: point.x*size.width, y: point.y*size.height)
                                }
                                Color.clear.contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance: 0).onChanged { touch in
                                        let p = CGPoint(x: touch.location.x/size.width, y: touch.location.y/size.height)
                                        if Pose.onScreen(p) { edits[selected] = p }
                                    })
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: 410)
                    HStack {
                        nudge("left", -1, 0, pose)
                        nudge("up", 0, -1, pose)
                        nudge("down", 0, 1, pose)
                        nudge("right", 1, 0, pose)
                    }
                    Button("Reset \(selected.rawValue)") { edits[selected] = nil }
                        .disabled(edits[selected] == nil)
                    Text("Changes affect angles on this frame and side only. Timing stays unchanged. Adjusted angles are excluded from coaching prompts.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }.padding(18).background(Palette.paper).foregroundStyle(Palette.ink).tint(Palette.rust)
        #if os(macOS)
        .frame(width: 480,height: 740)
        #endif
    }

    private func nudge(_ direction: String, _ x: Double, _ y: Double, _ pose: Pose) -> some View {
        Button {
            guard let p = pose.points[selected] else { return }
            let point = CGPoint(x:p.x+x/(540*pose.aspect), y:p.y+y/540)
            if Pose.onScreen(point) { edits[selected] = point }
        } label: {
            Image(systemName:"arrow." + direction).frame(width:38,height:34)
        }.buttonStyle(.bordered).disabled(pose.points[selected] == nil)
            .accessibilityLabel("Move \(selected.rawValue) \(direction)")
    }
}

struct Review: View {
    @Binding var clip: Clip
    let hand: Hand
    let angle: Viewpoint
    @Binding var moment: Moment
    @State private var pendingInspection: Int?
    @State private var playing = false
    @State private var skeleton = true
    @State private var invalid = false
    @State private var showBall = true
    @State private var selectedAngle = JointAngle.elbow
    @State private var adjusting = false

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
            Still(frame: clip.current, hand: hand, skeleton: skeleton && showPlayer,
                  ball: showBall && showPlayer ? clip.tracking.path[clip.index] : nil,
                  trail: showPlayer ? trail : [], highlighted: angle.isSide ? selectedAngle : nil,
                  anglePose: angle.isSide ? clip.anglePose(at:clip.index,hand:hand) : nil)
                .frame(maxWidth: .infinity, maxHeight: 370)
            controls
            actionPicker
            if clip.isShot { shotTools }
        }
        .sheet(isPresented: $adjusting) {
            JointEditor(clip:$clip, hand:hand, angle:selectedAngle)
        }
        .onChange(of: clip.action) { _, _ in
            playing = false
            invalid = false
            pendingInspection = nil
        }
        .onChange(of: moment) { _, event in
            playing = false
            invalid = false
            if let i = pendingInspection ?? clip.marks[event], clip.frames.indices.contains(i) { clip.index = i }
            pendingInspection = nil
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

    private var showPlayer: Bool { clip.isShot && !clip.uncertainShooter }

    @ViewBuilder private var actionPicker: some View {
        HStack {
            Text("Action").font(.subheadline.bold())
            Spacer()
            Picker("Action", selection: $clip.action) {
                ForEach(ClipAction.allCases, id: \.self) { action in
                    Text(action.rawValue).tag(action)
                }
            }.labelsHidden().pickerStyle(.menu)
        }
        if clip.action == .review {
            Text("Check the full play. A pass or layup can also send the ball upward. Choose Shot only if you can confirm a regular shot.")
                .font(.subheadline).foregroundStyle(Palette.rust)
            if let index = clip.flightReviewFrame {
                Button("Inspect rising ball") {
                    playing = false
                    clip.index = index
                }.buttonStyle(.bordered)
            }
        } else if !clip.isShot {
            Text("Excluded from shot reports, comparisons and reference profiles. Choose Shot to return to your markers.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var shotTools: some View {
        if angle != .hands {
            if clip.uncertainShooter {
                Label("Player unclear · Timing only", systemImage: "person.crop.circle.badge.questionmark")
                    .font(.subheadline.bold()).foregroundStyle(Palette.rust)
                Text("The shooter could not be identified. Body measurements are hidden even after you mark the time.")
                    .font(.caption)
            }
            if !playing, let detail = clip.releaseDetail,
               detail.neighbors(in: clip.frames).contains(clip.index) {
                ReleaseStrip(frames: clip.frames, detail: detail, selected: clip.index) {
                    inspect(.release, $0)
                }
            }
            if !clip.uncertainShooter { trackingPanel }
            if let flight = clip.possession?.flight ?? clip.flightReviewFrame, clip.marks[.release] == nil {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Review ball flight", systemImage: "basketball").font(.subheadline.bold())
                    Text("Check the player and the first gap between the ball and fingertips. This shortcut only moves the playhead. Tap Mark here to set the time.")
                        .font(.caption)
                    Button("Inspect rising ball") { inspect(.release, flight) }.buttonStyle(.bordered)
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
            }
            if let review = clip.wristReviews[hand], clip.marks[.lift] == nil || clip.marks[.release] == nil {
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
            if !clip.uncertainShooter {
                Toggle("Show tracked joints", isOn: $skeleton).toggleStyle(.switch)
            }
            if angle.isSide && !clip.uncertainShooter {
                let pose = clip.anglePose(at:clip.index,hand:hand)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118))], spacing: 8) {
                    ForEach(JointAngle.allCases) { joint in
                        Button {
                            playing = false
                            selectedAngle = joint
                            skeleton = true
                        } label: {
                            tile(joint.rawValue, degrees(joint.degrees(in: pose)))
                                .overlay(RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(selectedAngle == joint && skeleton ? Palette.orange : .clear, lineWidth: 2))
                        }.buttonStyle(.plain)
                    }
                }
                Button {
                    playing = false
                    adjusting = true
                } label: {
                    Label("Adjust " + selectedAngle.rawValue.lowercased() + " points", systemImage: "scope")
                }.buttonStyle(.bordered)
                if clip.edited(selectedAngle, at:clip.index, hand:hand) {
                    Text("Manually adjusted on this frame").font(.caption.bold()).foregroundStyle(Palette.rust)
                }
                Text("Tap an angle to highlight it. These are 2D angles at this frame. A dash means a joint is unclear.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if !angle.isSide {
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
            if assisted && moment == .lift && clip.usesEarlierLift {
                Text("Both hands rose before the ball track became clear. Check that the same player started lifting the ball here, then confirm the frame.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if assisted && moment == .lift && clip.overheadLift != nil {
                Text("A wrist and the area around the ball moved up before a gap in tracking. Check the player and the first frame of the lift.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if assisted && clip.overheadPath != nil {
                Text("Only a short view of the raised hands was clear. Check the player and the first gap between the ball and fingertips, then tap Mark here.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if assisted && clip.useRaisedSubject {
                Text("This estimate follows the ball and raised hands. Check the player, ball and frame, then tap Mark here to confirm or adjust.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if assisted && moment == .release && clip.possession != nil {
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

    private func inspect(_ event: Moment, _ index: Int) {
        playing = false
        invalid = false
        pendingInspection = event == moment ? nil : index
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
                Still(frame: frame, hand: side, skeleton: angle != .hands && !clip.uncertainShooter,
                      ball: clip.uncertainShooter ? nil : clip.tracking.path[i],
                      anglePose: clip.anglePose(at:i,hand:side))
                if let anchor = clip.marks[moment] {
                    let delta = Int(((frame.seconds - clip.frames[anchor].seconds)*1000).rounded())
                    Text(delta == 0 ? (clip.automatic.contains(moment) ? "Auto estimate" : "Manual") : signed(delta))
                        .font(.caption.bold().monospacedDigit())
                }
                if angle.isSide && !clip.uncertainShooter {
                    ForEach(JointAngle.allCases) { joint in
                        HStack {
                            Text(joint.rawValue)
                            Spacer()
                            Text(degrees(joint.degrees(in: clip.anglePose(at:i,hand:side)))).monospacedDigit()
                        }.font(.subheadline)
                    }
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
