import AVFoundation
import Foundation

enum HouseDemo {
    static func tracks(in folder: URL) throws -> [Deck: Track] {
        var tracks: [Deck: Track] = [:]
        for deck in Deck.allCases {
            let title = deck == .a ? "Glass Hymn" : "Black Meridian"
            let bpm = deck == .a ? 106.0 : 116.0
            let tonic = deck == .a ? 9 : 0
            let original = folder.appendingPathComponent("demo-\(deck.rawValue).wav")
            let stem = folder.appendingPathComponent("stem-\(deck.rawValue).wav")
            let beat = 60 / bpm
            let sections: [SectionKind] = [.intro, .verse, .chorus, .breakSection, .chorus, .outro]
            let length = beat * 16 * Double(sections.count)
            let markers = sections.enumerated().map {
                SongSection(kind: $0.element, start: Double($0.offset) * beat * 16,
                            end: Double($0.offset + 1) * beat * 16)
            }
            let waveform = try synthesize(original: original, stem: stem, deck: deck, beat: beat,
                                          tonic: tonic, duration: length)
            let analysis = TrackAnalysis(duration: length, waveform: waveform.original, bpm: bpm, beatOffset: 0,
                                         key: MusicalKey(tonic: tonic, minor: true), sections: markers)
            tracks[deck] = Track(title: title, artist: "Twindeck Sessions", original: original, stem: stem,
                                 stemWaveform: waveform.stem, isDemo: true, analysis: analysis)
        }
        return tracks
    }

    private static func synthesize(original: URL, stem: URL, deck: Deck, beat: Double,
                                   tonic: Int, duration: Double) throws -> (original: [Float], stem: [Float]) {
        let writer = try AVAudioFile(forWriting: original, settings: AudioFiles.format.settings)
        let stemWriter = try AVAudioFile(forWriting: stem, settings: AudioFiles.format.settings)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: AudioFiles.format, frameCapacity: AudioFiles.chunk),
              let stemBuffer = AVAudioPCMBuffer(pcmFormat: AudioFiles.format, frameCapacity: AudioFiles.chunk),
              let mix = buffer.floatChannelData, let isolated = stemBuffer.floatChannelData
        else { throw StudioError.renderFailed }

        let frames = Int(AudioFiles.frames(duration))
        let chordRoots = [0, 8, 3, 10]
        let melody = [7, 10, 12, 7, 3, 5, 7, 5, 12, 10, 7, 5, 3, 2, 0, 3]
        let tau = 2 * Double.pi
        let root = 440 * pow(2, Double(36 + tonic - 69) / 12)
        let chordRatios = chordRoots.map { pow(2, Double($0) / 12) }
        let vocalFrequencies = melody.map { root * 4 * pow(2, Double($0) / 12) }
        let stageLevels = [0.38, 0.78, 1.0, 0.38, 1.0, 0.45]
        var waveform = [Float](repeating: 0, count: 540)
        var stemWaveform = waveform
        var noise: UInt32 = 941_873
        for start in stride(from: 0, to: frames, by: Int(AudioFiles.chunk)) {
            try Task.checkCancellation()
            let count = min(Int(AudioFiles.chunk), frames - start)
            buffer.frameLength = AVAudioFrameCount(count)
            stemBuffer.frameLength = AVAudioFrameCount(count)
            for i in 0..<count {
                let time = Double(start + i) / AudioFiles.sampleRate
                let beatPosition = time / beat
                let wholeBeat = Int(beatPosition)
                let section = min(stageLevels.count - 1, wholeBeat / 16)
                let sectionGain = stageLevels[section]
                let phase = (beatPosition - Double(wholeBeat)) * beat
                let bass = root * chordRatios[(wholeBeat / 4) % 4]
                let chordThird = (wholeBeat / 4) % 4 == 0 ? 1.189207 : 1.259921
                let chord = sin(tau * bass * time) + 0.47 * sin(tau * bass * chordThird * 2 * time)
                    + 0.48 * sin(tau * bass * 3.0 * time)
                let pad = chord * 0.095 * (0.72 + 0.22 * cos(tau * 0.4 * time))
                let sub = sin(tau * bass * time) * 0.14 * exp(-3.1 * phase)
                let kickPhase = 49.0 * phase + 1.25 * (1 - exp(-43 * phase))
                let kick = sin(tau * kickPhase) * exp(-17 * phase) * (deck == .a ? 0.40 : 0.52)
                noise = 1_664_525 &* noise &+ 1_013_904_223
                let white = Double(Int32(bitPattern: noise)) / Double(Int32.max)
                let hatTime = phase.truncatingRemainder(dividingBy: beat / 2)
                let hat = white * 0.095 * exp(-105 * hatTime)
                let snare = wholeBeat % 2 == 1 ? white * 0.12 * exp(-28 * phase) : 0
                let instrumental = pad + (sub + kick + hat + snare) * sectionGain

                let noteIndex = Int(beatPosition / 2)
                let syllable = time - Double(noteIndex) * 2 * beat
                let arc = min(1, syllable * 17) * min(1, max(0, 2 * beat - syllable) * 7)
                let vibrato = 0.31 * sin(tau * 5.3 * syllable)
                let note = vocalFrequencies[(noteIndex + (deck == .a ? 0 : 4)) % melody.count]
                let angle = tau * note * syllable + vibrato
                let vowel = 0.48 + 0.4 * sin(2.4 * syllable)
                let voice = (0.44 * sin(angle) + (0.19 + 0.11 * vowel) * sin(angle * 2)
                             + 0.13 * sin(angle * 3) + 0.075 * sin(angle * 4) * vowel
                             + white * 0.017) * arc * (0.18 + sectionGain * 0.30)
                let fade = min(1, time * 10, (duration - time) * 1.5)
                let stereo = (hat + pad * 0.18) * 0.55
                mix[0][i] = Float((instrumental + voice + stereo) * fade)
                mix[1][i] = Float((instrumental + voice - stereo) * fade)
                isolated[0][i] = Float((deck == .a ? voice : instrumental + stereo) * fade)
                isolated[1][i] = Float((deck == .a ? voice : instrumental - stereo) * fade)

                let bin = min(waveform.count - 1, (start + i) * waveform.count / frames)
                waveform[bin] = max(waveform[bin], abs(mix[0][i]), abs(mix[1][i]))
                stemWaveform[bin] = max(stemWaveform[bin], abs(isolated[0][i]), abs(isolated[1][i]))
            }
            try writer.write(from: buffer)
            try stemWriter.write(from: stemBuffer)
        }
        return (waveform, stemWaveform)
    }
}
