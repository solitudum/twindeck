import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DeckCard: View {
    @ObservedObject var studio: StudioModel
    let deck: Deck
    let compact: Bool
    let openMusic: () -> Void
    @State private var metadataOpen = false
    @State private var errorOpen = false
    @State private var dropHighlighted = false

    private var track: Track? { studio.arrangement.track(deck) }
    private var lane: Lane { studio.arrangement[deck] }

    var body: some View {
        VStack(spacing: 0) {
            header
            source
            Rectangle().fill(Ink.border).frame(height: 1)
            controls
            Rectangle().fill(Ink.border).frame(height: 1)
            utilities
        }
        .background(Ink.panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(dropHighlighted ? Ink.silver : Ink.border)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            if url.isFileURL, UTType(filenameExtension: url.pathExtension)?.conforms(to: .audio) == true {
                studio.importFile(url, deck: deck, stemOnly: false)
                return true
            }
            if let song = try? MusicLink(url.absoluteString) {
                studio.importSong(song, deck: deck)
                return true
            }
            return false
        } isTargeted: { dropHighlighted = $0 }
    }

    private var header: some View {
        HStack(spacing: 9) {
            DeckLetter(deck: deck)
            Legend(deck == .a ? "Vocal deck" : "Instrumental deck", color: Ink.quiet)
            Spacer()
            Button { studio.openAudio(deck, stemOnly: false) } label: {
                Label("Load song", systemImage: "folder")
            }
            .buttonStyle(StudioButton(compact: true))
            .accessibilityLabel("Load song on Deck \(deck.rawValue)")
            Button(action: openMusic) { Label("Search", systemImage: "magnifyingglass") }
                .buttonStyle(StudioButton(compact: true))
                .accessibilityLabel("Search music for Deck \(deck.rawValue)")
            Menu {
                Button("Paste YouTube Link", systemImage: "clipboard", action: pasteLink)
                Button("Load Prepared \(deck.stem) Stem…", systemImage: deck.symbol) { studio.openAudio(deck, stemOnly: true) }
                if track != nil {
                    Button("Clear Deck", role: .destructive) { studio.clear(deck) }
                }
            } label: { Image(systemName: "ellipsis").frame(width: 15, height: 22) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("More Deck \(deck.rawValue) options")
        }
        .padding(.horizontal, 16).padding(.top, compact ? 7 : 13)
    }

    private func pasteLink() {
        guard let text = NSPasteboard.general.string(forType: .string), let song = try? MusicLink(text) else {
            studio.notice = "Copy a YouTube Music or YouTube track link first."
            return
        }
        studio.importSong(song, deck: deck)
    }

    @ViewBuilder private var source: some View {
        if let track {
            HStack(spacing: 15) {
                SourcePrint(deck: deck, waveform: track.analysis.waveform)
                    .frame(width: compact ? 50 : 78, height: compact ? 50 : 78)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title).font(.system(size: compact ? 21 : 29, weight: .medium))
                        .tracking(-1.2).lineLimit(1).truncationMode(.tail).help(track.title)
                    if let artist = track.artist, !artist.isEmpty {
                        Text(artist).font(.system(size: 12)).foregroundStyle(Ink.quiet).lineLimit(1)
                    }
                    HStack(spacing: 9) {
                        WaveTrace(values: track.waveform(original: lane.original), tint: Ink.faint)
                            .frame(height: compact ? 10 : 19)
                        Text(timeLabel(track.analysis.duration)).font(Ink.mono(10)).foregroundStyle(Ink.faint)
                    }
                    .padding(.top, compact ? 0 : 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 17).frame(height: compact ? 68 : 112)
        } else {
            Button { studio.openAudio(deck, stemOnly: false) } label: {
                HStack(spacing: 13) {
                    Image(systemName: "waveform.badge.plus").font(.system(size: 28, weight: .light))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(studio.loadingDemo ? "Loading demo…" : "Load a source").font(.system(size: 20, weight: .medium))
                        Text("Drop audio here or choose a file").font(.system(size: 12)).foregroundStyle(Ink.faint)
                    }
                    Spacer()
                }
                .padding(compact ? 7 : 14)
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Ink.edge, style: StrokeStyle(dash: [3, 4])) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 17).frame(height: compact ? 68 : 112)
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            RotaryControl(parameter: .level, value: lane.gain, deck: deck, compact: compact,
                          audition: { studio.auditionLevel($0, on: deck) }) { studio.setLevel($0, on: deck) }
            groove
            RotaryControl(parameter: .speed, value: lane.rate, deck: deck, compact: compact, sourceBPM: track?.analysis.bpm,
                          audition: { studio.auditionTransform(rate: $0, pitch: lane.pitch, on: deck) }) { studio.setRate($0, on: deck) }
            groove
            RotaryControl(parameter: .pitch, value: lane.pitch, deck: deck, compact: compact, sourceKey: track?.analysis.key,
                          audition: { studio.auditionTransform(rate: lane.rate, pitch: $0, on: deck) }) { studio.setPitch($0, on: deck) }
        }
        .padding(.horizontal, 8).padding(.vertical, compact ? 5 : 12)
        .background(Ink.gray(14))
        .disabled(track == nil).opacity(track == nil ? 0.42 : 1)
    }

    private var groove: some View { Rectangle().fill(Ink.border).frame(width: 1, height: 38) }

    @ViewBuilder private var utilities: some View {
        HStack(spacing: 6) {
            if let track {
                Button { metadataOpen.toggle() } label: {
                    HStack(spacing: 4) {
                        Text("Source").foregroundStyle(Ink.faint)
                        Text(track.analysis.bpm.map { String(format: "%g", $0) } ?? "—")
                        Text("·")
                        Text(track.analysis.key?.shortLabel ?? "—")
                        Image(systemName: "pencil").font(.system(size: 9))
                    }
                    .font(Ink.mono(10)).foregroundStyle(Ink.quiet)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit Deck \(deck.rawValue) analysis")
                .help("Edit the original tempo and key")
                .popover(isPresented: $metadataOpen, arrowEdge: .bottom) {
                    MetadataEditor(studio: studio, deck: deck, track: track)
                }
                Spacer(minLength: 2)
                if track.stem == nil {
                    if studio.operations[deck] == nil {
                        Button("Isolate \(deck.stem.lowercased())") { studio.splitStem(deck) }
                            .buttonStyle(StudioButton(compact: true))
                    } else {
                        Text("Full song").font(.system(size: 11)).foregroundStyle(Ink.quiet)
                    }
                } else if track.stem == track.original {
                    Text("Prepared stem").font(.system(size: 11)).foregroundStyle(Ink.quiet)
                } else {
                    Picker("Audio source", selection: Binding(get: { lane.original }, set: { original in
                        if lane.original != original { studio.toggleSource(deck) }
                    })) {
                        Text("Full song").tag(true)
                        Text(deck.stem).tag(false)
                    }
                    .labelsHidden().pickerStyle(.segmented).controlSize(.small).fixedSize()
                    .accessibilityLabel("Deck \(deck.rawValue) audio source")
                }
                Button("Solo") { studio.toggleSolo(deck) }
                .buttonStyle(StudioButton(prominent: studio.soloDeck == deck, compact: true))
                .accessibilityLabel("Solo Deck \(deck.rawValue)")
                .accessibilityValue(studio.soloDeck == deck ? "On" : "Off")
                .help(studio.soloDeck == deck ? "Turn off solo" : "Listen to Deck \(deck.rawValue) alone")
                Button { studio.toggleMute(deck) } label: {
                    Image(systemName: lane.muted ? "speaker.slash.fill" : "speaker.wave.2").frame(width: 14)
                }
                .buttonStyle(StudioButton(active: lane.muted, compact: true))
                .accessibilityLabel("\(lane.muted ? "Unmute" : "Mute") Deck \(deck.rawValue)")
                .help("\(lane.muted ? "Unmute" : "Mute") Deck \(deck.rawValue)")
            } else {
                Legend("No source")
                Spacer()
                Button("Load prepared stem…") { studio.openAudio(deck, stemOnly: true) }
                    .buttonStyle(StudioButton(compact: true))
            }
        }
        .padding(.horizontal, 14).frame(height: compact ? 35 : 45)

        if let status = studio.operations[deck] {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(status).font(.system(size: 11)).foregroundStyle(Ink.quiet).lineLimit(1)
                Spacer()
                Button("Cancel") { studio.cancelSource(deck) }.buttonStyle(StudioButton(compact: true))
            }
            .padding(.horizontal, 14).padding(.bottom, 9)
        } else if let error = studio.deckErrors[deck] {
            HStack(spacing: 7) {
                Button { errorOpen = true } label: {
                    Label(error.title, systemImage: "exclamationmark.circle")
                        .font(.system(size: 11)).foregroundStyle(Ink.quiet)
                }
                .buttonStyle(.plain).help(error.detail)
                .popover(isPresented: $errorOpen) {
                    Text(error.detail).font(.system(size: 12)).padding(14).frame(width: 320)
                        .textSelection(.enabled).background(Ink.panel)
                }
                Spacer()
                Button("Retry") { studio.retrySource(deck) }.buttonStyle(StudioButton(compact: true))
                Button { studio.cancelSource(deck) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("Dismiss error")
            }
            .padding(.horizontal, 14).padding(.bottom, 9)
        }
    }

}

