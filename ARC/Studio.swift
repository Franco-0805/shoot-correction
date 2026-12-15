import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

@main
struct ARCApp: App {
    @StateObject private var library = ReferenceLibrary()
    var body: some Scene {
        WindowGroup {
            Studio(library: library).preferredColorScheme(.light)
                #if os(macOS)
                .frame(minWidth: 410, minHeight: 650)
                #endif
        }
    }
}

enum Palette {
    static let paper = Color(red: 0.98, green: 0.97, blue: 0.93)
    static let ink = Color(red: 0.12, green: 0.115, blue: 0.1)
    static let orange = Color(red: 1, green: 0.39, blue: 0.13)
    static let rust = Color(red: 0.68, green: 0.21, blue: 0.04)
}

struct Movie: Transferable, Sendable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { file in
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(file.file.pathExtension)
            try FileManager.default.copyItem(at: file.file, to: url)
            return Movie(url: url)
        }
    }
}

struct Slot: Hashable {
    let type: ShotType
    let view: Viewpoint
    let reference: Bool
}

struct Studio: View {
    @ObservedObject var library: ReferenceLibrary
    @State private var type = ShotType.practice
    @State private var showReport = false
    @State private var showLibrary = false
    @State private var view = Viewpoint.right
    @State private var reference = false
    @State private var clips: [Slot:Clip] = [:]
    @State private var photo: PhotosPickerItem?
    @State private var showFiles = false
    @State private var showPhotos = false
    @State private var progress: Double?
    @State private var work: Task<Void,Never>?
    @State private var error: String?
    @State private var reset = false
    @State private var hand = Hand.right
    @State private var modelHand = Hand.right
    @State private var moment = Moment.lift
    @State private var compare = false
    private var slot: Slot { Slot(type: type, view: view, reference: reference) }
    private var mine: Clip? { clips[Slot(type: type, view: view, reference: false)] }
    private var model: Clip? { clips[Slot(type: type, view: view, reference: true)] }

