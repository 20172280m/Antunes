import Foundation
import os

/// Motion covers on disk, and what is known about the albums that have none.
/// Lookups run in the background; until one succeeds the still cover shows.
@MainActor
final class MotionCoverStore {
    static let shared = MotionCoverStore()
    private static let logger = Logger(subsystem: "sb.moe.kumone", category: "MotionCover")

    struct Entry: Codable, Equatable {
        /// File name of the video; nil when the album has no motion artwork
        /// or was not found (`matched`).
        var file: String?
        var matched: Bool
        var checkedAt: Date
    }

    enum Failure: Error { case badResponse, unusablePlaylist, tooLarge }

    enum LoadProgress: Equatable, Sendable {
        case searching
        case downloading(Double)
    }

    nonisolated static let maximumBytes: Int64 = 300 * 1024 * 1024
    nonisolated static let maximumFileBytes: Int64 = 30 * 1024 * 1024
    private static let noVideoLifetime: TimeInterval = 7 * 86_400
    private static let unmatchedLifetime: TimeInterval = 86_400
    private static let failureLifetime: TimeInterval = 5 * 60

    private let directory: URL
    private let fetcher: MotionCoverFetcher
    private let now: () -> Date
    private var entries: [String: Entry]
    /// Network failures are only held for a while, and never saved.
    private var failures: [String: Date] = [:]
    private var inflight: [String: Task<URL?, Error>] = [:]
    private var progressListeners: [String: [UUID: @MainActor @Sendable (LoadProgress) -> Void]] = [:]
    private var latestProgress: [String: LoadProgress] = [:]
    private var generation = 0