// A sleeve is printed from the loaded source's peaks, so imported tracks get their own artwork.
private struct SourcePrint: View {
    let deck: Deck
    let waveform: [Float]

    var body: some View {
        Canvas { ctx, size in
            let side = size.width
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Ink.gray(20)))
            let lines = deck == .a ? 29 : 20
            for row in 0..<lines {
                let t = Double(row) / Double(lines - 1)
                var ridge = Path()
                for i in 0...75 {
                    let u = Double(i) / 75
                    let index = Int((0.68 * u + 0.32 * t) * Double(max(0, waveform.count - 1)))
                    let peak = waveform.isEmpty ? 0 : Double(waveform[index])
                    let point: CGPoint
                    if deck == .a {
                        let crest = exp(-pow((u - 0.52 - 0.12 * sin(t * 5)) * 3.9, 2))
                        let lift = crest * (0.24 + 0.20 * peak) * (0.55 + 0.45 * sin(t * 2.7))
                        point = CGPoint(x: side * (0.04 + 0.92 * u), y: side * (0.33 + 0.62 * t - lift))
                    } else {
                        let angle = u * .pi * 2
                        let radius = 0.075 + 0.36 * t + 0.018 * peak * sin(angle * 3)
                        let x = radius * cos(angle), y = radius * sin(angle) * 0.72
                        point = CGPoint(x: side * (0.43 + x * 0.78 - y * 0.63 + t * 0.1),
                                        y: side * (0.39 + x * 0.63 + y * 0.78 + t * 0.2))
                    }
                    if i == 0 { ridge.move(to: point) } else { ridge.addLine(to: point) }
                }
                ctx.stroke(ridge, with: .color(Ink.gray(185 - Int(65 * t))), lineWidth: 0.7)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(Ink.edge.opacity(0.7)) }
        .accessibilityHidden(true)
    }
}

