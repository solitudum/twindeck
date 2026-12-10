import CryptoKit
import Foundation

enum SourceLibrary {
    enum Input: Sendable {
        case local(URL)
        case song(MusicLink)
    }

    struct Source: Sendable {
        let key: String
        let audio: PreparedAudio
        let title: String
        let analysis: TrackAnalysis
    }

    struct Stem: Sendable {
        let audio: PreparedAudio
        let waveform: [Float]
    }

    private struct SourceMetadata: Codable, Sendable {
        let title: String
        let analysis: TrackAnalysis
    }

    private static let cache = AudioDiskCache()
    private static let imports = SharedSourceWork<Source>()
    private static let separations = SharedSourceWork<[Deck: Stem]>()
    private static let originalName = "source.wav"

    static func load(_ input: Input) async throws -> Source {
        let key: String
        switch input {
        case .local(let url): key = try fileKey(url)
        case .song(let song): key = "youtube-\(song.id)"
        }

        return try await imports.value(for: key) {
            if let entry = await cache.load(SourceMetadata.self, key: key, names: [originalName]),
               let audio = entry.audio[originalName] {
                return Source(key: key, audio: audio, title: entry.metadata.title, analysis: entry.metadata.analysis)
            }

            try Task.checkCancellation()
            let folder = try AudioFiles.scratch()
            defer { try? FileManager.default.removeItem(at: folder) }
            let output = folder.appendingPathComponent(originalName)
            let title: String
            let ready: URL
            switch input {
            case .local(let url):
                try AudioFiles.snapshot(url.resolvingSymlinksInPath(), to: output)
                ready = output
                title = url.deletingPathExtension().lastPathComponent
            case .song(let song):
                let download = try await SourceTools.download(song, in: folder)
                ready = try prepare(download.file, to: output)
                title = download.title
            }

            let analysis = try TrackAnalyzer.analyze(ready)
            let audio = try AudioFiles.sessionAudio(ready, moving: true)
            try Task.checkCancellation()
            if case .local(let url) = input, (try? fileKey(url)) != key {
                return Source(key: UUID().uuidString, audio: audio, title: title, analysis: analysis)
            }
            await cache.store(SourceMetadata(title: title, analysis: analysis), key: key, audio: [originalName: audio])
            return Source(key: key, audio: audio, title: title, analysis: analysis)
        }
    }

    static func isolate(_ audio: PreparedAudio, key sourceKey: String?, deck: Deck) async throws -> Stem {
        let key = "htdemucs-4.0.1-\(try sourceKey ?? fileKey(audio.url))"
        let stems = try await separations.value(for: key) {
            let names = Deck.allCases.map(SourceTools.stemName)
            if let entry = await cache.load([String: [Float]].self, key: key, names: names),
               names.allSatisfy({ entry.metadata[$0] != nil }) {
                return Dictionary(uniqueKeysWithValues: Deck.allCases.compactMap { deck in
                    let name = SourceTools.stemName(deck)
                    guard let audio = entry.audio[name], let waveform = entry.metadata[name] else { return nil }
                    return (deck, Stem(audio: audio, waveform: waveform))
                })
            }

            try Task.checkCancellation()
            let folder = try AudioFiles.scratch()
            defer { try? FileManager.default.removeItem(at: folder) }
            let output = try await SourceTools.separate(audio.url, in: folder)
            var stems: [Deck: Stem] = [:]
            var waveforms: [String: [Float]] = [:]
            var files: [String: PreparedAudio] = [:]
            for deck in Deck.allCases {
                let name = SourceTools.stemName(deck)
                let raw = output.appendingPathComponent(name)
                guard FileManager.default.fileExists(atPath: raw.path) else { throw StudioError.missingStem }
                let ready = try prepare(raw, to: folder.appendingPathComponent(name))
                let waveform = try TrackAnalyzer.waveform(ready)
                let stem = try AudioFiles.sessionAudio(ready, moving: true)
                stems[deck] = Stem(audio: stem, waveform: waveform)
                waveforms[name] = waveform
                files[name] = stem
            }
            try Task.checkCancellation()
            await cache.store(waveforms, key: key, audio: files)
            return stems
        }
        guard let stem = stems[deck] else { throw StudioError.missingStem }
        return stem
    }

    private static func prepare(_ input: URL, to output: URL) throws -> URL {
        if try AudioFiles.hasPlaybackFormat(input) { return input }
        try AudioFiles.normalize(input, to: output)
        return output
    }

