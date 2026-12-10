import Accelerate
import AVFoundation
import Foundation

enum TrackAnalyzer {
    private static let fftSize = 2_048
    private static let hop = 256
    private static let analysisRate = AudioFiles.sampleRate / 4
    private static let hopTime = Double(hop) / analysisRate

    private struct Feature {
        var onset: Double
        var energy: Double
        var chroma: [Double]
    }

    static func analyze(_ url: URL) throws -> TrackAnalysis {
        let (duration, waveform, samples) = try readAudio(url, collectMono: true)
        let frames = try spectralFeatures(samples)
        let tempo = detectTempo(frames.map(\.onset))
        var totalChroma = [Double](repeating: 0, count: 12)
        for frame in frames {
            for note in 0..<12 { totalChroma[note] += frame.chroma[note] }
        }

        return TrackAnalysis(duration: duration, waveform: waveform, bpm: tempo?.bpm,
                             beatOffset: tempo?.offset ?? 0, key: detectKey(totalChroma),
                             sections: structure(frames, duration: duration, bpm: tempo?.bpm, offset: tempo?.offset ?? 0))
    }

    static func waveform(_ url: URL) throws -> [Float] {
        try readAudio(url, collectMono: false).1
    }

    private static func readAudio(_ url: URL, collectMono: Bool) throws -> (Double, [Float], [Float]) {
        let file = try AVAudioFile(forReading: url)
        let length = file.length
        guard length > 0, file.processingFormat.channelCount == 2,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AudioFiles.chunk)
        else { throw StudioError.unreadableAudio }