    init(directory: URL = KumonePaths.motionCovers, fetcher: MotionCoverFetcher = .init(), now: @escaping () -> Date = Date.init) {
        self.directory = directory
        self.fetcher = fetcher
        self.now = now
        entries = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: Self.index(in: directory)))) ?? [:]
    }

    private static func index(in directory: URL) -> URL { directory.appendingPathComponent("index.json") }

    /// One key for every song of an album; nil when the album is unknown.
    static func albumKey(_ track: Track) -> String? {
        let album = RecordingMatcher.normalized(track.album.name)
        guard !album.isEmpty, let artist = track.artists.first.map({ RecordingArtistName.key($0.name) }), !artist.isEmpty else { return nil }
        return "\(artist)|\(album)"
    }

    /// A song that was not found says nothing about the rest of its album.
    private static func songKey(_ track: Track, album: String) -> String {
        "\(album)|\(RecordingMatcher.normalized(track.name))"
    }

    /// The saved video, without waiting.
    func cached(for track: Track) -> URL? {
        guard let key = Self.albumKey(track), let file = entries[key]?.file else { return nil }
        let url = directory.appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The video for the song's album, matched and downloaded when needed.
    func video(
        for track: Track,
        onProgress: (@MainActor @Sendable (LoadProgress) -> Void)? = nil
    ) async -> URL? {
        guard let album = Self.albumKey(track) else { return nil }
        if let url = cached(for: track) {
            try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: url.path)
            return url
        }
        let song = Self.songKey(track, album: album)
        if isCurrent(entries[album]) || isCurrent(entries[song]) { return nil }
        if let failed = failures[song], now().timeIntervalSince(failed) < Self.failureLifetime { return nil }

        let listenerID = UUID()
        if let onProgress {
            progressListeners[song, default: [:]][listenerID] = onProgress
            if let existing = latestProgress[song] {
                onProgress(existing)
            } else {
                onProgress(.searching)
            }
        }
        defer {
            progressListeners[song]?[listenerID] = nil
            if progressListeners[song]?.isEmpty == true {
                progressListeners[song] = nil
            }
        }

        // Not tied to the caller: skipping on quickly must not throw away a
        // lookup that the next song of the album would start again.
        let task = inflight[song] ?? Task { try await self.load(track, album: album, song: song) }
        inflight[song] = task
        defer {
            if inflight[song] == task {
                inflight[song] = nil
                latestProgress[song] = nil
            }
        }
        do {
            return try await task.value
        } catch {
            failures[song] = now()
            Self.logger.warning("动态封面查找失败：\(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func reportProgress(_ progress: LoadProgress, for song: String) {
        latestProgress[song] = progress
        guard let listeners = progressListeners[song]?.values else { return }
        for listener in listeners {
            listener(progress)
        }
    }

    private func load(_ track: Track, album: String, song: String) async throws -> URL? {
        let started = generation
        reportProgress(.searching, for: song)
        switch try await fetcher.find(track) {
        case .video(let albumID, let playlist):
            let name = "\(albumID).mp4"
            let url = directory.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) {
                reportProgress(.downloading(0), for: song)
                try await fetcher.download(playlist, to: url) { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        self?.reportProgress(.downloading(fraction), for: song)
                    }
                }
            }
            // Cleared meanwhile: leave nothing behind.
            guard generation == started else {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            entries[album] = Entry(file: name, matched: true, checkedAt: now())
            trim(keeping: name)
            save()
            Self.logger.info("已匹配动态封面（Apple Music 专辑 \(albumID, privacy: .public)）")
            return url
        case .noVideo:
            guard generation == started else { return nil }
            entries[album] = Entry(file: nil, matched: true, checkedAt: now())
        case .unmatched:
            guard generation == started else { return nil }
            entries[song] = Entry(file: nil, matched: false, checkedAt: now())
        }
        save()
        return nil
    }

    private func isCurrent(_ entry: Entry?) -> Bool {
        guard let entry, entry.file == nil else { return false }
        return now().timeIntervalSince(entry.checkedAt) < (entry.matched ? Self.noVideoLifetime : Self.unmatchedLifetime)
    }

    func clear() {
        generation += 1
        entries = [:]
        failures = [:]
        try? FileManager.default.removeItem(at: directory)
    }

    private func save() {
        entries = entries.filter { $0.value.file != nil || isCurrent($0.value) }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: Self.index(in: directory), options: .atomic)
    }

    /// Drops the videos unused for longest once the folder outgrows its limit.
    private func trim(keeping current: String) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? [])
            .filter { $0.pathExtension == "mp4" }
            .compactMap { url in (try? url.resourceValues(forKeys: keys)).map {
                (url: url, size: Int64($0.fileSize ?? 0), used: $0.contentModificationDate ?? .distantPast)
            } }
        var total = files.reduce(0) { $0 + $1.size }
        for file in files.sorted(by: { $0.used < $1.used }) where total > Self.maximumBytes && file.url.lastPathComponent != current {
            try? FileManager.default.removeItem(at: file.url)
            entries = entries.filter { $0.value.file != file.url.lastPathComponent }
            total -= file.size
        }
    }
}

/// The network side of motion covers.
struct MotionCoverFetcher: Sendable {
    /// Apple answers a desktop browser with the full page.
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    private static let storefront = Storefront()

    /// Apple redirects other regions' pages to the visitor's own storefront,
    /// dropping the search; the redirect tells which one to ask instead.
    actor Storefront {
        private(set) var code = "cn"
        func learn(_ code: String) { self.code = code }
    }

    let session: URLSession

    init(session: URLSession = MotionCoverFetcher.defaultSession) { self.session = session }

    static let defaultSession: URLSession = {
        // Pages are parsed once and the result is kept, so nothing is cached
        // here; no cookies either, the pages are public.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 120
        configuration.allowsConstrainedNetworkAccess = false
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        return URLSession(configuration: configuration)
    }()

    func find(_ track: Track) async throws -> MotionCoverMatcher.Outcome {
        try await MotionCoverMatcher(
            searchPage: { term in
                try await page("search", query: [URLQueryItem(name: "term", value: term)])
            },
            albumPage: { id in try await page("album/\(id)") }
        ).find(track)
    }

