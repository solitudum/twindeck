import AVFoundation
import Foundation

final class PreparedAudio: Sendable {
    let url: URL
    private let ownsFile: Bool

    init(_ url: URL, ownsFile: Bool = false) {
        self.url = url
        self.ownsFile = ownsFile
    }

    deinit {
        if ownsFile { try? FileManager.default.removeItem(at: url) }
    }
}

struct PreparedMix: Sendable {
    struct Segment: Sendable {
        var audio: PreparedAudio
        var startFrame: AVAudioFramePosition
        var sourceFrame: AVAudioFramePosition
        var count: AVAudioFrameCount
    }

    var segments: [Deck: [Segment]] = [:]
    var duration: Double
}

actor MixPreparer {
    private struct Transform: Hashable {
        var url: URL
        var rate: Double
        var pitch: Double
    }

    private var cache: [Transform: PreparedAudio] = [:]
    private var recency: [Transform] = []
    private var scratch: URL?

    func prepare(_ arrangement: Arrangement) throws -> PreparedMix {
        var mix = PreparedMix(duration: arrangement.duration)
        for deck in Deck.allCases {
            let lane = arrangement[deck]
            mix.segments[deck] = try lane.clips.compactMap { clip in
                try Task.checkCancellation()
                guard let source = arrangement.sources[clip.source] else { return nil }
                let audio = try transformed(source.audio(original: lane.original), rate: lane.rate, pitch: lane.pitch)
                let start = AudioFiles.frames(clip.start)
                let end = AudioFiles.frames(clip.end(at: lane.rate))
                let count = end - start
                guard count > 0 else { return nil }
                return PreparedMix.Segment(audio: audio, startFrame: start,
                    sourceFrame: AudioFiles.frames(clip.sourceStart / lane.rate), count: AVAudioFrameCount(count))
            }
        }
        return mix
    }

    private func transformed(_ source: PreparedAudio, rate: Double, pitch: Double) throws -> PreparedAudio {
        guard abs(rate - 1) > 0.0001 || abs(pitch) > 0.0001 else { return source }
        let transform = Transform(url: source.url, rate: rate, pitch: pitch)
        if let existing = cache[transform] {
            recency.removeAll { $0 == transform }
            recency.append(transform)
            return existing
        }
        if scratch == nil { scratch = try AudioFiles.scratch() }
        let destination = scratch!.appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")

        do {
            try Self.timePitch(source.url, to: destination, rate: rate, pitch: pitch)
            if recency.count >= 8 { cache.removeValue(forKey: recency.removeFirst()) }
            let audio = PreparedAudio(destination, ownsFile: true)
            cache[transform] = audio
            recency.append(transform)
            return audio
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private static func timePitch(_ url: URL, to destination: URL, rate: Double, pitch: Double) throws {
        let reader = try AVAudioFile(forReading: url)
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        timePitch.rate = Float(rate)
        timePitch.pitch = Float(pitch * 100)
        timePitch.overlap = 8
        engine.attach(player)
        engine.attach(timePitch)
        engine.connect(player, to: timePitch, format: AudioFiles.format)
        engine.connect(timePitch, to: engine.mainMixerNode, format: AudioFiles.format)
        try engine.enableManualRenderingMode(.offline, format: AudioFiles.format, maximumFrameCount: AudioFiles.chunk)
        try engine.start()
        defer { player.stop(); engine.stop() }
        player.scheduleFile(reader, at: nil)
        player.play()

        let writer = try AVAudioFile(forWriting: destination, settings: AudioFiles.format.settings)
        let total = AVAudioFramePosition((Double(reader.length) / rate).rounded())
        try render(engine, frames: total) { try writer.write(from: $0) }
    }

    nonisolated static func export(_ mix: PreparedMix, arrangement: Arrangement, to destination: URL) throws {
        let graph = MixGraph()
        try graph.start(mix, arrangement: arrangement, from: 0, offline: true)
        defer { graph.stop() }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: AudioFiles.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false
        ]
        let writer = try AVAudioFile(forWriting: destination, settings: settings)
        try render(graph.engine, frames: AudioFiles.frames(mix.duration)) { try writer.write(from: $0) }
    }

    private nonisolated static func render(_ engine: AVAudioEngine, frames: AVAudioFramePosition,
                                           write: (AVAudioPCMBuffer) throws -> Void) throws {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                            frameCapacity: engine.manualRenderingMaximumFrameCount)
        else { throw StudioError.renderFailed }

        var stalls = 0
        while engine.manualRenderingSampleTime < frames {
            try Task.checkCancellation()
            let remaining = frames - engine.manualRenderingSampleTime
            let count = AVAudioFrameCount(min(remaining, AVAudioFramePosition(buffer.frameCapacity)))
            let previousTime = engine.manualRenderingSampleTime
            buffer.frameLength = 0
            let status = try engine.renderOffline(count, to: buffer)
            if status == .error { throw StudioError.renderFailed }
            if buffer.frameLength > 0 { try write(buffer) }
            stalls = engine.manualRenderingSampleTime > previousTime ? 0 : stalls + 1
            if stalls > 64 { throw StudioError.renderFailed }
        }
    }
}

final class MixGraph {
    let engine = AVAudioEngine()
    private var players: [Deck: AVAudioPlayerNode] = [:]
    private var files: [Deck: [URL: AVAudioFile]] = [:]
    private var processors: [Deck: AVAudioUnitTimePitch] = [:]
    private var levels: [Deck: Float] = [:]
    private var soloDeck: Deck?
    private var startHost: UInt64?
    private var offset = 0.0