private struct MetadataEditor: View {
    @ObservedObject var studio: StudioModel
    let deck: Deck
    let track: Track
    @Environment(\.dismiss) private var dismiss
    @State private var bpm = ""
    @State private var key: MusicalKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                DeckLetter(deck: deck)
                Text("Track analysis").font(.system(size: 18, weight: .semibold)).tracking(-0.5)
            }
            VStack(alignment: .leading, spacing: 7) {
                Legend("Source tempo")
                TextField("Unknown BPM", text: $bpm).textFieldStyle(.plain)
                    .font(Ink.mono(14)).padding(9)
                    .background(Ink.inset, in: RoundedRectangle(cornerRadius: 5))
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Ink.edge).allowsHitTesting(false) }
                    .accessibilityLabel("BPM")
            }
            Picker("Key", selection: $key) {
                Text("Unknown").tag(MusicalKey?.none)
                ForEach(MusicalKey.all, id: \.self) { key in Text(key.label).tag(Optional(key)) }
            }
            HStack {
                Spacer()
                Button("Apply") {
                    studio.updateAnalysis(bpm: parsedBPM, key: key, on: deck)
                    dismiss()
                }
                .buttonStyle(StudioButton(prominent: true)).disabled(!validBPM)
            }
        }
        .padding(18).frame(width: 258)
        .background(Ink.panel).foregroundStyle(Ink.paper).tint(Ink.silver)
        .onAppear {
            bpm = track.analysis.bpm.map { String(format: "%g", $0) } ?? ""
            key = track.analysis.key
        }
    }

    private var parsedBPM: Double? { Double(bpm.replacingOccurrences(of: ",", with: ".")) }
    private var validBPM: Bool { bpm.isEmpty || parsedBPM.map { (30...300).contains($0) } == true }
}
