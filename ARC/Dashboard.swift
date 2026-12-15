import SwiftUI

struct LibraryScreen: View {
    @ObservedObject var library: ReferenceLibrary
    let shot: ShotSummary?
    @State private var name = ""
    @State private var pending: PlayerProfile?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("References").font(.largeTitle.bold())
                    Spacer()
                    Button("Done") { dismiss() }
                }
                if library.unreadable {
                    Text(LibraryError.unavailable.localizedDescription).foregroundStyle(Palette.rust)
                } else if let shot {
                    Text("\(shot.type.rawValue) · \(shot.view.rawValue) view · \(shot.hand.rawValue) hand")
                        .font(.subheadline)
                    if shot.readings.isEmpty {
                        Text("No measurements to save. Review the event markers first.")
                    } else {
                        TextField("Player or style name", text: $name)
                            .textFieldStyle(.roundedBorder)
                        Text("Reuse a name to add another shot with the same view, shooting hand and shot type. Only the name and measurement data stay on this device.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button {
                            do { try library.save(shot, as: name); dismiss() }
                            catch { self.error = error.localizedDescription }
                        } label: { ActionLabel(title: "Save measurements", icon: "plus") }
                        .buttonStyle(.plain).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } else {
                    Text("Import a shot and choose Save as reference. You can build a profile from several clips.")
                }
                Divider()
                Text("Local profiles · \(library.profiles.count)").font(.title3.bold())
                ForEach(library.profiles) { profile in
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(profile.name).font(.headline)
                            Text("\(profile.type.rawValue) · \(profile.view.rawValue) view")
                            Text("\(profile.hand.rawValue) hand · \(profile.shots.count) samples")
                        }.font(.subheadline)
                        Spacer()
                        if let shot, profile.matches(shot), profile.hand == shot.hand {
                            Button("Use name") { name = profile.name }.font(.caption)
                        }
                        Button { pending = profile } label: { Image(systemName: "trash") }
                            .accessibilityLabel("Delete " + profile.name)
                    }
                    Divider()
                }
                if let error { Text(error).foregroundStyle(Palette.rust) }
            }.padding(22)
        }.background(Palette.paper).foregroundStyle(Palette.ink).tint(Palette.rust)
        .confirmationDialog("Delete this local profile and all its samples?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { profile in
            Button("Delete " + profile.name, role: .destructive) {
                do { try library.remove(profile.id) } catch { self.error = error.localizedDescription }
            }
        }
        #if os(macOS)
        .frame(width: 500, height: 620)
        #endif
    }
}

struct Dashboard: View {
    let clip: Clip
    let shot: ShotSummary
    let profiles: [PlayerProfile]
    let personalOptions: [PlayerProfile]
    @State private var historyID: UUID?
    @State private var selected: UUID?
    @State private var evidence: Metric?
    @Environment(\.dismiss) private var dismiss

    init(clip: Clip, shot: ShotSummary, reference: ShotSummary?, saved: [PlayerProfile]) {
        self.clip = clip
        self.shot = shot
        let current = reference.map { PlayerProfile(name: "Current reference", shot: $0, id: $0.id) }
        profiles = ([current].compactMap { $0 } + saved).filter { !$0.samples(for: shot).isEmpty }
        personalOptions = saved.filter { $0.hand == shot.hand && !$0.samples(for: shot).isEmpty }
        _selected = State(initialValue: profiles.first(where: { $0.id == reference?.id })?.id)
    }

