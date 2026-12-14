import SwiftUI
import ImageIO

struct Still: View {
    let frame: Sample
    let hand: Hand
    let skeleton: Bool

    var body: some View {
        let pose = frame.pose(hand)
        ZStack {
            if let source = CGImageSourceCreateWithData(frame.jpeg as CFData, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                Image(decorative: image, scale: 1).resizable()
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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Still(frame: clip.current, hand: hand, skeleton: skeleton)
                .frame(maxWidth: .infinity, maxHeight: 370)
            controls
            if angle != .hands {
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
            Text("Manual markers").font(.title3.bold())
            Picker("Event", selection: $moment) {
                ForEach(Moment.allCases) { event in
                    Text(event.rawValue + (clip.marks[event] == nil ? "" : " ✓")).tag(event)
                }
            }.pickerStyle(.segmented)
            Text(moment.instruction).font(.subheadline)
            HStack {
                Button {
                    playing = false
                    invalid = !clip.mark(moment)
                } label: {
                    Label(clip.marks[moment] == nil ? "Mark here" : "Move here", systemImage: "scope")
                        .font(.subheadline.bold()).foregroundStyle(Palette.rust)
                }
                Spacer()
                if let index = clip.marks[moment] {
                    Button(String(format: "Go to %.2fs", clip.frames[index].seconds)) {
                        playing = false
                        clip.index = index
                    }.font(.footnote.monospacedDigit())
                    Button { clip.marks[moment] = nil; invalid = false } label: {
                        Image(systemName: "xmark.circle").padding(6)
                    }.accessibilityLabel("Clear marker")
                }
            }
            if invalid { Text("Release must be after both low point and lift.").foregroundStyle(Palette.rust) }
            if let offset = clip.milliseconds(from: .dip, to: .lift) {
                Text("Lift relative to low point: \(signed(offset))").font(.subheadline.bold())
            }
            if let elapsed = clip.milliseconds(from: .lift, to: .release) {
                Text("Lift to release: \(elapsed) ms").font(.subheadline.bold())
            }
        }
        .onChange(of: moment) { _, _ in invalid = false }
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
                }.pickerStyle(.segmented)
                HStack(alignment: .top) {
                    column("My shot", mine, hand)
                    column("Reference", model, modelHand)
                }
                Text("Timing differences").font(.title2.bold())
                timing("Lift relative to low point", .dip, .lift)
                timing("Lift to release", .lift, .release)
                Text("Difference = my time − reference time. Manual markers use sampled video, up to 20 frames/s. Small differences can be sampling error. Compare clips recorded at normal speed.")
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding(22)
        }.background(Palette.paper).foregroundStyle(Palette.ink).tint(Palette.rust)
        #if os(macOS)
        .frame(width: 520, height: 670)
        #endif
    }

    private func column(_ title: String, _ clip: Clip, _ side: Hand) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.headline)
            if let i = clip.marks[moment] {
                let frame = clip.frames[i]
                Still(frame: frame, hand: side, skeleton: angle != .hands)
                if angle.isSide {
                    Text("Elbow   " + degrees(frame.pose(side).elbow))
                    Text("Knee    " + degrees(frame.pose(side).knee))
                }
            } else { Text("Mark \(moment.rawValue.lowercased()) in this clip first.").font(.subheadline) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func timing(_ label: String, _ a: Moment, _ b: Moment) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.headline)
            if let x = mine.milliseconds(from: a, to: b), let y = model.milliseconds(from: a, to: b) {
                Text(signed(x-y)).font(.title.bold()).foregroundStyle(Palette.rust)
                Text("Mine \(x) ms   /   Reference \(y) ms").font(.caption)
            } else { Text("Mark both events in both clips.").font(.subheadline) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }
}
