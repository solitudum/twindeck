import Foundation

struct SongResult: Decodable, Identifiable, Sendable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: String

    var url: URL { URL(string: "https://music.youtube.com/watch?v=\(id)")! }
}

struct MusicLink: Sendable {
    let id: String
    var url: URL
    var title: String?
    var artist: String?

    init(_ text: String, title: String? = nil, artist: String? = nil) throws {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: input), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host?.lowercased() else { throw StudioError.invalidLink }

        let id: String?
        if host == "youtu.be" {
            id = url.pathComponents.dropFirst().first
        } else if ["music.youtube.com", "www.youtube.com", "youtube.com", "m.youtube.com"].contains(host) {
            id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
        } else {
            id = nil
        }

        guard let id, id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil,
              let canonical = URL(string: "https://music.youtube.com/watch?v=\(id)")
        else { throw StudioError.invalidLink }
        self.id = id
        self.url = canonical
        self.title = title
        self.artist = artist
    }
}

enum SourceTools {
    private final class SearchEntry {
        let results: [SongResult]
        let expires = ContinuousClock.now.advanced(by: .seconds(300))

        init(_ results: [SongResult]) { self.results = results }
    }

    private static let searchCache: NSCache<NSString, SearchEntry> = {
        let cache = NSCache<NSString, SearchEntry>()
        cache.countLimit = 32
        return cache
    }()
    private static let separationQueue = DispatchQueue(label: "studio.twindeck.separation", qos: .userInitiated)

    private static var toolDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Twindeck/Tools", isDirectory: true)
    }

    private static var python: URL {
        toolDirectory.appendingPathComponent("venv/bin/python")
    }

    private static let systemPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    private static var path: String {
        [toolDirectory.path, systemPath, ProcessInfo.processInfo.environment["PATH"] ?? ""].joined(separator: ":")
    }

    static func search(_ query: String) async throws -> [SongResult] {
        let key = query.lowercased() as NSString
        if let entry = searchCache.object(forKey: key), entry.expires > .now { return entry.results }
        guard let script = Bundle.main.url(forResource: "music_search", withExtension: "py")
        else { throw StudioError.missingTool("YouTube Music search") }
        let output = try await run([script.path, query], tool: "YouTube Music search")
        let results = try JSONDecoder().decode([SongResult].self, from: output)
        searchCache.setObject(SearchEntry(results), forKey: key)
        return results
    }

    static func download(_ song: MusicLink, in folder: URL) async throws -> (file: URL, title: String) {
        var arguments = ["-m", "yt_dlp", "--ignore-config", "--no-playlist", "--no-simulate",
                         "--no-progress", "--socket-timeout", "20", "--retries", "1",
                         "--print", "after_move:%(title)s", "--extract-audio",
                         "--audio-format", "wav",
                         "--postprocessor-args", "ExtractAudio+ffmpeg_o:-c:a pcm_f32le -ar 44100",
                         "-o", folder.appendingPathComponent("download.%(ext)s").path]

        if let deno = locate("deno") {
            arguments += ["--js-runtimes", "deno:\(deno)"]
        } else if let node = locate("node") {
            arguments += ["--js-runtimes", "node:\(node)"]
        } else {
            throw StudioError.missingTool("A JavaScript runtime (Deno or Node.js)")
        }
        guard locate("ffmpeg") != nil else { throw StudioError.missingTool("FFmpeg") }
        arguments += ["--", song.url.absoluteString]

        let output = try await run(arguments, tool: "yt-dlp")
        let file = folder.appendingPathComponent("download.wav")
        guard FileManager.default.fileExists(atPath: file.path) else { throw StudioError.unreadableAudio }
        let title = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return (file, title.isEmpty ? "YouTube Music" : title)
    }

    static func stemName(_ deck: Deck) -> String {
        deck == .a ? "vocals.wav" : "no_vocals.wav"
    }

    static func separate(_ input: URL, in folder: URL) async throws -> URL {
        let arguments = ["-m", "demucs", "-n", "htdemucs", "-d", "cpu", "--shifts", "0",
                         "--two-stems", "vocals", "--float32", "--filename", "{stem}.{ext}",
                         "-o", folder.path, input.path]
        _ = try await run(arguments, tool: "Demucs", queue: separationQueue)
        return folder.appendingPathComponent("htdemucs", isDirectory: true)
    }

    private static func locate(_ name: String) -> String? {
        path.split(separator: ":").map { "\($0)/\(name)" }.first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
    }

    private static func run(_ arguments: [String], tool: String,
                            queue: DispatchQueue = .global(qos: .userInitiated)) async throws -> Data {
        guard FileManager.default.isExecutableFile(atPath: python.path) else { throw StudioError.missingTool(tool) }
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = path
        environment["PYTHONUTF8"] = "1"
        environment["PYTHONNOUSERSITE"] = "1"
        let command = StudioCommand()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    continuation.resume(with: Result {
                        try command.run(python, arguments: arguments, environment: environment, tool: tool)
                    })
                }
            }
        } onCancel: {
            command.cancel()
        }
    }
}

private final class StudioCommand: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func cancel() {
        lock.withLock {
            cancelled = true
            if let process, process.isRunning { process.terminate() }
        }
    }

    func run(_ executable: URL, arguments: [String], environment: [String: String], tool: String) throws -> Data {
        try lock.withLock {
            if cancelled { throw CancellationError() }
        }
        let folder = try AudioFiles.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let stdoutURL = folder.appendingPathComponent("stdout")
        let stderrURL = folder.appendingPathComponent("stderr")
        FileManager.default.createFile(atPath: stdoutURL.path, contents: nil)
        FileManager.default.createFile(atPath: stderrURL.path, contents: nil)
        let stdout = try FileHandle(forWritingTo: stdoutURL)
        defer { try? stdout.close() }
        let stderr = try FileHandle(forWritingTo: stderrURL)
        defer { try? stderr.close() }

        let current = Process()
        current.executableURL = executable
        current.arguments = arguments
        current.environment = environment
        current.standardOutput = stdout
        current.standardError = stderr
        try lock.withLock {
            guard !cancelled else { throw CancellationError() }
            try current.run()
            process = current
        }
        current.waitUntilExit()

        let wasCancelled = lock.withLock {
            process = nil
            return cancelled
        }
        if wasCancelled { throw CancellationError() }
        if current.terminationStatus != 0 {
            let diagnostic = (try? String(contentsOf: stderrURL, encoding: .utf8)) ?? ""
            if diagnostic.contains("No module named") { throw StudioError.missingTool(tool) }
            let lines = diagnostic.split(whereSeparator: \.isNewline)
            let detail = lines.last(where: { $0.hasPrefix("ERROR:") }) ?? lines.last ?? ""
            throw StudioError.commandFailed(detail.isEmpty ? "\(tool) could not finish." : "\(tool): \(detail.prefix(320))")
        }
        return try Data(contentsOf: stdoutURL)
    }
}