    init(liveProcessing: Bool = false) {
        for deck in Deck.allCases {
            let player = AVAudioPlayerNode()
            engine.attach(player)
            if liveProcessing {
                let processor = AVAudioUnitTimePitch()
                processor.overlap = 8
                engine.attach(processor)
                engine.connect(player, to: processor, format: AudioFiles.format)
                engine.connect(processor, to: engine.mainMixerNode, format: AudioFiles.format)
                processors[deck] = processor
            } else {
                engine.connect(player, to: engine.mainMixerNode, format: AudioFiles.format)
            }
            players[deck] = player
        }
        engine.mainMixerNode.outputVolume = 0.5
    }

    private func activate(offline: Bool) throws {
        if offline {
            try engine.enableManualRenderingMode(.offline, format: AudioFiles.format, maximumFrameCount: AudioFiles.chunk)
        }
        try engine.start()
    }

    private func sourceFile(_ url: URL, on deck: Deck) throws -> AVAudioFile {
        if let file = files[deck]?[url] { return file }
        let file = try AVAudioFile(forReading: url)
        files[deck, default: [:]][url] = file
        return file
    }

    private func schedule(_ file: AVAudioFile, on deck: Deck, source: Int64, count: Int64, delay: Int64) {
        let available = min(count, file.length - source)
        guard available > 0 else { return }
        let time = AVAudioTime(sampleTime: delay, atRate: AudioFiles.sampleRate)
        players[deck]?.scheduleSegment(file, startingFrame: source, frameCount: AVAudioFrameCount(available), at: time)
    }

    func start(_ mix: PreparedMix, arrangement: Arrangement, from start: Double, offline: Bool) throws {
        try activate(offline: offline)
        let fromFrame = AudioFiles.frames(start)
        for deck in Deck.allCases {
            setLevel(arrangement[deck], on: deck)
            for segment in mix.segments[deck, default: []] {
                let skip = max(0, fromFrame - segment.startFrame)
                guard skip < segment.count else { continue }
                let file = try sourceFile(segment.audio.url, on: deck)
                schedule(file, on: deck, source: segment.sourceFrame + skip, count: Int64(segment.count) - skip,
                         delay: max(0, segment.startFrame - fromFrame))
            }
        }
        play(from: start, offline: offline)
    }

    func startLive(_ arrangement: Arrangement, from start: Double, offline: Bool = false) throws {
        try activate(offline: offline)
        for deck in Deck.allCases { try queueLane(deck, arrangement: arrangement, from: start) }
        play(from: start, offline: offline)
    }

    private func queueLane(_ deck: Deck, arrangement: Arrangement, from cue: Double) throws {
        let lane = arrangement[deck]
        setLevel(lane, on: deck)
        setTransform(rate: lane.rate, pitch: lane.pitch, on: deck)
        var scheduled: Set<URL> = []
        // Player-node sample times are upstream of the time/pitch unit, in source seconds.
        for clip in lane.clips where clip.end(at: lane.rate) > cue {
            guard let track = arrangement.sources[clip.source] else { continue }
            let skipped = max(0, cue - clip.start) * lane.rate
            let url = track.audio(original: lane.original).url
            let file = try sourceFile(url, on: deck)
            scheduled.insert(url)
            schedule(file, on: deck, source: AudioFiles.frames(clip.sourceStart + skipped),
                     count: AudioFiles.frames(clip.sourceDuration - skipped),
                     delay: AudioFiles.frames(max(0, clip.start - cue) * lane.rate))
        }
        files[deck] = files[deck]?.filter { scheduled.contains($0.key) }
    }

    private func play(from start: Double, offline: Bool) {
        offset = start
        if offline {
            players.values.forEach { $0.play() }
        } else {
            let host = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.035)
            startHost = host
            let time = AVAudioTime(hostTime: host)
            players.values.forEach { $0.play(at: time) }
        }
    }

    func seek(_ arrangement: Arrangement, to time: Double) throws {
        players.values.forEach { $0.stop() }
        for deck in Deck.allCases { try queueLane(deck, arrangement: arrangement, from: time) }
        play(from: time, offline: false)
    }

    func refresh(_ deck: Deck, arrangement: Arrangement) throws {
        guard let player = players[deck] else { return }
        player.stop()
        // Allow the replacement lane to rejoin the running deck at the same transport time.
        let host = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.035)
        try queueLane(deck, arrangement: arrangement, from: position(at: host))
        player.play(at: AVAudioTime(hostTime: host))
    }

    var position: Double { position(at: mach_absolute_time()) }

    private func position(at host: UInt64) -> Double {
        guard let startHost, host > startHost else { return offset }
        return offset + AVAudioTime.seconds(forHostTime: host - startHost)
    }

    func setTransform(rate: Double, pitch: Double, on deck: Deck) {
        processors[deck]?.rate = Float(rate)
        processors[deck]?.pitch = Float(pitch * 100)
    }

    func setLevel(_ lane: Lane, on deck: Deck) {
        levels[deck] = lane.muted ? 0 : Float(lane.gain)
        applyLevel(on: deck)
    }

    func setSolo(_ deck: Deck?) {
        soloDeck = deck
        for current in Deck.allCases { applyLevel(on: current) }
    }

    private func applyLevel(on deck: Deck) {
        players[deck]?.volume = soloDeck == nil || soloDeck == deck ? levels[deck, default: 0] : 0
    }

    func stop() {
        players.values.forEach { $0.stop() }
        engine.stop()
        startHost = nil
    }
}