        let duration = Double(length) / file.processingFormat.sampleRate
        let bins = min(768, max(64, Int(duration * 10)))
        var waveform = [Float](repeating: 0, count: bins)
        var samples: [Float] = []
        let weights = [Float](repeating: 0.125, count: 4)
        let capacity = collectMono ? Int(buffer.frameCapacity) : 0
        var summed = [Float](repeating: 0, count: capacity)
        var downsampled = [Float](repeating: 0, count: capacity / 4)
        if collectMono { samples.reserveCapacity(Int(length / 4) + 1) }
        while file.framePosition < length {
            try Task.checkCancellation()
            let position = file.framePosition
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            let left = channels[0]
            let right = channels[1]
            let count = Int(buffer.frameLength)
            var start = 0
            while start < count {
                let frame = position + Int64(start)
                let bin = Int(frame * Int64(bins) / length)
                let boundary = (Int64(bin + 1) * length + Int64(bins - 1)) / Int64(bins)
                // Keep each four-frame group in the bin of its first sample.
                let end = min(count, start + ((Int(boundary - frame) + 3) / 4) * 4)
                var leftPeak: Float = 0
                var rightPeak: Float = 0
                vDSP_maxmgv(left + start, 1, &leftPeak, vDSP_Length(end - start))
                vDSP_maxmgv(right + start, 1, &rightPeak, vDSP_Length(end - start))
                waveform[bin] = max(waveform[bin], leftPeak, rightPeak)
                start = end
            }
            guard collectMono else { continue }
            let groups = count / 4
            if groups > 0 {
                vDSP_vadd(left, 1, right, 1, &summed, 1, vDSP_Length(groups * 4))
                vDSP_desamp(summed, 4, weights, &downsampled, vDSP_Length(groups), 4)
                samples.append(contentsOf: downsampled.prefix(groups))
            }
            if groups * 4 < count {
                var mono: Float = 0
                for index in (groups * 4)..<count { mono += (left[index] + right[index]) * 0.125 }
                samples.append(mono)
            }
        }
        return (duration, waveform, samples)
    }

    private static func spectralFeatures(_ samples: [Float]) throws -> [Feature] {
        guard samples.count >= fftSize,
              let setup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))
        else { return [] }
        defer { vDSP_destroy_fftsetup(setup) }

        let half = fftSize / 2
        let firstBin = 4
        let maxBin = Int(3_500 * Double(fftSize) / analysisRate)
        let binCount = maxBin - firstBin
        let resolution = analysisRate / Double(fftSize)
        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        var windowed = window
        var real = [Float](repeating: 0, count: half)
        var imaginary = real
        var previous = [Double](repeating: 0, count: binCount)
        var power = [Float](repeating: 0, count: half)
        var powerDouble = [Double](repeating: 0, count: binCount)
        var magnitude = powerDouble
        var scaled = powerDouble
        var logMagnitude = powerDouble
        var magnitudeScale = 0.28
        var vectorLength = Int32(binCount)
        var features: [Feature] = []
        features.reserveCapacity(1 + (samples.count - fftSize) / hop)

        try samples.withUnsafeBufferPointer { source in
            for start in stride(from: 0, through: samples.count - fftSize, by: hop) {
                if features.count % 64 == 0 { try Task.checkCancellation() }
                vDSP_vmul(source.baseAddress! + start, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
                real.withUnsafeMutableBufferPointer { realValues in
                    imaginary.withUnsafeMutableBufferPointer { imaginaryValues in
                        var split = DSPSplitComplex(realp: realValues.baseAddress!, imagp: imaginaryValues.baseAddress!)
                        windowed.withUnsafeBufferPointer { input in
                            input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                                vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                            }
                        }
                        vDSP_fft_zrip(setup, &split, 1, 11, FFTDirection(FFT_FORWARD))
                        vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
                    }
                }

                var flux = 0.0
                var chroma = [Double](repeating: 0, count: 12)
                var maximum: Float = 0
                power.withUnsafeBufferPointer { values in
                    let first = values.baseAddress! + firstBin
                    vDSP_maxv(first, 1, &maximum, vDSP_Length(binCount))
                    vDSP_vspdp(first, 1, &powerDouble, 1, vDSP_Length(binCount))
                }
                vvsqrt(&magnitude, powerDouble, &vectorLength)
                vDSP_vsmulD(magnitude, 1, &magnitudeScale, &scaled, 1, vDSP_Length(binCount))
                vvlog1p(&logMagnitude, scaled, &vectorLength)
                for i in firstBin..<maxBin {
                    let index = i - firstBin
                    let value = logMagnitude[index]
                    flux += max(0, value - previous[index]) * (i < 35 ? 2.8 : 0.85)
                    previous[index] = value

                    guard i >= 9, power[i] > maximum * 0.008,
                          power[i] > power[i - 1], power[i] >= power[i + 1] else { continue }
                    let a = log(max(1e-12, Double(power[i - 1])))
                    let b = log(max(1e-12, Double(power[i])))
                    let c = log(max(1e-12, Double(power[i + 1])))
                    let curvature = a - 2 * b + c
                    let delta = abs(curvature) > 1e-9 ? 0.5 * (a - c) / curvature : 0
                    let frequency = (Double(i) + delta) * resolution
                    let midi = 69 + 12 * log2(frequency / 440)
                    let nearest = midi.rounded()
                    let note = (Int(nearest) % 12 + 12) % 12
                    let tuningWeight = 1 - 0.75 * abs(nearest - midi)
                    chroma[note] += pow(magnitude[index], 0.8) * tuningWeight * (i < 52 ? 1.55 : 1)
                }
                var rms: Float = 0
                vDSP_rmsqv(windowed, 1, &rms, vDSP_Length(fftSize))
                features.append(Feature(onset: flux, energy: Double(rms), chroma: chroma))
            }
        }
        return features
    }

    private static func detectTempo(_ flux: [Double]) -> (bpm: Double, offset: Double)? {
        guard flux.count > 180 else { return nil }
        var onsets = Array(repeating: 0.0, count: flux.count)
        for i in 1..<(flux.count - 1) {
            let range = max(0, i - 8)..<min(flux.count, i + 9)
            let local = flux[range].reduce(0, +) / Double(range.count)
            onsets[i] = max(0, flux[i] - local * 0.95)
        }
        guard (onsets.max() ?? 0) > 0.05 else { return nil }

        let maxLag = Int(60 / (53 * hopTime))
        var scores = Array(repeating: 0.0, count: maxLag + 2)
        onsets.withUnsafeBufferPointer { values in
            let head = values.baseAddress!
            for lag in 2...maxLag + 1 {
                let tail = head + lag
                let count = vDSP_Length(values.count - lag)
                var paired = 0.0
                var left = 0.0
                var right = 0.0
                vDSP_dotprD(tail, 1, head, 1, &paired, count)
                vDSP_svesqD(tail, 1, &left, count)
                vDSP_svesqD(head, 1, &right, count)
                scores[lag] = paired / max(1e-12, sqrt(left * right))
            }
        }

        let minLag = Int(60 / (195 * hopTime))
        var bestLag = minLag
        var bestScore = 0.0
        for lag in minLag...maxLag where scores[lag] >= scores[lag - 1] && scores[lag] >= scores[lag + 1] {
            let bpm = 60 / (Double(lag) * hopTime)
            let prior = exp(-0.21 * pow(log2(bpm / 112), 2))
            let harmonic = lag * 2 <= maxLag ? scores[lag * 2] : 0
            let score = (scores[lag] + 0.18 * harmonic) * prior
            if score > bestScore {
                bestLag = lag
                bestScore = score
            }
        }
        guard bestScore > 0.14 else { return nil }
        let a = scores[bestLag - 1], b = scores[bestLag], c = scores[bestLag + 1]
        let curvature = a - 2 * b + c
        let fraction = abs(curvature) > 1e-9 ? 0.5 * (a - c) / curvature : 0
        let period = (Double(bestLag) + fraction) * hopTime

        var phases = [Double](repeating: 0, count: 48)
        let windowCenter = Double(fftSize / 2) / analysisRate
        for i in 2..<(onsets.count - 2) where onsets[i] >= onsets[i - 1] && onsets[i] > onsets[i + 1] {
            let time = Double(i) * hopTime + windowCenter
            let position = time.truncatingRemainder(dividingBy: period) / period * Double(phases.count)
            let bin = Int(position) % phases.count
            for delta in -2...2 {
                phases[(bin + delta + phases.count) % phases.count] += onsets[i] * Double(3 - abs(delta))
            }
        }
        let phase = phases.indices.max(by: { phases[$0] < phases[$1] }) ?? 0
        return ((60 / period * 10).rounded() / 10, period * (Double(phase) + 0.5) / Double(phases.count))
    }

    private static func detectKey(_ chroma: [Double]) -> MusicalKey? {
        guard chroma.reduce(0, +) > 1 else { return nil }
        let major = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
        let minor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
        let mean = chroma.reduce(0, +) / 12
        let centered = chroma.map { $0 - mean }
        let chromaNorm = sqrt(centered.reduce(0) { $0 + $1 * $1 })
        guard chromaNorm > 0 else { return nil }

        var bestKey: MusicalKey?
        var bestScore = 0.30
        for key in MusicalKey.all {
            let profile = key.minor ? minor : major
            let average = profile.reduce(0, +) / 12
            var dot = 0.0
            var norm = 0.0
            for i in 0..<12 {
                let value = profile[i] - average
                dot += centered[(i + key.tonic) % 12] * value
                norm += value * value
            }
            let score = dot / (sqrt(norm) * chromaNorm)
            if score > bestScore {
                bestScore = score
                bestKey = key
            }
        }
        return bestKey
    }

    private static func structure(_ frames: [Feature], duration: Double, bpm: Double?, offset: Double) -> [SongSection] {
        guard duration >= 12, !frames.isEmpty else {
            return [SongSection(kind: .verse, start: 0, end: duration)]
        }
        let blockLength = bpm.map { 16 * 60 / $0 } ?? 9
        var boundaries = [0.0]
        var cursor = offset + blockLength
        while cursor < duration - blockLength * 0.42 {
            boundaries.append(cursor)
            cursor += blockLength
        }
        boundaries.append(duration)

        var energies: [Double] = []
        var descriptors: [[Double]] = []
        for i in 0..<(boundaries.count - 1) {
            let start = min(frames.count - 1, Int(boundaries[i] / hopTime))
            let end = min(frames.count, max(start + 1, Int(boundaries[i + 1] / hopTime)))
            let block = frames[start..<end]
            energies.append(block.reduce(0) { $0 + $1.energy } / Double(block.count))
            var chroma = [Double](repeating: 0, count: 12)
            for frame in block {
                for note in 0..<12 { chroma[note] += frame.chroma[note] }
            }
            let norm = sqrt(chroma.reduce(0) { $0 + $1 * $1 })
            descriptors.append(chroma.map { $0 / max(1e-9, norm) })
        }

        let median = energies.sorted()[energies.count / 2]
        let count = energies.count
        return (0..<count).map { i in
            let energy = energies[i]
            let repeated = descriptors.indices.contains { other in
                guard abs(i - other) >= 2, other > 0, other < count - 1,
                      energy >= median * 0.94, energies[other] >= median * 0.94 else { return false }
                let similarity = zip(descriptors[i], descriptors[other]).reduce(0) { $0 + $1.0 * $1.1 }
                return similarity > 0.91
            }
            let kind: SectionKind
            if i == 0 && count >= 3 && energy < median * 1.08 { kind = .intro }
            else if i == count - 1 && count >= 4 && energy < median * 0.83 { kind = .outro }
            else if energy < median * 0.63 { kind = .breakSection }
            else if repeated { kind = .chorus }
            else { kind = .verse }
            return SongSection(kind: kind, start: boundaries[i], end: boundaries[i + 1])
        }
    }
}
