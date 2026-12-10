import Foundation

enum Deck: String, CaseIterable, Identifiable, Sendable {
    case a = "A", b = "B"

    var id: String { rawValue }
    var stem: String { self == .a ? "Vocals" : "Instrumental" }
    var shortName: String { self == .a ? "Vocal" : "Beat" }
    var symbol: String { self == .a ? "mic" : "waveform" }
}

struct MusicalKey: Codable, Hashable, Sendable {
    let tonic: Int
    let minor: Bool

    static let names = ["C", "D♭", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
    static let all = (0..<12).flatMap { tonic in
        [Self(tonic: tonic, minor: false), Self(tonic: tonic, minor: true)]
    }

    var label: String { "\(Self.names[tonic]) \(minor ? "minor" : "major")" }
    var shortLabel: String { Self.names[tonic] + (minor ? "m" : "") }

    func shift(to other: Self) -> Int {
        let distance = (other.tonic - tonic + 12) % 12
        return distance > 6 ? distance - 12 : distance
    }

    func relativeKey(minor targetMode: Bool) -> Self {
        guard minor != targetMode else { return self }
        return Self(tonic: (tonic + (minor ? 3 : -3) + 12) % 12, minor: targetMode)
    }
}

enum SectionKind: String, CaseIterable, Codable, Sendable {
    case intro = "Intro", verse = "Verse", chorus = "Chorus", breakSection = "Break", outro = "Outro"
}

struct SongSection: Codable, Identifiable, Sendable {
    var id = UUID()
    var kind: SectionKind
    var start: Double
    var end: Double
    var duration: Double { end - start }
}

struct TrackAnalysis: Codable, Sendable {
    var duration: Double
    var waveform: [Float]
    var bpm: Double?
    var beatOffset: Double
    var key: MusicalKey?
    var sections: [SongSection]
}

struct Track: Identifiable, Sendable {
    var id = UUID()
    var title: String
    var artist: String?
    var originalAudio: PreparedAudio
    var stemAudio: PreparedAudio?
    var libraryKey: String? = nil
    var stemWaveform: [Float]? = nil
    var isDemo = false
    var analysis: TrackAnalysis

    var original: URL { originalAudio.url }
    var stem: URL? { stemAudio?.url }

    func audio(original: Bool) -> PreparedAudio {
        original ? originalAudio : stemAudio ?? originalAudio
    }

    func waveform(original: Bool) -> [Float] {
        original ? analysis.waveform : stemWaveform ?? analysis.waveform
    }
}

extension Track {
    init(title: String, artist: String?, original: URL, stem: URL?, stemWaveform: [Float]? = nil,
         isDemo: Bool = false, analysis: TrackAnalysis) {
        self.init(title: title, artist: artist, originalAudio: PreparedAudio(original),
                  stemAudio: stem.map { PreparedAudio($0) }, stemWaveform: stemWaveform,
                  isDemo: isDemo, analysis: analysis)
    }
}

struct Clip: Identifiable, Sendable {
    enum Edge: Equatable, Sendable {
        case leading, trailing
    }

    var id = UUID()
    var source: UUID
    var title: String
    var start: Double
    var sourceStart: Double
    var sourceDuration: Double

    func duration(at rate: Double) -> Double { sourceDuration / rate }
    func end(at rate: Double) -> Double { start + duration(at: rate) }

    func slice(_ range: Range<Double>, at rate: Double, freshID: Bool = true) -> Self {
        var copy = self
        if freshID { copy.id = UUID() }
        copy.sourceStart += (range.lowerBound - start) * rate
        copy.sourceDuration = (range.upperBound - range.lowerBound) * rate
        copy.start = range.lowerBound
        return copy
    }
}

struct Lane: Sendable {
    var primary: UUID?
    var clips: [Clip] = []
    var rate = 1.0
    var pitch = 0.0
    var gain = 0.80
    var muted = false
    var original = false

    static let minimumClip = 0.03

    var end: Double { clips.map { $0.end(at: rate) }.max() ?? 0 }

    mutating func load(_ track: Track) {
        primary = track.id
        rate = 1
        pitch = 0
        original = track.stem == nil
        clips = [Clip(source: track.id, title: track.title, start: 0, sourceStart: 0,
                      sourceDuration: track.analysis.duration)]
    }

    @discardableResult
    mutating func move(_ id: UUID, to time: Double) -> Bool {
        guard let oldIndex = clips.firstIndex(where: { $0.id == id }) else { return false }
        var moving = clips.remove(at: oldIndex)
        let initial = moving.start
        let target = max(0, time)
        let length = moving.duration(at: rate)
        let center = target + length / 2
        let newIndex = clips.firstIndex { $0.start + $0.duration(at: rate) / 2 > center } ?? clips.count
        let overlaps = clips.contains { $0.start < target + length && $0.end(at: rate) > target }
        if overlaps {
            // Moving past a neighbour's midpoint reorders the clips and preserves their source ranges.
            if newIndex < oldIndex {
                for index in newIndex..<oldIndex { clips[index].start += length }
            } else if newIndex > oldIndex {
                for index in oldIndex..<newIndex { clips[index].start -= length }
            }
        }
        let lower = newIndex == 0 ? 0 : clips[newIndex - 1].end(at: rate)
        let upper = newIndex == clips.count ? .infinity : clips[newIndex].start - length
        moving.start = min(max(target, lower), max(lower, upper))
        clips.insert(moving, at: newIndex)
        return newIndex != oldIndex || abs(moving.start - initial) > 0.0001
    }