    var body: some View {
        ZStack {
            Palette.paper.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    header
                    HStack {
                        Picker("Shot", selection: $type) {
                            ForEach(ShotType.allCases) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.menu)
                        Spacer()
                        Button { showLibrary = true } label: {
                            Label("Library", systemImage: "books.vertical")
                                .font(.subheadline.bold()).foregroundStyle(Palette.rust)
                        }
                    }
                    Picker("Camera position", selection: $view) {
                        ForEach(Viewpoint.allCases) { angle in Text(angle.rawValue).tag(angle) }
                    }.pickerStyle(.segmented)
                    Text(view.hint).font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        source("My shot", isReference: false, loaded: mine != nil)
                        source("Reference", isReference: true, loaded: model != nil)
                    }
                    if view != .hands {
                        HStack {
                            Text("Shooting hand").font(.subheadline.weight(.medium))
                            Spacer()
                            Picker("Shooting hand", selection: reference ? $modelHand : $hand) {
                                ForEach(Hand.allCases) { Text($0.rawValue).tag($0) }
                            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 160)
                        }
                    }
                    let key = slot
                    if let clip = clips[key] {
                        if view != .hands && clip.isShot {
                            if !reference {
                                Button { showReport = true } label: {
                                    ActionLabel(title: "View shot report", icon: "chart.bar.xaxis")
                                }
                            }
                            Button { showLibrary = true } label: {
                                Label("Save as reference", systemImage: "plus.circle")
                                    .font(.subheadline.bold()).foregroundStyle(Palette.rust)
                            }
                        }
                        Review(clip: Binding(get: { clips[key] ?? clip }, set: { if clips[key] != nil { clips[key] = $0 } }),
                               hand: reference ? modelHand : hand, angle: view, moment: $moment)
                            .id(slot)
                        if mine?.isShot == true, model?.isShot == true {
                            Button { compare = true } label: {
                                ActionLabel(title: "Compare shots", icon: "rectangle.split.2x1")
                            }
                        } else if mine == nil || model == nil {
                            Button { reference.toggle() } label: {
                                ActionLabel(title: reference ? "Add my shot" : "Add reference", icon: "plus")
                            }
                        }
                        Button(role: .destructive) { clips[slot] = nil } label: {
                            Label("Remove this clip", systemImage: "trash").font(.footnote)
                        }.foregroundStyle(Palette.rust)
                    } else {
                        Intro(reference: reference)
                        #if os(macOS)
                        if clips.isEmpty && !reference { examples }
                        #endif
                        if view != .hands {
                            Text("Keep one player in frame, from a steady hold through landing. An orange ball helps when model detection is uncertain.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Button { showPhotos = true } label: {
                            ActionLabel(title: "Choose from Photos", icon: "photo.on.rectangle")
                        }
                        Button { showFiles = true } label: {
                            Label("Import from Files", systemImage: "folder")
                                .frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                    }
                    Divider()
                    Text("On-device processing · One shot per clip · 0.5–8 s\nClips clear on quit. Saved reference data stays in Library.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(22).frame(maxWidth: 580).frame(maxWidth: .infinity)
            }.disabled(progress != nil)
            if let progress {
                Color.black.opacity(0.35).ignoresSafeArea()
                VStack(spacing: 18) {
                    Text(progress == 0 ? "Opening clip…" : "Reading motion…").font(.headline)
                    ProgressView(value: progress).progressViewStyle(.linear)
                    Button("Cancel") { work?.cancel() }
                }.padding(30).frame(maxWidth: 310).background(Palette.paper, in: RoundedRectangle(cornerRadius: 22))
            }
        }
        .buttonStyle(.plain).foregroundStyle(Palette.ink).tint(Palette.rust)
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie]) { result in
            do { start(url: try result.get()) } catch { self.error = error.localizedDescription }
        }
        .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .videos)
        #if targetEnvironment(simulator) && DEBUG
        .task {
            guard CommandLine.arguments.contains("-ARCThreePointExample"), clips.isEmpty else { return }
            let example = URL.cachesDirectory.appendingPathComponent("ARC-three-a.mp4")
            runExample(example, type: .threePoint)
        }
        #endif
        .onChange(of: hand) { _, newHand in retrack(reference: false, using: newHand) }
        .onChange(of: modelHand) { _, newHand in retrack(reference: true, using: newHand) }
        .onChange(of: photo) { _, item in
            if let item { start(item: item); photo = nil }
        }
        .alert("Couldn’t load clip", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
        .confirmationDialog("Clear all session clips? Saved profiles stay in Library.", isPresented: $reset, titleVisibility: .visible) {
            Button("Clear session", role: .destructive) { clips.removeAll(); reference = false }
        }
        .sheet(isPresented: $showLibrary) {
            let active = view != .hands && clips[slot]?.isShot == true ? clips[slot] : nil
            LibraryScreen(library: library, shot: active.map {
                ShotSummary($0, hand: reference ? modelHand : hand, view: view, type: type)
            })
        }
        .sheet(isPresented: $showReport) {
            if let mine, mine.isShot {
                Dashboard(clip: mine, shot: ShotSummary(mine, hand: hand, view: view, type: type),
                          reference: model.flatMap { $0.isShot ? ShotSummary($0, hand: modelHand, view: view, type: type) : nil },
                          saved: library.profiles)
            }
        }
        .sheet(isPresented: $compare) {
            if let mine, let model, mine.isShot, model.isShot {
                Comparison(mine: mine, model: model, hand: hand, modelHand: modelHand, angle: view, moment: moment)
            }
        }
    }

    #if os(macOS)
    @ViewBuilder private var examples: some View {
        let three = Bundle.main.url(forResource: "three-a", withExtension: "mp4", subdirectory: "Examples")
        if let free = Bundle.main.url(forResource: "court", withExtension: "mp4", subdirectory: "Examples"),
           let jump = Bundle.main.url(forResource: "jump", withExtension: "mp4", subdirectory: "Examples") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Try real footage").font(.headline)
                HStack {
                    Button("Free throw") { runExample(free, type: .freeThrow) }
                    Button("Jump shot") { runExample(jump, type: .catchShoot) }
                    if let three {
                        Button("Three-pointer") { runExample(three, type: .threePoint) }
                    }
                }.buttonStyle(.bordered)
                Text("Front view · Right hand · Analyzed on this Mac")
                    .font(.caption)
                Text("[TonyTheTiger](https://commons.wikimedia.org/wiki/File:20240301_Jackson_McAndrew_free_throw_video_01.webm) · [Erčulj & Štrumbelj, S1](https://doi.org/10.1371/journal.pone.0128885.s001) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Muted, reframed and converted to 30 fps.")
                    .font(.caption)
                if three != nil {
                    Text("Three-pointer · [Benoît Prieur](https://commons.wikimedia.org/wiki/File:%C3%89chauffement_ASVEL_-_2018-04-28.webm) · CC0")
                        .font(.caption)
                }
            }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
        }
    }
    #endif

    #if os(macOS) || (targetEnvironment(simulator) && DEBUG)
    private func runExample(_ url: URL, type: ShotType) {
        self.type = type
        view = .front
        hand = .right
        start(url: url, target: Slot(type: type, view: .front, reference: false))
    }
    #endif

    private var header: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                HStack(spacing: 0) {
                    Text("ARC").italic().tracking(-2)
                    Text(".").foregroundStyle(Palette.orange)
                }.font(.system(size: 31, weight: .black))
                Spacer()
                if !clips.isEmpty {
                    Button("Clear all") { reset = true }.font(.footnote)
                }
            }
            Text("Shot studio").font(.system(size: 39, weight: .bold)).tracking(-1.6)
        }
    }

    private func source(_ name: String, isReference: Bool, loaded: Bool) -> some View {
        let selected = reference == isReference
        return Button { reference = isReference } label: {
            HStack {
                Text(name).font(.subheadline.bold())
                Image(systemName: loaded ? "checkmark.circle.fill" : "plus.circle")
                    .foregroundStyle(selected ? Palette.orange : Palette.rust)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .foregroundStyle(selected ? Palette.paper : Palette.ink)
            .background(selected ? Palette.ink : Palette.ink.opacity(0.06), in: Capsule())
        }
    }

    private func retrack(reference: Bool, using hand: Hand) {
        for key in Array(clips.keys) where key.reference == reference && key.view != .hands {
            clips[key]?.track(hand: hand)
        }
    }

    @MainActor private func start(url: URL? = nil, item: PhotosPickerItem? = nil, target: Slot? = nil) {
        guard progress == nil else { return }
        let destination = target ?? slot
        progress = 0
        work = Task {
            defer { progress = nil; work = nil }
            do {
                let copy = try await item?.loadTransferable(type: Movie.self)
                defer { if let copy { try? FileManager.default.removeItem(at: copy.url) } }
                try Task.checkCancellation()
                guard let src = url ?? copy?.url else { throw ImportFailure.invalid }
                let scoped = src.startAccessingSecurityScopedResource()
                defer { if scoped { src.stopAccessingSecurityScopedResource() } }
                let clip = try await Video.analyze(src, view: destination.view, hand: destination.reference ? modelHand : hand) { fraction in
                    await MainActor.run { progress = fraction }
                }
                try Task.checkCancellation()
                clips[destination] = clip
                moment = clip.marks[.lift] != nil ? .lift : (clip.marks[.release] != nil ? .release : .lift)
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}

struct ActionLabel: View {
    let title: String
    let icon: String
    var body: some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            Image(systemName: icon)
        }.padding(18).foregroundStyle(Palette.ink).background(Palette.orange, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct Intro: View {
    let reference: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(reference ? "REFERENCE  /  02" : "YOUR CLIP  /  01")
                .font(.caption.monospaced().bold()).tracking(1.2).foregroundStyle(Palette.orange)
            Text(reference ? "Find your rhythm." : "One shot at a time.")
                .font(.title2.bold()).tracking(-0.5)
            Canvas { context, size in
                let w = size.width, h = size.height
                var arc = Path()
                arc.move(to: CGPoint(x: 0, y: h))
                arc.addQuadCurve(to: CGPoint(x: w*0.87, y: h*0.7), control: CGPoint(x: w*0.48, y: -h*0.49))
                context.stroke(arc, with: .color(Palette.orange), style: StrokeStyle(lineWidth: 2, dash: [6,5]))
                var rim = Path()
                rim.addRect(CGRect(x: w*0.75, y: h*0.7, width: w*0.23, height: 4))
                context.fill(rim, with: .color(Palette.orange))
                context.draw(Image(systemName: "basketball.fill"), in: CGRect(x: w*0.47-23, y: h*0.18-15, width: 46, height: 46))
            }.frame(height: 108).foregroundStyle(Palette.orange)
        }.padding(20).foregroundStyle(Palette.paper).background(Palette.ink, in: RoundedRectangle(cornerRadius: 22))
    }
}

#if os(iOS) && DEBUG
#Preview("Shot studio") {
    Studio(library: ReferenceLibrary(file: URL.temporaryDirectory.appendingPathComponent("ARC-preview.json")))
        .preferredColorScheme(.light)
}
#endif