    private static func fileKey(_ url: URL) throws -> String {
        let path = url.resolvingSymlinksInPath().path
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        let identity = [path,
                        (attributes[.systemNumber] as? NSNumber)?.stringValue ?? "",
                        (attributes[.systemFileNumber] as? NSNumber)?.stringValue ?? "",
                        (attributes[.size] as? NSNumber)?.stringValue ?? "",
                        (attributes[.creationDate] as? Date)?.timeIntervalSinceReferenceDate.description ?? "",
                        (attributes[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate.description ?? ""]
        let digest = SHA256.hash(data: Data(identity.joined(separator: "\0").utf8))
        return "file-" + digest.map { String(format: "%02x", $0) }.joined()
    }
}

private actor AudioDiskCache {
    private let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("studio.twindeck.mac/Audio-v1", isDirectory: true)
    private let files = FileManager.default
    private let limit: Int64 = 2 * 1_024 * 1_024 * 1_024

    func load<Metadata: Decodable & Sendable>(_ type: Metadata.Type, key: String, names: [String])
        -> (metadata: Metadata, audio: [String: PreparedAudio])? {
        let entry = root.appendingPathComponent(key, isDirectory: true)
        guard !Task.isCancelled, files.fileExists(atPath: entry.path) else { return nil }
        do {
            let data = try Data(contentsOf: entry.appendingPathComponent("metadata.json"))
            let metadata = try JSONDecoder().decode(type, from: data)
            var audio: [String: PreparedAudio] = [:]
            for name in names {
                let file = entry.appendingPathComponent(name)
                guard try AudioFiles.hasPlaybackFormat(file) else { return nil }
                audio[name] = try AudioFiles.sessionAudio(file)
            }
            touch(entry)
            return (metadata, audio)
        } catch {
            return nil
        }
    }

    func store<Metadata: Encodable & Sendable>(_ metadata: Metadata, key: String, audio: [String: PreparedAudio]) {
        guard !Task.isCancelled else { return }
        let entry = root.appendingPathComponent(key, isDirectory: true)
        let stage = root.appendingPathComponent(".stage-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: stage) }
        do {
            let data = try JSONEncoder().encode(metadata)
            let size = try audio.values.reduce(Int64(data.count)) { total, audio in
                try total + fileSize(audio.url)
            }
            guard size <= limit else { return }
            try files.createDirectory(at: stage, withIntermediateDirectories: true)
            for (name, file) in audio {
                try AudioFiles.linkOrCopy(file.url, to: stage.appendingPathComponent(name))
            }
            try data.write(to: stage.appendingPathComponent("metadata.json"))
            if files.fileExists(atPath: entry.path) {
                _ = try files.replaceItemAt(entry, withItemAt: stage, options: .usingNewMetadataOnly)
            } else {
                try files.moveItem(at: stage, to: entry)
            }
            touch(entry)
            prune(keeping: entry)
        } catch {
            // Disk caching is optional. The session already owns its audio.
        }
    }

    private func fileSize(_ url: URL) throws -> Int64 {
        Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
    }

    private func touch(_ entry: URL) {
        try? files.setAttributes([.modificationDate: Date()], ofItemAtPath: entry.path)
    }

    private func prune(keeping latest: URL) {
        guard let entries = try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        var total: Int64 = 0
        var candidates: [(url: URL, size: Int64, used: Date)] = []
        let abandoned = Date().addingTimeInterval(-86_400)
        for entry in entries {
            let used = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if entry.lastPathComponent.hasPrefix(".stage-") {
                if used < abandoned { try? files.removeItem(at: entry) }
                continue
            }
            guard let contents = try? files.contentsOfDirectory(at: entry, includingPropertiesForKeys: [.fileSizeKey]) else { continue }
            let size = contents.reduce(Int64(0)) { $0 + ((try? fileSize($1)) ?? 0) }
            total += size
            if entry.lastPathComponent != latest.lastPathComponent { candidates.append((entry, size, used)) }
        }
        guard total > limit else { return }
        for entry in candidates.sorted(by: { $0.used < $1.used }) {
            if total <= limit { break }
            if (try? files.removeItem(at: entry.url)) != nil { total -= entry.size }
        }
    }
}

private actor SharedSourceWork<Value: Sendable> {
    private struct Job {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<Value, Error>]
    }

    private var jobs: [String: Job] = [:]

    func value(for key: String, operation: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let waiter = UUID()
        let value: Value = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else if jobs[key] != nil {
                    jobs[key]?.waiters[waiter] = continuation
                } else {
                    let id = UUID()
                    let task = Task.detached(priority: .userInitiated) {
                        let result: Result<Value, Error>
                        do { result = .success(try await operation()) }
                        catch { result = .failure(error) }
                        await self.finish(key, id: id, result: result)
                    }
                    jobs[key] = Job(id: id, task: task, waiters: [waiter: continuation])
                }
            }
        } onCancel: {
            Task { await self.cancel(key, waiter: waiter) }
        }
        try Task.checkCancellation()
        return value
    }

    private func cancel(_ key: String, waiter: UUID) {
        guard let continuation = jobs[key]?.waiters.removeValue(forKey: waiter) else { return }
        if jobs[key]?.waiters.isEmpty == true {
            jobs.removeValue(forKey: key)?.task.cancel()
        }
        continuation.resume(throwing: CancellationError())
    }

    private func finish(_ key: String, id: UUID, result: Result<Value, Error>) {
        guard jobs[key]?.id == id, let job = jobs.removeValue(forKey: key) else { return }
        for continuation in job.waiters.values { continuation.resume(with: result) }
    }
}
