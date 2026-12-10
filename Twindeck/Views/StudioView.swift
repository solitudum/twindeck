import SwiftUI

struct StudioView: View {
    @ObservedObject var studio: StudioModel
    @State private var searchDeck: Deck?
    @State private var started = false
    @State private var matchDetails = false

    var body: some View {
        VStack(spacing: 0) {
            masthead
            rule
            GeometryReader { area in
                let compact = area.size.height < 560
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(Deck.allCases) { deck in
                                DeckCard(studio: studio, deck: deck, compact: compact) { searchDeck = deck }
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        matchBus.frame(height: compact ? 44 : 60)
                        ArrangementView(studio: studio)
                            .frame(minHeight: compact ? 218 : 248, maxHeight: .infinity)
                    }
                    .padding(.horizontal, 22).padding(.top, compact ? 8 : 18).padding(.bottom, compact ? 8 : 16)
                    .frame(minHeight: area.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            rule
            transport
        }
        .frame(minWidth: 920, minHeight: 600)
        .background(Ink.background.ignoresSafeArea())
        .foregroundStyle(Ink.paper).tint(Ink.silver)
        .ignoresSafeArea(.container, edges: .top)
        .task(id: studio.playing) {
            while studio.playing && !Task.isCancelled {
                studio.updateClock()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
        .onAppear {
            guard !started else { return }
            started = true
            studio.loadDemo(registerUndo: false)
        }
        .sheet(item: $searchDeck) { deck in MusicSearch(studio: studio, deck: deck) }
    }

    private var rule: some View { Rectangle().fill(Ink.border).frame(height: 1) }

    private var masthead: some View {
        HStack(spacing: 15) {
            Wordmark()
            Rectangle().fill(Ink.edge).frame(width: 1, height: 20)
            Menu {
                Button("Load Demo Session") { studio.loadDemo() }.disabled(studio.loadingDemo)
            } label: {
                HStack(spacing: 7) {
                    Text(studio.loadingDemo ? "Loading demo…" : studio.demo ? "Demo session" : "Mix session")
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .font(.system(size: 12)).foregroundStyle(Ink.quiet)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            Spacer()
            Button { studio.newMix() } label: { Label("New mix", systemImage: "plus") }
                .buttonStyle(StudioButton())
                .disabled(!studio.hasSession)
                .help("Start with two empty decks. Undo restores this mix.")
            Button { studio.export() } label: {
                Label(studio.exporting ? "Rendering…" : "Export WAV", systemImage: "arrow.up.right")
            }
            .buttonStyle(StudioButton(prominent: true))
            .disabled(studio.duration <= 0 || studio.exporting)
        }
        .padding(.leading, 88).padding(.trailing, 22)
        .frame(height: 58)
        .background(Ink.inset)
    }

    private var matchBus: some View {
        HStack(spacing: 10) {
            patchLine
            VStack(alignment: .leading, spacing: 3) {
                Text("Vocals → backing").font(.system(size: 12, weight: .semibold))
                Text(matchTarget).font(Ink.mono(10)).foregroundStyle(Ink.quiet)
            }
            Button { studio.matchDecks() } label: {
                Label(studio.decksMatched ? "Decks matched" : "Match decks",
                      systemImage: studio.decksMatched ? "checkmark" : "link")
            }
            .buttonStyle(StudioButton(prominent: true))
            .disabled(!studio.canMatchTempo && !studio.canMatchKey && !studio.canAlignBeats)
            .help("Match vocal tempo, key, and beat placement to the backing track in one step")
            Button { matchDetails.toggle() } label: { Label("Details", systemImage: "slider.horizontal.3") }
                .buttonStyle(StudioButton(compact: true))
                .popover(isPresented: $matchDetails, arrowEdge: .bottom) { matchInspector }
            patchLine.rotationEffect(.degrees(180))
        }
    }

    private var matchTarget: String {
        guard studio.arrangement.track(.a) != nil, studio.arrangement.track(.b) != nil else {
            return "Load both songs to match"
        }
        let bpm = studio.tempo(.b).map { String(format: "%.1f BPM", $0) }
        let key = studio.key(.b)?.label
        let values = [bpm, key].compactMap { $0 }
        return values.isEmpty ? "Set source tempo or key" : values.joined(separator: " · ")
    }

    private var matchInspector: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Match vocals to backing").font(.system(size: 17, weight: .semibold))
            matchRow("Tempo", value: studio.tempo(.a).map { String(format: "%.1f BPM", $0) } ?? "Unknown",
                     ready: studio.canMatchTempo, matched: studio.tempoMatched, action: studio.matchTempo)
            matchRow("Key", value: studio.key(.a)?.label ?? "Unknown", ready: studio.canMatchKey,
                     matched: studio.keyMatched, action: studio.matchKey)
            matchRow("Beats", value: studio.beatsAligned ? "Aligned" : "Beat phase", ready: studio.canAlignBeats,
                     matched: studio.beatsAligned, action: studio.alignBeats)
            Text("Edit the source BPM or key on a deck if the analysis sounds off.")
                .font(.system(size: 11)).foregroundStyle(Ink.faint).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(width: 290).background(Ink.panel).foregroundStyle(Ink.paper)
    }

    private func matchRow(_ title: String, value: String, ready: Bool, matched: Bool,
                          action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.system(size: 12, weight: .semibold))
            Text(value).font(Ink.mono(10)).foregroundStyle(Ink.quiet)
            Spacer()
            Button(matched ? "Matched" : "Match", action: action)
                .buttonStyle(StudioButton(active: matched, compact: true)).disabled(!ready || matched)
        }
    }

    private var patchLine: some View {
        HStack(spacing: 0) {
            Circle().strokeBorder(Ink.edge, lineWidth: 1).frame(width: 5, height: 5)
            Rectangle().fill(Ink.border).frame(height: 1)
        }
        .accessibilityHidden(true)
    }

    private var transport: some View {
        HStack(spacing: 18) {
            HStack(spacing: 6) {
                Button { studio.seek(0) } label: { Image(systemName: "backward.end.fill") }
                    .buttonStyle(StudioButton())
                    .accessibilityLabel("Return to Start").help("Return to start")
                Button { studio.togglePlayback() } label: {
                    Image(systemName: studio.playing ? "pause.fill" : "play.fill")
                    .frame(width: 26)
                }
                .buttonStyle(StudioButton(prominent: true))
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityLabel(studio.playing ? "Pause" : "Play")
                .help("Play or pause (Space)")
                Button {
                    studio.pause()
                    studio.seek(0)
                } label: { Image(systemName: "stop.fill") }
                .buttonStyle(StudioButton())
                .accessibilityLabel("Stop").help("Stop")
            }
            .disabled(studio.duration <= 0)
            Rectangle().fill(Ink.border).frame(width: 1, height: 30)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(timeLabel(studio.playhead, fractional: true))
                    .font(Ink.mono(26, .regular)).tracking(-1.8)
                Text("/ " + timeLabel(studio.duration)).font(Ink.mono(11)).foregroundStyle(Ink.faint)
            }
            .monospacedDigit().fixedSize()
            Spacer(minLength: 4)
            if let notice = studio.notice {
                Button { studio.notice = nil } label: {
                    HStack(spacing: 7) {
                        Text(notice).lineLimit(2)
                        Image(systemName: "xmark.circle")
                    }
                    .font(.system(size: 11)).foregroundStyle(Ink.quiet)
                }
                .buttonStyle(.plain).help(notice)
            } else {
                VStack(alignment: .trailing, spacing: 4) {
                    Legend("Stereo output")
                    Text("44.1 kHz  /  24-bit").font(Ink.mono(11)).foregroundStyle(Ink.quiet)
                }
            }
        }
        .padding(.horizontal, 22).frame(height: 64)
        .background(Ink.panel)
    }
}