    private func page(_ path: String, query: [URLQueryItem] = []) async throws -> String {
        for _ in 0..<2 {
            let code = await Self.storefront.code
            var address = URLComponents(string: "https://music.apple.com/\(code)/\(path)")!
            if !query.isEmpty { address.queryItems = query }
            let (data, response) = try await session.data(from: address.url!)
            guard let http = response as? HTTPURLResponse else { throw MotionCoverStore.Failure.badResponse }
            if http.statusCode == 404 { return "" }
            guard (200..<300).contains(http.statusCode) else { throw MotionCoverStore.Failure.badResponse }
            if let landed = Self.storefrontCode(in: http.url), landed != code {
                await Self.storefront.learn(landed)
                continue
            }
            return String(decoding: data, as: UTF8.self)
        }
        throw MotionCoverStore.Failure.badResponse
    }

    static func storefrontCode(in url: URL?) -> String? {
        guard let code = url?.pathComponents.dropFirst().first, code.count == 2,
              code.allSatisfy({ $0.isASCII && $0.isLowercase }) else { return nil }
        return code
    }

    func download(
        _ master: URL,
        to destination: URL,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        guard let variant = MotionCoverPlaylist.variant(in: try await text(master), at: master),
              let media = MotionCoverPlaylist.mediaFile(in: try await text(variant), at: variant) else {
            throw MotionCoverStore.Failure.unusablePlaylist
        }
        guard media.length <= MotionCoverStore.maximumFileBytes else { throw MotionCoverStore.Failure.tooLarge }
        let file: URL
        let response: URLResponse
        if let onProgress {
            (file, response) = try await downloadWithProgress(
                from: media.url,
                expectedBytes: media.length,
                onProgress: onProgress
            )
        } else {
            (file, response) = try await session.download(from: media.url)
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value
        guard (response as? HTTPURLResponse)?.statusCode == 200, size == media.length else { throw MotionCoverStore.Failure.badResponse }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: file, to: destination)
    }

    private func downloadWithProgress(
        from url: URL,
        expectedBytes: Int64,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> (URL, URLResponse) {
        let delegate = MotionCoverDownloadDelegate(expectedBytes: expectedBytes, onProgress: onProgress)
        let delegateSession = URLSession(configuration: session.configuration, delegate: delegate, delegateQueue: nil)
        defer { delegateSession.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.continuation = continuation
                let task = delegateSession.downloadTask(with: url)
                delegate.task = task
                task.resume()
            }
        } onCancel: {
            delegate.task?.cancel()
        }
    }

    private func text(_ url: URL) async throws -> String {
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MotionCoverStore.Failure.badResponse }
        return String(decoding: data, as: UTF8.self)
    }
}

private final class MotionCoverDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let expectedBytes: Int64
    private let onProgress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var lastReported = -0.05
    var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    weak var task: URLSessionDownloadTask?

    init(expectedBytes: Int64, onProgress: @escaping @Sendable (Double) -> Void) {
        self.expectedBytes = max(expectedBytes, 1)
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedBytes
        let fraction = min(max(Double(totalBytesWritten) / Double(max(total, 1)), 0), 1)
        lock.lock()
        let shouldReport = fraction - lastReported >= 0.03 || fraction >= 1
        if shouldReport { lastReported = fraction }
        lock.unlock()
        if shouldReport { onProgress(fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let response = downloadTask.response else {
            finish(with: .failure(MotionCoverStore.Failure.badResponse))
            return
        }
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("motion-\(UUID().uuidString).tmp")
        do {
            try? FileManager.default.removeItem(at: staging)
            try FileManager.default.moveItem(at: location, to: staging)
            finish(with: .success((staging, response)))
        } catch {
            finish(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(with: .failure(error))
        }
    }

    private func finish(with result: Result<(URL, URLResponse), Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: result)
    }
}
