import AppKit
import AVFoundation
import Combine
import UniformTypeIdentifiers

@MainActor
final class StudioModel: ObservableObject {
    struct Selection: Equatable {
        var deck: Deck
        var clip: UUID
    }

    @Published private(set) var arrangement = Arrangement()
    @Published var selection: Selection?
    @Published private(set) var playhead = 0.0
    @Published private(set) var loopRange: Range<Double>?
    @Published var snap = true
    @Published private(set) var playing = false
    @Published private(set) var soloDeck: Deck?
    @Published private(set) var exporting = false
    @Published private(set) var loadingDemo = false
    @Published private(set) var operations: [Deck: String] = [:]
    struct SourceFailure {
        let title: String
        let detail: String
    }
    @Published private(set) var deckErrors: [Deck: SourceFailure] = [:]
    private var retries: [Deck: () -> Void] = [:]
    @Published var notice: String?
    @Published private(set) var canUndo = false

    @Published private(set) var canRedo = false
    private var undoStack: [Arrangement] = []
    private var redoStack: [Arrangement] = []
    private let preparer = MixPreparer()
    private var graph: MixGraph?
    private var demoTask: Task<Void, Never>?
    private var sourceTasks: [Deck: Task<Void, Never>] = [:]
    private var sourceTokens: [Deck: UUID] = [:]

    var duration: Double { arrangement.duration }
    var demo: Bool { Deck.allCases.allSatisfy { arrangement.track($0)?.isDemo == true } }
    var selectedClip: Clip? {
        guard let selection else { return nil }
        return arrangement[selection.deck].clips.first { $0.id == selection.clip }
    }

    var canSplit: Bool {
        guard let selection, let clip = selectedClip else { return false }
        return playhead > clip.start + Lane.minimumClip
            && playhead < clip.end(at: arrangement[selection.deck].rate) - Lane.minimumClip
    }

    var canLoopSelection: Bool { loopRange != nil || selectedLoopRange != nil }

    private var selectedLoopRange: Range<Double>? {
        guard let deck = selection?.deck, let clip = selectedClip else { return nil }
        let end = clip.end(at: arrangement[deck].rate)
        guard clip.duration(at: arrangement[deck].rate) >= Lane.minimumClip, end > clip.start else { return nil }
        return clip.start..<end
    }

    var canMatchTempo: Bool { matchedRate != nil }
    var canMatchKey: Bool { Deck.allCases.allSatisfy { arrangement.track($0)?.analysis.key != nil } }
    var tempoMatched: Bool { matchedRate.map { abs(arrangement.a.rate - $0) < 0.002 } ?? false }
    var keyMatched: Bool { matchedPitch.map { abs(arrangement.a.pitch - $0) < 0.01 } ?? false }

    var grid: (beat: Double, phase: Double)? {
        for deck in [Deck.b, Deck.a] {
            if let bpm = arrangement.track(deck)?.analysis.bpm {
                let lane = arrangement[deck]
                return (60 / (bpm * lane.rate), beatOrigin(deck) ?? 0)
            }
        }
        return nil
    }