    mutating func split(_ id: UUID, at time: Double) -> UUID? {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return nil }
        let clip = clips[index]
        let end = clip.end(at: rate)
        guard time > clip.start + Self.minimumClip, time < end - Self.minimumClip else { return nil }
        let left = clip.slice(clip.start..<time, at: rate, freshID: false)
        let right = clip.slice(time..<end, at: rate)
        clips.replaceSubrange(index...index, with: [left, right])
        return right.id
    }

    func trimmedClip(_ id: UUID, edge: Clip.Edge, to time: Double, sourceLength: Double) -> Clip? {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return nil }
        var clip = clips[index]
        let end = clip.end(at: rate)
        let minimum = min(Self.minimumClip, clip.duration(at: rate))
        switch edge {
        case .leading:
            let previousEnd = index > 0 ? clips[index - 1].end(at: rate) : 0
            let sourceStart = clip.start - clip.sourceStart / rate
            let lower = max(previousEnd, sourceStart)
            let upper = end - minimum
            guard lower <= upper else { return nil }
            let start = min(upper, max(lower, time))
            let sourceEnd = clip.sourceStart + clip.sourceDuration
            clip.sourceStart = max(0, clip.sourceStart + (start - clip.start) * rate)
            clip.sourceDuration = sourceEnd - clip.sourceStart
            clip.start = start
        case .trailing:
            let nextStart = index + 1 < clips.count ? clips[index + 1].start : .infinity
            let available = sourceLength - clip.sourceStart
            let lower = clip.start + minimum
            let upper = min(nextStart, clip.start + available / rate)
            guard lower <= upper else { return nil }
            clip.sourceDuration = min(available, (min(upper, max(lower, time)) - clip.start) * rate)
        }
        return clip
    }

    mutating func duplicate(_ id: UUID) -> Clip? {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = clips[index]
        copy.id = UUID()
        copy.start = clips[index].end(at: rate)

        var end = copy.end(at: rate)
        for neighbor in (index + 1)..<clips.count {
            if clips[neighbor].start >= end { break }
            clips[neighbor].start = end
            end = clips[neighbor].end(at: rate)
        }
        clips.insert(copy, at: index + 1)
        return copy
    }

    mutating func insert(_ clip: Clip) {
        let start = clip.start
        let end = clip.end(at: rate)
        var updated: [Clip] = []
        for existing in clips {
            let existingEnd = existing.end(at: rate)
            if existingEnd <= start || existing.start >= end {
                updated.append(existing)
                continue
            }
            if existing.start < start - Self.minimumClip {
                updated.append(existing.slice(existing.start..<start, at: rate, freshID: false))
            }
            if existingEnd > end + Self.minimumClip {
                updated.append(existing.slice(end..<existingEnd, at: rate))
            }
        }
        clips = (updated + [clip]).sorted { $0.start < $1.start }
    }

    mutating func changeRate(to newRate: Double) {
        let scale = rate / newRate
        for index in clips.indices { clips[index].start *= scale }
        rate = newRate
    }

    mutating func shift(by amount: Double) {
        var shifted: [Clip] = []
        for var clip in clips {
            clip.start += amount
            let end = clip.end(at: rate)
            guard end > Self.minimumClip else { continue }
            if clip.start < 0 {
                clip = clip.slice(0..<end, at: rate, freshID: false)
            }
            shifted.append(clip)
        }
        clips = shifted
    }
}

struct Arrangement: Sendable {
    var a = Lane()
    var b = Lane()
    var sources: [UUID: Track] = [:]

    subscript(_ deck: Deck) -> Lane {
        get { deck == .a ? a : b }
        set {
            if deck == .a { a = newValue } else { b = newValue }
        }
    }

    var duration: Double { max(a.end, b.end) }

    func track(_ deck: Deck) -> Track? {
        self[deck].primary.flatMap { sources[$0] }
    }

    mutating func load(_ track: Track, into deck: Deck) {
        sources[track.id] = track
        self[deck].load(track)
        discardUnusedSources()
    }

    mutating func clear(_ deck: Deck) {
        self[deck] = Lane()
        discardUnusedSources()
    }

    private mutating func discardUnusedSources() {
        let activeSources = [a.primary, b.primary].compactMap { $0 }
            + a.clips.map(\.source) + b.clips.map(\.source)
        sources = sources.filter { activeSources.contains($0.key) }
    }
}

func timeLabel(_ seconds: Double, fractional: Bool = false) -> String {
    let total = max(0, Int((seconds * 100).rounded(.down)))
    let clock = String(format: "%02d:%02d", total / 6000, total / 100 % 60)
    return fractional ? clock + String(format: ".%02d", total % 100) : clock
}
