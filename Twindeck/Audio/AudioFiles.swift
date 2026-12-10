import AVFoundation
import Darwin
import Foundation

enum StudioError: LocalizedError {
    case unreadableAudio
    case renderFailed
    case missingTool(String)
    case commandFailed(String)
    case invalidLink
    case missingStem

    var errorDescription: String? {
        switch self {
        case .unreadableAudio: "This audio file could not be decoded."
        case .renderFailed: "The audio engine could not finish rendering."
        case .missingTool(let name): "\(name) is unavailable. Run Scripts/setup-tools.sh, then try again."
        case .commandFailed(let message): message
        case .invalidLink: "Paste a YouTube Music or YouTube track link."
        case .missingStem: "Demucs did not return the requested stem."
        }
    }
}

enum AudioFiles {
    static let sampleRate = 44_100.0
    static let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
    static let chunk: AVAudioFrameCount = 8_192
    private static let scratchRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("Twindeck", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)

    static func scratch() throws -> URL {
        let folder = scratchRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func discardScratch() {
        try? FileManager.default.removeItem(at: scratchRoot)
    }

    static func hasPlaybackFormat(_ url: URL) throws -> Bool {
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0 else { throw StudioError.unreadableAudio }
        let diskFormat = file.fileFormat
        return diskFormat.commonFormat == .pcmFormatFloat32
            && diskFormat.sampleRate == sampleRate && diskFormat.channelCount == format.channelCount
    }

    static func snapshot(_ input: URL, to output: URL) throws {
        if input.pathExtension.lowercased() == "wav", try hasPlaybackFormat(input) {
            let cloned = input.withUnsafeFileSystemRepresentation { source in
                output.withUnsafeFileSystemRepresentation { destination in
                    clonefile(source, destination, 0) == 0
                }
            }
            if !cloned { try FileManager.default.copyItem(at: input, to: output) }
        } else {
            try normalize(input, to: output)
        }
    }

    static func sessionAudio(_ input: URL, moving: Bool = false) throws -> PreparedAudio {
        let output = scratchRoot.appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        let files = FileManager.default
        try files.createDirectory(at: scratchRoot, withIntermediateDirectories: true)
        if moving {
            try files.moveItem(at: input, to: output)
        } else {
            try linkOrCopy(input, to: output)
        }
        return PreparedAudio(output, ownsFile: true)
    }

    static func linkOrCopy(_ input: URL, to output: URL) throws {
        let files = FileManager.default
        do { try files.linkItem(at: input, to: output) }
        catch { try files.copyItem(at: input, to: output) }
    }

    static func normalize(_ input: URL, to output: URL) throws {
        let reader = try AVAudioFile(forReading: input)
        guard reader.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: chunk)
        else { throw StudioError.unreadableAudio }

        let writer = try AVAudioFile(forWriting: output, settings: format.settings)
        let source = reader.processingFormat
        if source == format {
            while reader.framePosition < reader.length {
                try Task.checkCancellation()
                try reader.read(into: buffer)
                guard buffer.frameLength > 0 else { break }
                try writer.write(from: buffer)
            }
            return
        }

        guard let converter = AVAudioConverter(from: source, to: format),
              let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk)
        else { throw StudioError.unreadableAudio }
        converter.downmix = true
        if source.channelCount == 1 { converter.channelMap = [0, 0] }

        var readFailure: Error?
        while true {
            try Task.checkCancellation()
            converted.frameLength = 0
            var conversionFailure: NSError?
            let status = converter.convert(to: converted, error: &conversionFailure) { packets, status in
                let remaining = reader.length - reader.framePosition
                guard remaining > 0 else {
                    status.pointee = .endOfStream
                    return nil
                }
                do {
                    try reader.read(into: buffer, frameCount: AVAudioFrameCount(min(remaining, Int64(min(packets, chunk)))))
                    status.pointee = buffer.frameLength == 0 ? .endOfStream : .haveData
                    return buffer.frameLength == 0 ? nil : buffer
                } catch {
                    readFailure = error
                    status.pointee = .endOfStream
                    return nil
                }
            }
            if let failure = readFailure ?? conversionFailure { throw failure }
            if converted.frameLength > 0 { try writer.write(from: converted) }
            if status == .endOfStream { break }
            if status == .error { throw StudioError.unreadableAudio }
        }
        guard writer.length > 0 else { throw StudioError.unreadableAudio }
    }

    static func frames(_ seconds: Double) -> AVAudioFramePosition {
        AVAudioFramePosition((seconds * sampleRate).rounded())
    }
}
