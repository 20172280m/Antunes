import Combine
import Foundation

/// A track stored inside a user-created local aggregated playlist, preserving cross-platform origin.
struct LocalPlaylistEntry: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let originPlatform: MusicPlatform
    let track: Track
    let qqMid: String?
    let qqMediaMid: String?
    let addedAt: Date

    @MainActor
    static func capture(track: Track) -> LocalPlaylistEntry {
        let origin = CrossPlatformTrackMatcher.originPlatform(for: track)
        var meta: QQMusicAuth.TrackMeta?
        if origin == .qq {
            meta = QQMusicAuth.shared.trackMeta(for: track.id)
        }
        let key = "\(origin.rawValue):\(track.id):\(meta?.mid ?? "")"
        return LocalPlaylistEntry(
            id: key,
            originPlatform: origin,
            track: track,
            qqMid: meta?.mid,
            qqMediaMid: meta?.mediaMid,
            addedAt: Date()
        )
    }

    @MainActor
    func hydratePlaybackMetadata() {
        if originPlatform == .qq, let qqMid, !qqMid.isEmpty {
            QQMusicAuth.shared.registerTrack(id: track.id, mid: qqMid, mediaMid: qqMediaMid ?? qqMid)
        }
    }
}

struct LocalPlaylist: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var name: String
    var description: String
    var createdAt: Date
    var updatedAt: Date
    var deleted: Bool
    var entries: [LocalPlaylistEntry]
    // 旧歌单缺少这些字段时仍使用曲目封面，并留在本地聚合分组。
    var inCreated: Bool?
    var coverJPEG: Data?
    var coverRevision: UUID?

    var automaticCoverURL: URL? {
        entries.lazy.compactMap { $0.track.album.picUrl?.resizedImageURL(800) }.first
    }

    var activeTracks: [Track] { entries.map(\.track) }
    var coverURL: URL? {
        guard let coverJPEG, let coverRevision else { return automaticCoverURL }
        let dir = KumonePaths.imageCache.appendingPathComponent("LocalPlaylistCovers", isDirectory: true)
        let url = dir.appendingPathComponent(coverRevision.uuidString + ".jpg")
        if !FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try coverJPEG.write(to: url, options: .atomic)
            } catch { return automaticCoverURL }
        }
        return url
    }
}

/// Manages local cross-platform aggregated playlists with iCloud Drive sync support via SyncService.
@MainActor
final class LocalPlaylistStore: ObservableObject {
    static let shared = LocalPlaylistStore()

    @Published private(set) var allPlaylists: [LocalPlaylist] = []
    let syncChanges = PassthroughSubject<Void, Never>()

    var playlists: [LocalPlaylist] {
        allPlaylists.filter { !$0.deleted }
    }

    private let fileURL: URL

    private init() {
        let dir = KumonePaths.applicationSupport
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("local-playlists.v1.json")
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([LocalPlaylist].self, from: data) else {
            return
        }
        allPlaylists = decoded
        hydrateAllTracks()
    }

    private func persist(notifySync: Bool = true) {
        if let data = try? JSONEncoder().encode(allPlaylists) {
            try? data.write(to: fileURL, options: .atomic)
        }
        if notifySync {
            syncChanges.send(())
        }
    }

    private func hydrateAllTracks() {
        for playlist in allPlaylists where !playlist.deleted {
            for entry in playlist.entries {
                entry.hydratePlaybackMetadata()
            }
        }
    }

    func playlist(id: String) -> LocalPlaylist? {
        allPlaylists.first { $0.id == id && !$0.deleted }
    }

    @discardableResult
    func createPlaylist(name: String, description: String = "", initialTracks: [Track] = []) -> LocalPlaylist {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        let entries = deduplicatedEntries(for: initialTracks)
        let created = LocalPlaylist(
            id: UUID().uuidString,
            name: trimmed.isEmpty ? "本地聚合歌单" : trimmed,
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: now,
            updatedAt: now,
            deleted: false,
            entries: entries
        )
        allPlaylists.insert(created, at: 0)
        persist()
        return created
    }