    func openAudio(_ deck: Deck, stemOnly: Bool) {
        let panel = NSOpenPanel()
        panel.title = stemOnly ? "Load \(deck.stem)" : "Load Song"
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in self?.importFile(url, deck: deck, stemOnly: stemOnly) }
        }
    }

    func importFile(_ url: URL, deck: Deck, stemOnly: Bool) {
        beginImport(.local(url), deck: deck, stemOnly: stemOnly)
    }

    func importSong(_ song: MusicLink, deck: Deck) {
        beginImport(.song(song), deck: deck, stemOnly: false)
    }

    private func beginImport(_ input: SourceLibrary.Input, deck: Deck, stemOnly: Bool) {
        stopDemoLoad()
        cancelSource(deck)
        if case .song = input {
            operations[deck] = "Loading song…"
        } else {
            operations[deck] = "Analyzing audio…"
        }
        let token = UUID()
        sourceTokens[deck] = token
        sourceTasks[deck] = Task { [weak self] in
            guard let self else { return }
            defer { self.finishSource(deck, token: token) }
            var isolating = false
            do {
                let source = try await SourceLibrary.load(input)
                try Task.checkCancellation()
                let title: String
                let artist: String?
                switch input {
                case .local(let url):
                    title = url.deletingPathExtension().lastPathComponent
                    artist = nil
                case .song(let song):
                    title = song.title ?? source.title
                    artist = song.artist
                }
                self.checkpoint()
                let track = Track(title: title, artist: artist, originalAudio: source.audio,
                                  stemAudio: stemOnly ? source.audio : nil, libraryKey: source.key,
                                  analysis: source.analysis)
                self.arrangement.load(track, into: deck)
                self.loopRange = nil
                if self.soloDeck == deck { self.setSolo(nil) }
                self.selection = nil
                self.refreshLane(deck)

                if !stemOnly {
                    isolating = true
                    try await self.separate(track, deck: deck)
                }
            } catch is CancellationError {
            } catch {
                guard self.sourceTokens[deck] == token else { return }
                self.deckErrors[deck] = SourceFailure(title: isolating ? "Isolation failed · full song ready" : "Couldn’t load song",
                                                      detail: error.localizedDescription)
                self.retries[deck] = { [weak self] in
                    if isolating { self?.splitStem(deck) }
                    else { self?.beginImport(input, deck: deck, stemOnly: stemOnly) }
                }
            }
        }
    }

    func splitStem(_ deck: Deck) {
        guard let track = arrangement.track(deck), operations[deck] == nil else { return }
        let token = UUID()
        sourceTokens[deck] = token
        deckErrors[deck] = nil
        operations[deck] = "Isolating \(deck.stem.lowercased())…"
        sourceTasks[deck] = Task { [weak self] in
            guard let self else { return }
            defer { self.finishSource(deck, token: token) }
            do {
                try await self.separate(track, deck: deck)
            } catch is CancellationError {
            } catch {
                guard self.sourceTokens[deck] == token else { return }
                self.deckErrors[deck] = SourceFailure(title: "Isolation failed · full song ready", detail: error.localizedDescription)
                self.retries[deck] = { [weak self] in self?.splitStem(deck) }
            }
        }
    }

    private func separate(_ track: Track, deck: Deck) async throws {
        operations[deck] = "Isolating \(deck.stem.lowercased())…"
        let stem = try await SourceLibrary.isolate(track.originalAudio, key: track.libraryKey, deck: deck)
        try Task.checkCancellation()
        guard arrangement[deck].primary == track.id else { return }

        arrangement.sources[track.id]?.stemAudio = stem.audio
        arrangement.sources[track.id]?.stemWaveform = stem.waveform
        arrangement[deck].original = false
        for index in undoStack.indices {
            undoStack[index].sources[track.id]?.stemAudio = stem.audio
            undoStack[index].sources[track.id]?.stemWaveform = stem.waveform
        }
        for index in redoStack.indices {
            redoStack[index].sources[track.id]?.stemAudio = stem.audio
            redoStack[index].sources[track.id]?.stemWaveform = stem.waveform
        }
        refreshLane(deck)
    }

    func retrySource(_ deck: Deck) { retries.removeValue(forKey: deck)?() }

    func cancelSource(_ deck: Deck) {
        retries[deck] = nil
        sourceTasks[deck]?.cancel()
        sourceTasks[deck] = nil
        sourceTokens[deck] = nil
        operations[deck] = nil
        deckErrors[deck] = nil
    }

    private func finishSource(_ deck: Deck, token: UUID) {
        guard sourceTokens[deck] == token else { return }
        sourceTasks[deck] = nil
        sourceTokens[deck] = nil
        operations[deck] = nil
    }

    var hasSession: Bool {
        loadingDemo || !operations.isEmpty || !deckErrors.isEmpty || Deck.allCases.contains { arrangement.track($0) != nil }
    }

    func loadDemo(registerUndo: Bool = true) {
        guard !loadingDemo else { return }
        Deck.allCases.forEach { cancelSource($0) }
        loadingDemo = true
        demoTask = Task { [weak self] in
            guard let self else { return }
            do {
                let tracks = try await studioWork { try HouseDemo.tracks(in: AudioFiles.scratch()) }
                try Task.checkCancellation()
                self.pause()
                self.setSolo(nil)
                if registerUndo { self.checkpoint() }
                self.arrangement = Arrangement()
                self.loopRange = nil
                self.notice = nil
                for deck in Deck.allCases {
                    if let track = tracks[deck] { self.arrangement.load(track, into: deck) }
                }
                if let rate = self.matchedRate { self.arrangement[.a].changeRate(to: rate) }
                self.arrangement[.a].pitch = self.matchedPitch ?? 0
                self.selection = nil
                self.playhead = 0
                self.loadingDemo = false
            } catch is CancellationError {
            } catch {
                self.loadingDemo = false
                self.notice = error.localizedDescription
            }
        }
    }

    private func stopDemoLoad() {
        demoTask?.cancel()
        demoTask = nil
        loadingDemo = false
    }

    func newMix() {
        stopDemoLoad()
        Deck.allCases.forEach { cancelSource($0) }
        pause()
        setSolo(nil)
        checkpoint()
        arrangement = Arrangement()
        loopRange = nil
        selection = nil
        playhead = 0
        notice = nil
    }

    func clear(_ deck: Deck) {
        stopDemoLoad()
        cancelSource(deck)
        checkpoint()
        arrangement.clear(deck)
        if soloDeck == deck { setSolo(nil) }
        if selection?.deck == deck { selection = nil }
        refreshLane(deck)
    }

    func toggleSource(_ deck: Deck) {
        guard arrangement.track(deck)?.stem != nil else { return }
        checkpoint()
        arrangement[deck].original.toggle()
        refreshLane(deck)
    }

    func updateAnalysis(bpm: Double?, key: MusicalKey?, on deck: Deck) {
        guard let id = arrangement[deck].primary, let analysis = arrangement.sources[id]?.analysis,
              bpm != analysis.bpm || key != analysis.key else { return }
        checkpoint()
        arrangement.sources[id]?.analysis.bpm = bpm
        arrangement.sources[id]?.analysis.key = key
    }

    func setLevel(_ value: Double, on deck: Deck) {
        let level = min(1, max(0, value))
        guard level != arrangement[deck].gain else { return }
        checkpoint()
        arrangement[deck].gain = level
        graph?.setLevel(arrangement[deck], on: deck)
    }

    func toggleMute(_ deck: Deck) {
        checkpoint()
        arrangement[deck].muted.toggle()
        graph?.setLevel(arrangement[deck], on: deck)
    }

    func isSilenced(_ deck: Deck) -> Bool {
        arrangement[deck].muted || (soloDeck != nil && soloDeck != deck)
    }

    func toggleSolo(_ deck: Deck) {
        guard arrangement.track(deck) != nil else { return }
        setSolo(soloDeck == deck ? nil : deck)
    }

    private func setSolo(_ deck: Deck?) {
        guard soloDeck != deck else { return }
        soloDeck = deck
        graph?.setSolo(deck)
    }

    func setRate(_ value: Double, on deck: Deck) {
        let rate = min(2, max(0.5, (value * 1_000).rounded() / 1_000))
        guard abs(rate - arrangement[deck].rate) > 0.0001 else { return }
        checkpoint()
        arrangement[deck].changeRate(to: rate)
        refreshLane(deck)
    }

    func setPitch(_ value: Double, on deck: Deck) {
        let pitch = min(12, max(-12, value.rounded()))
        guard pitch != arrangement[deck].pitch else { return }
        checkpoint()
        arrangement[deck].pitch = pitch
        graph?.setTransform(rate: arrangement[deck].rate, pitch: pitch, on: deck)
    }

    func auditionLevel(_ value: Double, on deck: Deck) {
        var lane = arrangement[deck]
        lane.gain = value
        graph?.setLevel(lane, on: deck)
    }

    func auditionTransform(rate: Double, pitch: Double, on deck: Deck) {
        graph?.setTransform(rate: rate, pitch: pitch, on: deck)
    }

    func tempo(_ deck: Deck) -> Double? {
        arrangement.track(deck)?.analysis.bpm.map { $0 * arrangement[deck].rate }
    }

    func key(_ deck: Deck) -> MusicalKey? {
        guard let original = arrangement.track(deck)?.analysis.key else { return nil }
        return MusicalKey(tonic: (original.tonic + Int(arrangement[deck].pitch) + 12) % 12, minor: original.minor)
    }

    private var matchedRate: Double? {
        guard let a = arrangement.track(.a)?.analysis.bpm, let b = arrangement.track(.b)?.analysis.bpm else { return nil }
        let target = b * arrangement.b.rate
        let candidates = [target / a, target / (2 * a), target / (0.5 * a)]
        return candidates.filter { (0.5...2).contains($0) }.min { abs(log2($0)) < abs(log2($1)) }
    }

    private var matchedPitch: Double? {
        guard let vocal = arrangement.track(.a)?.analysis.key, let target = targetKey else { return nil }
        return Double(vocal.shift(to: target))
    }

    private var targetKey: MusicalKey? {
        guard let vocal = arrangement.track(.a)?.analysis.key,
              let backing = arrangement.track(.b)?.analysis.key else { return nil }
        let tonic = (backing.tonic + Int(arrangement.b.pitch) + 12) % 12
        return MusicalKey(tonic: tonic, minor: backing.minor).relativeKey(minor: vocal.minor)
    }

    func matchTempo() {
        if let rate = matchedRate { setRate(rate, on: .a) }
    }

    func matchKey() {
        if let pitch = matchedPitch { setPitch(pitch, on: .a) }
        if let target = targetKey, let backing = arrangement.track(.b)?.analysis.key, target.minor != backing.minor {
            notice = "Vocals matched to \(target.label), the backing track’s relative key."
        }
    }

    private func beatCorrection(for vocalLane: Lane) -> Double? {
        guard let vocal = beatOrigin(.a, lane: vocalLane), let backing = beatOrigin(.b),
              let tempo = tempo(.b), tempo > 0 else { return nil }
        let beat = 60 / tempo
        let delta = backing - vocal
        return delta - (delta / beat).rounded() * beat
    }

    var decksMatched: Bool { tempoMatched && keyMatched && beatsAligned }
    var canAlignBeats: Bool { beatCorrection(for: arrangement.a) != nil }
    var beatsAligned: Bool { beatCorrection(for: arrangement.a).map { abs($0) <= 0.001 } ?? false }

    func alignBeats() {
        guard let correction = beatCorrection(for: arrangement.a), abs(correction) > 0.001 else { return }
        checkpoint()
        arrangement[.a].shift(by: correction)
        refreshLane(.a)
    }

    func matchDecks() {
        var vocal = arrangement.a
        var changed = false
        if let rate = matchedRate, abs(vocal.rate - rate) > 0.0001 {
            vocal.changeRate(to: rate)
            changed = true
        }
        if let pitch = matchedPitch, pitch != vocal.pitch {
            vocal.pitch = pitch
            changed = true
        }
        if let shift = beatCorrection(for: vocal), abs(shift) > 0.001 {
            vocal.shift(by: shift)
            changed = true
        }
        if changed {
            checkpoint()
            arrangement.a = vocal
            refreshLane(.a)
        }
        var parts: [String] = []
        if tempoMatched { parts.append("tempo") }
        if keyMatched { parts.append("key") }
        if beatsAligned { parts.append("beats") }
        notice = parts.isEmpty ? "Set a source tempo or key to match the decks."
            : "Vocal matched to backing · " + parts.joined(separator: ", ")
    }

    private func beatOrigin(_ deck: Deck, lane override: Lane? = nil) -> Double? {
        let lane = override ?? arrangement[deck]
        guard let track = arrangement.track(deck), track.analysis.bpm != nil,
              let clip = lane.clips.first(where: { $0.source == track.id }) else { return nil }
        return clip.start + (track.analysis.beatOffset - clip.sourceStart) / lane.rate
    }

    func point(_ seconds: Double, snapping: Bool = true) -> Double {
        guard snapping, snap, let grid else { return max(0, seconds) }
        let beat = max(0, ((seconds - grid.phase) / grid.beat).rounded() * grid.beat + grid.phase)
        return abs(seconds - beat) < abs(seconds) ? beat : 0
    }

    func select(_ clip: Clip, deck: Deck) {
        selection = Selection(deck: deck, clip: clip.id)
    }

    func previewMove(_ clip: Clip, on deck: Deck, to time: Double, snapping: Bool = true) -> Lane? {
        var lane = arrangement[deck]
        guard time.isFinite, lane.move(clip.id, to: point(time, snapping: snapping)) else { return nil }
        return lane
    }

    func move(_ clip: Clip, on deck: Deck, to time: Double, snapping: Bool = true) {
        guard let lane = previewMove(clip, on: deck, to: time, snapping: snapping) else { return }
        checkpoint()
        arrangement[deck] = lane
        refreshLane(deck)
    }

    func trimmedClip(_ clip: Clip, on deck: Deck, edge: Clip.Edge, to time: Double, snapping: Bool = true) -> Clip? {
        guard time.isFinite, let source = arrangement.sources[clip.source] else { return nil }
        return arrangement[deck].trimmedClip(clip.id, edge: edge, to: point(time, snapping: snapping),
                                            sourceLength: source.analysis.duration)
    }

    func trim(_ clip: Clip, on deck: Deck, edge: Clip.Edge, to time: Double, snapping: Bool = true) {
        let lane = arrangement[deck]
        guard let index = lane.clips.firstIndex(where: { $0.id == clip.id }),
              let draft = trimmedClip(clip, on: deck, edge: edge, to: time, snapping: snapping)
        else { return }
        let current = lane.clips[index]
        guard abs(current.start - draft.start) > 0.0001
                || abs(current.sourceDuration - draft.sourceDuration) > 0.0001
        else { return }
        checkpoint()
        arrangement[deck].clips[index] = draft
        refreshLane(deck)
    }

    func duplicate() {
        guard let selection else { return }
        var lane = arrangement[selection.deck]
        guard let copy = lane.duplicate(selection.clip) else { return }
        checkpoint()
        arrangement[selection.deck] = lane
        select(copy, deck: selection.deck)
        refreshLane(selection.deck)
    }

    func cueSelectedClip() {
        if let clip = selectedClip { seek(clip.start) }
    }

    func toggleSelectionLoop() {
        if loopRange != nil {
            loopRange = nil
            return
        }
        guard let range = selectedLoopRange else { return }
        loopRange = range
        if !range.contains(playhead) { seek(range.lowerBound) }
    }

    func split() {
        guard canSplit, let selection else { return }
        checkpoint()
        if let right = arrangement[selection.deck].split(selection.clip, at: playhead) {
            self.selection = Selection(deck: selection.deck, clip: right)
        }
    }

    func delete() {
        guard let selection, selectedClip != nil else { return }
        checkpoint()
        arrangement[selection.deck].clips.removeAll { $0.id == selection.clip }
        self.selection = nil
        refreshLane(selection.deck)
    }

    func cueTime(for section: SongSection, on deck: Deck) -> Double? {
        sectionPlacement(section, on: deck)?.time
    }

    func cue(_ section: SongSection, deck: Deck) {
        guard let placement = sectionPlacement(section, on: deck) else {
            notice = "Use Insert to place this section on the timeline."
            return
        }
        select(placement.clip, deck: deck)
        seek(placement.time)
    }

    private func sectionPlacement(_ section: SongSection, on deck: Deck) -> (clip: Clip, time: Double)? {
        let lane = arrangement[deck]
        guard let source = lane.primary else { return nil }
        for clip in lane.clips where clip.source == source {
            let start = max(section.start, clip.sourceStart)
            let end = min(section.end, clip.sourceStart + clip.sourceDuration)
            if start < end {
                return (clip, clip.start + (start - clip.sourceStart) / lane.rate)
            }
        }
        return nil
    }

    func insert(_ section: SongSection, deck: Deck, replace: Bool) {
        guard let track = arrangement.track(deck) else { return }
        let current = replace && selection?.deck == deck ? selectedClip : nil
        guard !replace || current != nil else { return }
        checkpoint()
        let clip = Clip(source: track.id, title: section.kind.rawValue,
                        start: current?.start ?? point(playhead), sourceStart: section.start,
                        sourceDuration: min(section.duration, current?.sourceDuration ?? .infinity))
        if let current { arrangement[deck].clips.removeAll { $0.id == current.id } }
        arrangement[deck].insert(clip)
        select(clip, deck: deck)
        seek(clip.start)
    }

    func rename(_ section: SongSection, to kind: SectionKind, on deck: Deck) {
        guard let id = arrangement[deck].primary,
              let i = arrangement.sources[id]?.analysis.sections.firstIndex(where: { $0.id == section.id }) else { return }
        checkpoint()
        arrangement.sources[id]?.analysis.sections[i].kind = kind
    }

    private func checkpoint() {
        undoStack.append(arrangement)
        if undoStack.count > 30 { undoStack.removeFirst() }
        canUndo = true
        redoStack.removeAll()
        canRedo = false
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(arrangement)
        restore(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(arrangement)
        restore(next)
    }

    private func restore(_ snapshot: Arrangement) {
        stopDemoLoad()
        for deck in Deck.allCases where snapshot[deck].primary != arrangement[deck].primary {
            cancelSource(deck)
            if soloDeck == deck { setSolo(nil) }
        }
        arrangement = snapshot
        if selectedClip == nil { selection = nil }
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        notice = nil
        seek(min(playhead, duration))
    }

    private func refreshLane(_ deck: Deck) {
        validateLoopRange()
        if playhead >= duration {
            pause()
            playhead = duration
            return
        }
        do { try graph?.refresh(deck, arrangement: arrangement) }
        catch { pause(); notice = error.localizedDescription }
    }

    func seek(_ time: Double) {
        validateLoopRange()
        let target = min(duration, max(0, time))
        if let loopRange, !loopRange.contains(target) { self.loopRange = nil }
        if target >= duration { pause() }
        else {
            do { try graph?.seek(arrangement, to: target) }
            catch { pause(); notice = error.localizedDescription }
        }
        playhead = target
    }

    func togglePlayback() {
        if playing { pause() } else { start() }
    }

    func start() {
        guard !playing, duration > 0 else { return }
        validateLoopRange()
        if let loopRange {
            if !loopRange.contains(playhead) { playhead = loopRange.lowerBound }
        } else if playhead >= duration - 0.01 {
            playhead = 0
        }
        let preview = MixGraph(liveProcessing: true)
        preview.setSolo(soloDeck)
        do {
            try preview.startLive(arrangement, from: playhead)
            graph = preview
            playing = true
        } catch {
            preview.stop()
            notice = error.localizedDescription
        }
    }

    func pause() {
        if let graph {
            playhead = min(graph.position, duration)
            graph.stop()
        }
        graph = nil
        playing = false
    }

    func updateClock() {
        guard playing, let graph else { return }
        let position = graph.position
        if let loopRange, position >= loopRange.upperBound {
            seek(loopRange.lowerBound)
            return
        }
        playhead = min(position, duration)
        if playhead >= duration { pause() }
    }

    private func validateLoopRange() {
        if let loopRange, loopRange.upperBound > duration { self.loopRange = nil }
    }

    func export() {
        guard duration > 0, !exporting else { return }
        let panel = NSSavePanel()
        panel.title = "Export Mix"
        panel.nameFieldStringValue = "Twindeck Mix.wav"
        panel.allowedContentTypes = [.wav]
        panel.canCreateDirectories = true
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in self?.render(to: url) }
        }
    }

    private func render(to url: URL) {
        let snapshot = arrangement
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let mix = try await preparer.prepare(snapshot)
                try await studioWork {
                    let temp = url.deletingLastPathComponent()
                        .appendingPathComponent(".twindeck-\(UUID().uuidString).wav")
                    defer { try? FileManager.default.removeItem(at: temp) }
                    try MixPreparer.export(mix, arrangement: snapshot, to: temp)
                    let fm = FileManager.default
                    if fm.fileExists(atPath: url.path) {
                        _ = try fm.replaceItemAt(url, withItemAt: temp)
                    } else {
                        try fm.moveItem(at: temp, to: url)
                    }
                }
                notice = "Exported \(url.lastPathComponent)"
            } catch {
                notice = error.localizedDescription
            }
        }
    }
}

func studioWork<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
    let worker = Task.detached(priority: .userInitiated, operation: operation)
    return try await withTaskCancellationHandler {
        try await worker.value
    } onCancel: {
        worker.cancel()
    }
}