    var body: some View {
        let profile = profiles.first { $0.id == selected }
        let options = personalOptions.filter { $0.id != selected }
        let history = options.first { $0.id == historyID }
        let report = Report(shot: shot, profile: profile, history: history)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Shot report").font(.largeTitle.bold())
                    Spacer()
                    Button("Done") { dismiss() }
                }
                Text("\(shot.type.rawValue) · \(shot.view.rawValue) view · \(shot.hand.rawValue) hand")
                    .font(.subheadline)
                if !profiles.isEmpty {
                    Picker("Compare with", selection: $selected) {
                        Text("Measurements only").tag(nil as UUID?)
                        ForEach(profiles) { p in
                            Text("\(p.name) · \(p.hand.rawValue) · n=\(p.samples(for: shot).count)").tag(Optional(p.id))
                        }
                    }.pickerStyle(.menu)
                }
                if let profile, !options.isEmpty {
                    Picker("My other shots", selection: $historyID) {
                        Text("This shot only").tag(nil as UUID?)
                        ForEach(options) { p in
                            Text(p.name).tag(Optional(p.id))
                        }
                    }.pickerStyle(.menu)
                    if history != nil {
                        Text("Using \(report.historyCount) additional shots. Shared clips and the current clip are excluded from your history.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Choose a profile of your own shots to check for repeated differences against " + profile.name + ".")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if shot.view.isSide && clip.isShot && !clip.uncertainShooter {
                    AnglePanel(clip: clip, shot: shot, report: report)
                } else if !shot.view.isSide && shot.view != .hands {
                    Label("Film from the side to measure knee, hip, shoulder and elbow angles.", systemImage: "camera")
                        .font(.subheadline)
                }
                summary(report, profile)
                if shot.view != .hands {
                    SequencePanel(clip: clip, shot: shot, references: profile?.samples(for: shot) ?? [])
                }
                if let metric = evidence, let i = clip.marks[metric.event] {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text(metric.event.rawValue).font(.headline)
                            Spacer()
                            Text(String(format: "%.3f s", clip.frames[i].seconds)).monospacedDigit()
                            Button { evidence = nil } label: { Image(systemName: "xmark.circle") }
                        }
                        Still(frame: clip.frames[i], hand: shot.hand, skeleton: !clip.uncertainShooter,
                              ball: clip.uncertainShooter ? nil : clip.tracking.path[i],
                              anglePose: clip.anglePose(at:i,hand:shot.hand))
                            .frame(maxWidth: .infinity, maxHeight: 290)
                    }
                }
                if !report.focus.isEmpty {
                    Text("Review first").font(.title2.bold())
                    ForEach(report.focus) { item in
                        Button { evidence = item.id } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(item.id.label).font(.headline)
                                    Spacer()
                                    Image(systemName: "viewfinder")
                                }
                                Text(item.evidence.rawValue + " · " + item.id.format(item.delta,signed: true))
                                    .font(.subheadline.bold()).foregroundStyle(Palette.rust)
                                if item.evidence == .repeated {
                                    Text("\(item.support) of \(item.attempts) shots beyond the band in the same direction.")
                                        .font(.footnote)
                                    if item.usableRefs >= 3 {
                                        Text(item.id.cue(higher: item.delta > 0)).font(.subheadline)
                                    } else {
                                        Text("Fewer than three reference samples. Check more reference shots before changing form.")
                                            .font(.footnote)
                                    }
                                } else {
                                    Text("Review the marked frames. A single comparison cannot establish a habit.")
                                        .font(.footnote)
                                }
                            }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Palette.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 15))
                        }.buttonStyle(.plain)
                    }
                }
                ForEach(MetricGroup.allCases) { group in
                    let data = shot.readings.filter { $0.metric.group == group }
                    if !data.isEmpty {
                        if group == .body {
                            DisclosureGroup("All joint angles") { measurements(data, report) }
                        } else {
                            Text(group.rawValue).font(.title2.bold())
                            measurements(data, report)
                        }
                    }
                }
                guide(report)
            }.padding(22)
        }
        .background(Palette.paper).foregroundStyle(Palette.ink).tint(Palette.rust)
        .onChange(of: selected) { _, _ in evidence = nil; historyID = nil }
        .onChange(of: historyID) { _, _ in evidence = nil }
        #if os(macOS)
        .frame(width: 530,height: 710)
        #endif
    }

    private func summary(_ report: Report, _ profile: PlayerProfile?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            #if targetEnvironment(simulator) && DEBUG
            if clip.current.replayedPose {
                Label("Simulator preview · Poses from Mac", systemImage: "desktopcomputer")
                    .font(.caption.bold())
            }
            #endif
            Text(profile == nil ? "YOUR MEASUREMENTS" : "SHARED MEASUREMENTS")
                .font(.caption.monospaced().bold()).tracking(1.3).foregroundStyle(Palette.orange)
            HStack(alignment: .firstTextBaseline) {
                let count = profile == nil ? shot.readings.count : report.rows.count
                Text(String(count))
                    .font(.system(size: 54,weight: .bold, design: .rounded))
                Text(count == 1 ? "metric" : "metrics").font(.title3)
            }
            if clip.marks[.release] == nil && !clip.automatic.isEmpty {
                Text("Release is missing. Mark it on the timeline before using automatic measurements for coaching.")
            } else if clip.needsTimingReview && !clip.automatic.isEmpty {
                Text("Check assisted markers on the timeline. Tap Mark here to confirm each one before comparing automatic measurements.")
            } else if shot.readings.isEmpty {
                Text("No reliable measurements yet. Review the low point, lift and release markers.")
            } else if let profile {
                Text(profile.name).font(.headline)
                if report.rows.isEmpty { Text("No shared measurements. Check the markers in both clips.") }
                else if !report.focus.isEmpty { Text("Tap a focus item to inspect the frame.") }
                else if report.rows.contains(where: { $0.evidence == .reversal }) {
                    Text("Matching the overall pace changes the direction of a timing difference. Review the sequence before adjusting.")
                }
                else if report.rows.contains(where: { $0.evidence == .pace }) {
                    Text("Your overall pace differs. Some timing gaps fall inside the band after aligning the two shooting rhythms.")
                }
                else if report.rows.contains(where: { $0.evidence == .variable }) {
                    Text("Differences vary across shots. Review the measurements below before changing technique.")
                } else if report.rows.contains(where: { $0.evidence == .uncertain }) {
                    Text("Some readings lack nearby frames. Check these markers before comparing.")
                }
                else { Text("No priority adjustments. Review the measurements below.") }
            } else {
                Text(profiles.isEmpty ? "Add a different reference with the same view and shot type." : "Choose a reference above to see differences.")
            }
        }.padding(19).frame(maxWidth: .infinity,alignment: .leading)
            .foregroundStyle(Palette.paper).background(Palette.ink,in: RoundedRectangle(cornerRadius: 20))
    }

    private func measurements(_ data: [Reading], _ report: Report) -> some View {
        ForEach(data, id: \.metric) { item in
            measurement(item, report.rows.first { $0.id == item.metric })
            Divider()
        }
    }

    private func measurement(_ item: Reading, _ match: Finding?) -> some View {
        VStack(alignment: .leading,spacing: 8) {
            HStack {
                Text(item.metric.label).font(.headline)
                Spacer()
                Text(item.metric.format(item.value)).font(.headline.monospacedDigit())
            }
            if let match {
                HStack {
                    Text("Ref \(item.metric.format(match.target)) · n=\(match.count)")
                    Spacer()
                    Text(item.metric.format(match.delta,signed: true)).fontWeight(.bold)
                        .foregroundStyle(match.evidence == .repeated ? Palette.rust : Palette.ink)
                }.font(.subheadline)
                Text(match.evidence.rawValue).font(.footnote.bold())
                if let delta = match.paceDelta, match.evidence != .uncertain {
                    Text("At your pace: " + item.metric.format(delta, signed: true) + " vs. reference")
                        .font(.caption)
                }
                if match.attempts > 1 && match.evidence != .uncertain {
                    Text("Your median " + item.metric.format(match.personalMedian) + " · " + String(match.attempts) + " usable shots")
                        .font(.caption)
                }
                if match.evidence != .uncertain {
                GeometryReader { box in
                    let scale = max(match.tolerance*2,abs(match.delta)*1.15)
                    let half = box.size.width / 2
                    let band = half * match.tolerance/scale
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.ink.opacity(0.08)).frame(height: 6)
                        Capsule().fill(Palette.ink.opacity(0.16)).frame(width: band*2,height: 6).offset(x: half-band)
                        Rectangle().fill(Palette.ink).frame(width: 2,height: 16).offset(x: half-1)
                        Circle().fill(Palette.orange).frame(width: 12,height: 12).offset(x: half-6 + half*match.delta/scale)
                    }
                }.frame(height: 16).accessibilityHidden(true)
                }
            }
            HStack {
                if item.editedJoints == true {
                    Text("Adjusted joints · Descriptive only")
                } else if item.assisted == true {
                    Text("Review needed · Check the timeline")
                } else {
                    Text((match?.hasAuto ?? item.automatic) ? "Includes auto markers" : "Manual markers")
                }
                Spacer()
                if let match, match.evidence != .uncertain { Text("Band ±" + item.metric.format(match.tolerance)) }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }

    private func guide(_ report: Report) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Reading the report").font(.headline)
            if !report.rows.isEmpty {
                Text("Orange dot = your value. Center line = reference median. The shaded band is a review threshold. Each row scales independently. A difference does not establish a flaw.")
            }
            Text("At your pace rescales reference timing to your dip-to-release duration. The measured difference stays visible.")
            Text("Repeated means at least three shots and at least 75% of usable shots outside the band on the same side, including this shot. Older profiles without neighboring-frame data are descriptive only.")
            Text("Timing uses the second event minus the first for durations. For “vs.” rows, positive means the named action came later. TL = projected shoulder-to-hip length. Ball height uses the hip at leg drive and the shoulder at set and release.")
            Text("Missing markers and unclear joints are omitted. Compare similar camera angles. Check automatic markers before changing your form.")
        }.font(.footnote).foregroundStyle(.secondary)
    }
}

