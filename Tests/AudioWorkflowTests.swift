import AVFoundation
import XCTest
@testable import Twindeck

final class AudioWorkflowTests: XCTestCase {
    func testDetectsTempoAndKeyFromMonoFileAtAnotherSampleRate() throws {
        let folder = try AudioFiles.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let incoming = folder.appendingPathComponent("mono.wav")
        let normalized = folder.appendingPathComponent("source.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        try signal(to: incoming, duration: 20, format: format) { time in
            let tick = (time + 0.37).truncatingRemainder(dividingBy: 0.5)
            let kick = 0.48 * sin(2 * .pi * 65 * tick) * exp(-36 * tick)
            let g = sin(2 * .pi * 196 * time) * 0.26
            let bFlat = sin(2 * .pi * 233.0819 * time) * 0.12
            let d = sin(2 * .pi * 293.6648 * time) * 0.10
            return Float(kick + g + bFlat + d)
        }
        try AudioFiles.normalize(incoming, to: normalized)
        let analysis = try TrackAnalyzer.analyze(normalized)
        XCTAssertEqual(analysis.duration, 20, accuracy: 0.025)
        XCTAssertEqual(try XCTUnwrap(analysis.bpm), 120, accuracy: 1.3)
        XCTAssertEqual(analysis.key, MusicalKey(tonic: 7, minor: true))
        XCTAssertGreaterThan(analysis.waveform.max() ?? 0, 0.4)
        XCTAssertEqual(analysis.sections.last?.end, analysis.duration)
        let file = try AVAudioFile(forReading: normalized)
        let audio = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2_048))
        try file.read(into: audio)
        let channels = try XCTUnwrap(audio.floatChannelData)
        XCTAssertEqual(channels[0][1_700], channels[1][1_700], accuracy: 0.002)
        XCTAssertGreaterThan(abs(channels[1][1_700]), 0.005)
    }

    func testOfflineMixAppliesStemChoiceTimingAndPitch() async throws {
        let folder = try AudioFiles.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let vocal = folder.appendingPathComponent("vocal.wav")
        let beat = folder.appendingPathComponent("beat.wav")
        let mixed = folder.appendingPathComponent("output.wav")
        try signal(to: vocal, duration: 4) { Float(0.44 * sin(2 * .pi * 220 * $0)) }
        try signal(to: beat, duration: 4) { Float(0.40 * sin(2 * .pi * 140 * $0)) }

        let analysis = TrackAnalysis(duration: 4, waveform: [], bpm: nil, beatOffset: 0, key: nil, sections: [])
        let songA = Track(title: "Song A", original: beat, stem: vocal, analysis: analysis)
        let songB = Track(title: "Song B", original: vocal, stem: beat, analysis: analysis)
        var arrangement = Arrangement()
        arrangement.load(songA, into: .a)
        arrangement.load(songB, into: .b)
        arrangement.a.changeRate(to: 1.25)
        arrangement.a.pitch = 12
        arrangement.a.clips[0].start = 0.7
        arrangement.a.clips[0].sourceStart = 0.5
        arrangement.a.clips[0].sourceDuration = 2.5
        arrangement.b.clips[0].start = 1.4
        arrangement.b.clips[0].sourceDuration = 2
        arrangement.a.gain = 0.70
        arrangement.b.gain = 0.51

        let preparer = MixPreparer()
        let prepared = try await preparer.prepare(arrangement)
        try MixPreparer.export(prepared, arrangement: arrangement, to: mixed)

        let file = try AVAudioFile(forReading: mixed)
        XCTAssertEqual(file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int, 24)
        XCTAssertEqual(file.length, AudioFiles.frames(3.4), accuracy: 1)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try XCTUnwrap(buffer.floatChannelData)[0]
        func samples(_ start: Double, _ end: Double) -> UnsafeBufferPointer<Float> {
            UnsafeBufferPointer(start: channel + Int(AudioFiles.frames(start)),
                                count: Int(AudioFiles.frames(end - start)))
        }

        XCTAssertLessThan(rms(samples(0.2, 0.6)), 0.0001)
        XCTAssertGreaterThan(rms(samples(0.95, 1.3)), 0.02)
        XCTAssertEqual(frequency(samples(0.95, 1.3)), 440, accuracy: 9)
        XCTAssertGreaterThan(rms(samples(1.65, 2.45)), rms(samples(0.95, 1.3)))
        XCTAssertEqual(frequency(samples(2.85, 3.15)), 140, accuracy: 6)
    }

    func testSplitAndOverwritePreserveSourceCoordinatesAtAdjustedSpeed() throws {
        let source = UUID()
        var lane = Lane(clips: [Clip(source: source, title: "Chorus", start: 4,
                                    sourceStart: 12, sourceDuration: 8)], rate: 2)
        let left = try XCTUnwrap(lane.clips.first)
        _ = try XCTUnwrap(lane.split(left.id, at: 5.5))
        XCTAssertEqual(lane.clips.map(\.sourceStart), [12, 15])
        XCTAssertEqual(lane.clips.map(\.sourceDuration), [3, 5])
        lane.insert(Clip(source: source, title: "Verse", start: 5,
                         sourceStart: 30, sourceDuration: 4))
        XCTAssertEqual(lane.clips.map(\.start), [4, 5, 7])
        XCTAssertEqual(lane.clips.map(\.sourceStart), [12, 30, 18])
        XCTAssertEqual(lane.clips.map(\.sourceDuration), [2, 4, 2])
    }

    func testSpeedChangeKeepsAttackNearItsScaledTime() async throws {
        let folder = try AudioFiles.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("attack.wav")
        try signal(to: original, duration: 2) { time in
            let angle = (time - 0.65) * 2 * Double.pi * 440
            return time >= 0.65 && time < 0.95 ? Float(0.5 * sin(angle)) : 0
        }
        let analysis = TrackAnalysis(duration: 2, waveform: [], bpm: nil, beatOffset: 0, key: nil, sections: [])
        var arrangement = Arrangement()
        arrangement.load(Track(title: "Attack", original: original, stem: nil, analysis: analysis), into: .a)
        arrangement.a.changeRate(to: 1.3)
        let mix = try await MixPreparer().prepare(arrangement)
        let segment = try XCTUnwrap(mix.segments[.a]?.first)
        let file = try AVAudioFile(forReading: segment.audio.url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let values = try XCTUnwrap(buffer.floatChannelData)[0]
        let firstFrame = try XCTUnwrap((0..<Int(buffer.frameLength)).first { abs(values[$0]) > 0.09 })
        XCTAssertEqual(Double(firstFrame) / AudioFiles.sampleRate, 0.5, accuracy: 0.055)
    }

    func testLivePreviewSchedulesSourceFramesAtTheAdjustedTempo() throws {
        let folder = try AudioFiles.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("tone.wav")
        try signal(to: file, duration: 3) { Float(0.4 * sin(2 * .pi * 220 * $0)) }
        var arrangement = Arrangement()
        let analysis = TrackAnalysis(duration: 3, waveform: [], bpm: 100, beatOffset: 0, key: nil, sections: [])
        arrangement.load(Track(title: "Tone", original: file, analysis: analysis), into: .a)
        arrangement.a.changeRate(to: 1.5)
        arrangement.a.pitch = 12
        arrangement.a.clips[0].start = 1
        arrangement.a.clips[0].sourceStart = 0.5
        arrangement.a.clips[0].sourceDuration = 1.5
        let graph = MixGraph(liveProcessing: true)
        try graph.startLive(arrangement, from: 0.5, offline: true)
        defer { graph.stop() }
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: graph.engine.manualRenderingFormat, frameCapacity: 1024))
        var output: [Float] = []
        while output.count < Int(AudioFiles.frames(1.9)) {
            XCTAssertNotEqual(try graph.engine.renderOffline(1024, to: buffer), .error)
            guard buffer.frameLength > 0 else { throw StudioError.renderFailed }
            output += UnsafeBufferPointer(start: try XCTUnwrap(buffer.floatChannelData)[0], count: Int(buffer.frameLength))
        }
        output.withUnsafeBufferPointer { samples in
            func window(_ start: Double, _ end: Double) -> UnsafeBufferPointer<Float> {
                UnsafeBufferPointer(rebasing: samples[Int(AudioFiles.frames(start))..<Int(AudioFiles.frames(end))])
            }
            XCTAssertLessThan(rms(window(0.1, 0.4)), 0.0001)
            XCTAssertGreaterThan(rms(window(0.65, 1.35)), 0.025)
            XCTAssertEqual(frequency(window(0.65, 1.35)), 440, accuracy: 8)
            XCTAssertLessThan(rms(window(1.7, 1.85)), 0.0001)
        }
    }

    func testDraggingAcrossANeighborReordersWithoutLosingAudio() {
        let source = UUID()
        let first = Clip(source: source, title: "Verse", start: 0, sourceStart: 8, sourceDuration: 4)
        let second = Clip(source: source, title: "Chorus", start: 4, sourceStart: 12, sourceDuration: 3)
        var lane = Lane(clips: [first, second])
        XCTAssertTrue(lane.move(second.id, to: 0))
        XCTAssertEqual(lane.clips.map(\.id), [second.id, first.id])
        XCTAssertEqual(lane.clips.map(\.start), [0, 3])
        XCTAssertEqual(lane.clips.map(\.sourceStart), [12, 8])
        XCTAssertEqual(lane.end, 7)
        XCTAssertTrue(lane.move(second.id, to: 11))
        XCTAssertEqual(lane.clips.map(\.start), [3, 11])
    }

    @MainActor
    func testRetryImportThenMatchBothDecksInOneUndoStep() async throws {
        let folder = try AudioFiles.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("prepared.wav")
        let studio = StudioModel()
        func awaitLoad(_ deck: Deck) async throws {
            let deadline = Date().addingTimeInterval(8)
            while studio.operations[deck] != nil, Date() < deadline {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            XCTAssertNil(studio.operations[deck])
        }
        studio.importFile(file, deck: .a, stemOnly: true)
        try await awaitLoad(.a)
        XCTAssertNotNil(studio.deckErrors[.a])
        try signal(to: file, duration: 4) { Float(0.2 * sin(2 * .pi * 220 * $0)) }
        studio.retrySource(.a)
        studio.importFile(file, deck: .b, stemOnly: true)
        try await awaitLoad(.a)
        try await awaitLoad(.b)
        XCTAssertNil(studio.deckErrors[.a])
        XCTAssertEqual(studio.arrangement.track(.a)?.title, "prepared")
        studio.updateAnalysis(bpm: 100, key: MusicalKey(tonic: 9, minor: true), on: .a)
        studio.updateAnalysis(bpm: 120, key: MusicalKey(tonic: 0, minor: true), on: .b)
        studio.snap = false
        studio.move(try XCTUnwrap(studio.arrangement.a.clips.first), on: .a, to: 0.1)
        studio.matchDecks()
        XCTAssertEqual(studio.arrangement.a.rate, 1.2, accuracy: 0.0001)
        XCTAssertEqual(studio.arrangement.a.pitch, 3)
        XCTAssertTrue(studio.beatsAligned)
        studio.undo()
        XCTAssertEqual(studio.arrangement.a.rate, 1)
        XCTAssertEqual(studio.arrangement.a.pitch, 0)
        XCTAssertEqual(studio.arrangement.a.clips.first?.start, 0.1)
        studio.redo()
        XCTAssertTrue(studio.tempoMatched && studio.keyMatched && studio.beatsAligned)
        studio.newMix()
        XCTAssertEqual(studio.duration, 0)
        studio.undo()
        XCTAssertTrue(studio.tempoMatched && studio.keyMatched && studio.beatsAligned)
    }

    private func signal(to url: URL, duration: Double, format: AVAudioFormat = AudioFiles.format,
                        sample: (Double) -> Float) throws {
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AudioFiles.chunk))
        let channels = try XCTUnwrap(buffer.floatChannelData)
        let frames = Int(duration * format.sampleRate)
        for start in stride(from: 0, to: frames, by: Int(AudioFiles.chunk)) {
            let count = min(Int(AudioFiles.chunk), frames - start)
            buffer.frameLength = AVAudioFrameCount(count)
            for i in 0..<count {
                let value = sample(Double(start + i) / format.sampleRate)
                for channel in 0..<Int(format.channelCount) { channels[channel][i] = value }
            }
            try file.write(from: buffer)
        }
    }

    private func rms(_ samples: UnsafeBufferPointer<Float>) -> Float {
        sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count))
    }

    private func frequency(_ samples: UnsafeBufferPointer<Float>) -> Double {
        let crossings = (1..<samples.count).count { samples[$0] > 0 && samples[$0 - 1] <= 0 }
        return Double(crossings) * AudioFiles.sampleRate / Double(samples.count)
    }
}