    func renamePlaylist(id: String, name: String, description: String? = nil) {
        guard let idx = allPlaylists.firstIndex(where: { $0.id == id && !$0.deleted }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        allPlaylists[idx].name = trimmed
        if let description {
            allPlaylists[idx].description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        allPlaylists[idx].updatedAt = Date()
        persist()
    }

    func updateDetails(id: String, name: String, description: String, jpeg: Data?, inCreated: Bool) throws {
        guard let index = allPlaylists.firstIndex(where: { $0.id == id && !$0.deleted }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        var updated = allPlaylists
        updated[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated[index].description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        updated[index].inCreated = inCreated
        if jpeg != updated[index].coverJPEG {
            updated[index].coverJPEG = jpeg
            updated[index].coverRevision = jpeg == nil ? nil : UUID()
        }
        updated[index].updatedAt = Date()
        try JSONEncoder().encode(updated).write(to: fileURL, options: .atomic)
        allPlaylists = updated
        syncChanges.send(())
    }

    func setInCreated(id: String, inCreated: Bool) {
        guard let index = allPlaylists.firstIndex(where: { $0.id == id && !$0.deleted }) else { return }
        guard allPlaylists[index].inCreated != inCreated else { return }
        allPlaylists[index].inCreated = inCreated
        allPlaylists[index].updatedAt = Date()
        persist()
    }

    func deletePlaylist(id: String) {
        guard let idx = allPlaylists.firstIndex(where: { $0.id == id && !$0.deleted }) else { return }
        allPlaylists[idx].deleted = true
        allPlaylists[idx].coverJPEG = nil
        allPlaylists[idx].coverRevision = nil
        allPlaylists[idx].entries = []
        allPlaylists[idx].updatedAt = Date()
        persist()
    }

    func addTracks(_ tracks: [Track], to playlistID: String) {
        guard let idx = allPlaylists.firstIndex(where: { $0.id == playlistID && !$0.deleted }) else { return }
        var existingIDs = Set(allPlaylists[idx].entries.map(\.id))
        var appended = false
        for track in tracks {
            let entry = LocalPlaylistEntry.capture(track: track)
            if existingIDs.insert(entry.id).inserted {
                allPlaylists[idx].entries.append(entry)
                appended = true
            }
        }
        guard appended else { return }
        allPlaylists[idx].updatedAt = Date()
        persist()
    }

    func removeEntry(id entryID: String, from playlistID: String) {
        guard let idx = allPlaylists.firstIndex(where: { $0.id == playlistID && !$0.deleted }) else { return }
        let before = allPlaylists[idx].entries.count
        allPlaylists[idx].entries.removeAll { $0.id == entryID }
        guard allPlaylists[idx].entries.count != before else { return }
        allPlaylists[idx].updatedAt = Date()
        persist()
    }

    func removeTrack(_ track: Track, from playlistID: String) {
        let origin = CrossPlatformTrackMatcher.originPlatform(for: track)
        guard let idx = allPlaylists.firstIndex(where: { $0.id == playlistID && !$0.deleted }) else { return }
        let before = allPlaylists[idx].entries.count
        allPlaylists[idx].entries.removeAll { $0.track.id == track.id && $0.originPlatform == origin }
        guard allPlaylists[idx].entries.count != before else { return }
        allPlaylists[idx].updatedAt = Date()
        persist()
    }

    func exportForSync() -> [LocalPlaylist] {
        allPlaylists
    }

    func mergeRemote(_ remoteBatches: [[LocalPlaylist]]) {
        var byID: [String: LocalPlaylist] = Dictionary(uniqueKeysWithValues: allPlaylists.map { ($0.id, $0) })
        var changed = false
        for batch in remoteBatches {
            for incoming in batch {
                if let current = byID[incoming.id] {
                    if incoming.updatedAt > current.updatedAt {
                        byID[incoming.id] = incoming
                        changed = true
                    }
                } else {
                    byID[incoming.id] = incoming
                    changed = true
                }
            }
        }
        guard changed else { return }
        allPlaylists = byID.values.sorted { $0.createdAt > $1.createdAt }
        hydrateAllTracks()
        persist(notifySync: false)
    }

    private func deduplicatedEntries(for tracks: [Track]) -> [LocalPlaylistEntry] {
        var seen = Set<String>()
        var out: [LocalPlaylistEntry] = []
        for t in tracks {
            let entry = LocalPlaylistEntry.capture(track: t)
            if seen.insert(entry.id).inserted {
                out.append(entry)
            }
        }
        return out
    }
}