struct SequencePanel: View {
    let clip: Clip
    let shot: ShotSummary
    let references: [ShotSummary]
    @State private var selected: MotionChannel?

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text("Movement sequence").font(.title2.bold())
            if let c = shot.coordination, !c.peaks.isEmpty {
                HStack {
                    Text("Low point · 0 ms")
                    Spacer()
                    Text("Release · \(Int(c.durationMS.rounded())) ms")
                }.font(.caption.monospacedDigit())
                ForEach(c.peaks) { p in
                    Button { selected = selected == p.channel ? nil : p.channel } label: {
                        VStack(spacing: 6) {
                            HStack {
                                Text(p.channel.rawValue).font(.subheadline.bold())
                                Spacer()
                                Text("\(Int(p.timeMS.rounded())) ms").monospacedDigit()
                                Image(systemName: "viewfinder")
                            }
                            GeometryReader { box in
                                let w = max(0,Double(box.size.width)-12)
                                let x = w*p.timeMS/c.durationMS
                                let radius = w*p.marginMS/c.durationMS
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Palette.ink.opacity(0.10)).frame(height: 4)
                                    Capsule().fill(Palette.orange.opacity(0.35))
                                        .frame(width: 2*radius,height: 8).offset(x: x+6-radius)
                                    Circle().fill(Palette.orange).frame(width: 12,height: 12).offset(x: x)
                                }
                            }.frame(height: 12)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if selected == p.channel && clip.frames.indices.contains(p.frame) {
                        Still(frame: clip.frames[p.frame], hand: shot.hand, skeleton: true,
                              ball: clip.tracking.path[p.frame]).frame(maxWidth: .infinity,maxHeight: 270)
                    }
                }
                ForEach(PeakPair.allCases) { pair in
                    if let lag = pair.lag(c) {
                        Divider()
                        HStack {
                            Text(pair.rawValue)
                            Spacer()
                            Text(abs(lag.ms) <= lag.margin ? "Order unclear" : signed(Int(lag.ms.rounded())))
                                .font(.subheadline.bold().monospacedDigit())
                        }
                        if let ref = pair.reference(references,duration: c.durationMS) {
                            Text("Reference at your pace: " + signed(Int(ref.ms.rounded())) + " · n=\(ref.count)")
                                .font(.caption)
                        }
                    }
                }
                Text("Tap a dot to inspect the estimated peak speed. Shading shows timing ambiguity. Positive gaps mean the second movement peaked later. Wrist rise is measured relative to the shoulder.")
                    .font(.footnote)
            } else {
                Text("Check the low point and release markers. A clear, continuous motion is needed to separate speed peaks.")
                    .font(.footnote)
            }
            Text(shot.view.isSide ? "2D movement estimates only. Force and energy transfer cannot be measured here." : "Front and back views show vertical motion only. Use a side view for knee, upper arm and elbow motion.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(15).background(Palette.ink.opacity(0.045),in: RoundedRectangle(cornerRadius: 18))
    }
}

/// Show one event at a time so every angle can be checked on its source frame.
struct AnglePanel: View {
    let clip: Clip
    let shot: ShotSummary
    let report: Report
    @State private var selection: Moment?
    @State private var joint = JointAngle.elbow

    var body: some View {
        let stages = shot.angleStages.sorted { (clip.marks[$0] ?? 0) < (clip.marks[$1] ?? 0) }
        VStack(alignment: .leading, spacing: 12) {
            Text("Joint angles").font(.title2.bold())
            if let stage = selection ?? shot.preferredAngleStage, let i = clip.marks[stage] {
                let values = shot.readings.filter { $0.metric.angle?.stage == stage }
                let chosen = values.first { $0.metric.angle?.joint == joint } ?? values.first
                HStack {
                    ForEach(stages) { event in
                        Button {
                            selection = event
                        } label: {
                            Text(shortName(event)).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.75)
                                .padding(.vertical, 9).frame(maxWidth: .infinity)
                                .foregroundStyle(event == stage ? Palette.paper : Palette.ink)
                                .background(event == stage ? Palette.ink : Palette.ink.opacity(0.055),
                                            in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain).accessibilityLabel(event.rawValue)
                            .accessibilityAddTraits(event == stage ? .isSelected : [])
                    }
                }
                HStack {
                    Text(stage.rawValue).font(.headline)
                    Spacer()
                    Text(String(format: "%.3f s", clip.frames[i].seconds)).monospacedDigit()
                    Text(clip.automatic.contains(stage) ? "Estimate" : "Manual")
                        .font(.caption.bold()).foregroundStyle(Palette.rust)
                }
                Still(frame: clip.frames[i], hand: shot.hand, skeleton: true,
                      ball: clip.tracking.path[i], highlighted: chosen?.metric.angle?.joint,
                      anglePose: clip.anglePose(at:i,hand:shot.hand))
                    .frame(maxWidth: .infinity, maxHeight: 260)
                HStack(spacing: 6) {
                    ForEach(JointAngle.allCases) { site in
                        let item = values.first { $0.metric.angle?.joint == site }
                        let active = chosen?.metric.angle?.joint == site
                        Button { joint = site } label: {
                            VStack(spacing: 5) {
                                Text(site.rawValue).font(.caption.bold())
                                Text(degrees(item?.value)).font(.title2.bold().monospacedDigit())
                            }
                            .lineLimit(1).minimumScaleFactor(0.65)
                            .padding(.vertical, 10).frame(maxWidth: .infinity)
                            .background(active ? Palette.orange.opacity(0.16) : Palette.ink.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(active ? Palette.orange : .clear, lineWidth: 2))
                        }.buttonStyle(.plain).disabled(item == nil)
                            .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                if let chosen, let site = chosen.metric.angle?.joint {
                    let (a,b,c) = site.joints
                    Text([a,b,c].map { $0.rawValue.capitalized }.joined(separator: "  ·  "))
                        .font(.subheadline.bold())
                    if let match = report.rows.first(where: { $0.id == chosen.metric }) {
                        Text("Ref \(match.id.format(match.target)) (n=\(match.count))   ·   Difference \(match.id.format(match.delta, signed: true))")
                            .font(.subheadline.bold()).foregroundStyle(Palette.rust)
                        if match.evidence == .uncertain {
                            Text("Check both clips before interpreting this difference.").font(.caption)
                        }
                    }
                    if chosen.editedJoints == true {
                        Text("Adjusted joints · Excluded from coaching prompts.").font(.caption.bold())
                    }
                    if chosen.assisted == true {
                        Text("Check assisted markers on the timeline before comparing angles.")
                            .font(.caption).foregroundStyle(Palette.rust)
                    } else if chosen.editedJoints != true && chosen.sensitivity == nil {
                        Text("Neighboring frames could not verify this angle.").font(.caption)
                    }
                }
                Text("Tap a joint to see its 2D angle. A straight line is 180°. Check the overlay and adjust misplaced points in the studio.")
                    .font(.caption).foregroundStyle(.secondary)
                if let value = shot.reading(.liftVsDrive) {
                    Divider()
                    Text(value.value == 0 ? "Ball lift and leg drive start in the same frame." :
                            "Ball lift starts \(Int(abs(value.value))) ms \(value.value > 0 ? "after" : "before") leg drive.")
                        .font(.subheadline.bold())
                    if let height = shot.reading(.driveHeight) {
                        Text("Ball center at leg drive: " + height.metric.format(height.value, signed: true) + " relative to hip.")
                            .font(.subheadline)
                        Text("TL is the shoulder-to-hip length. Positive means above the hip.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Leg drive is estimated from the first sustained rise of the hip.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Mark a low point, lift, leg drive, set or release with visible joints to measure angles.")
                    .font(.subheadline)
            }
        }
    }

    private func shortName(_ event: Moment) -> String {
        switch event {
        case .dip: return "Low"
        case .lift: return "Lift"
        case .drive: return "Drive"
        case .set: return "Set"
        default: return event.rawValue
        }
    }
}
