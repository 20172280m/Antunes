import Foundation

/// 按账号作用域持久化本地「最近播放」与「听歌排行」记录。
/// 官方接口未提供或返回为空时，为五大平台提供按账号隔离的本地统计兜底。
@MainActor
final class LocalPlayStatsStore {
    static let shared = LocalPlayStatsStore()

    private struct Snapshot: Codable {
        struct RecentEntry: Codable {
            let track: Track
            let playedAt: TimeInterval
        }

        struct CountEntry: Codable {
            let track: Track
            var timestamps: [TimeInterval]
        }

        var recents: [RecentEntry] = []
        var counts: [Int: CountEntry] = [:]
    }

    private static let dedupeInterval: TimeInterval = 15
    private static let maxRecents = 200
    private static let maxTimestampsPerTrack = 200
    private static let weekSeconds: TimeInterval = 7 * 24 * 60 * 60

    private var cache: [String: Snapshot] = [:]

    private init() {}

    func recordPlay(track: Track, accountScope: String?) {
        let scope = normalizedScope(accountScope)
        let now = Date().timeIntervalSince1970
        var snapshot = load(scope: scope)

        snapshot.recents.removeAll { $0.track.id == track.id }
        snapshot.recents.insert(Snapshot.RecentEntry(track: track, playedAt: now), at: 0)
        if snapshot.recents.count > Self.maxRecents {
            snapshot.recents.removeLast(snapshot.recents.count - Self.maxRecents)
        }

        var entry = snapshot.counts[track.id] ?? Snapshot.CountEntry(track: track, timestamps: [])
        let last = entry.timestamps.last ?? 0
        if last == 0 || now - last >= Self.dedupeInterval {
            var next = entry.timestamps
            next.append(now)
            if next.count > Self.maxTimestampsPerTrack {
                next.removeFirst(next.count - Self.maxTimestampsPerTrack)
            }
            snapshot.counts[track.id] = Snapshot.CountEntry(track: track, timestamps: next)
        } else {
            snapshot.counts[track.id] = Snapshot.CountEntry(track: track, timestamps: entry.timestamps)
        }

        cache[scope] = snapshot
        save(snapshot, scope: scope)
    }

    func recentSongs(accountScope: String?, limit: Int = 200) -> [RecentPlay] {
        let snapshot = load(scope: normalizedScope(accountScope))
        return Array(
            snapshot.recents
                .prefix(max(1, limit))
                .map { RecentPlay(song: $0.track, playedAt: Date(timeIntervalSince1970: $0.playedAt)) }
        )
    }

    func playRecords(accountScope: String?, week: Bool, limit: Int = 100) -> [PlayRecord] {
        let entries = rankedEntries(accountScope: accountScope, week: week, limit: limit)
        return entries.map { PlayRecord(song: $0.track, playCount: $0.count) }
    }

    func playRecordItems(accountScope: String?, week: Bool, limit: Int = 100) -> [PlayRecordItem] {
        let entries = rankedEntries(accountScope: accountScope, week: week, limit: limit)
        return entries.map { PlayRecordItem(playCount: $0.count, score: $0.count, song: $0.track) }
    }

    static func mergeRecents(remote: [RecentPlay], local: [RecentPlay], limit: Int = 200) -> [RecentPlay] {
        var byID: [Int: RecentPlay] = [:]
        var orderedIDs: [Int] = []
        for item in remote {
            guard item.song.id > 0 else { continue }
            if byID[item.song.id] == nil { orderedIDs.append(item.song.id) }
            byID[item.song.id] = item
        }
        for item in local {
            guard item.song.id > 0 else { continue }
            if let existing = byID[item.song.id] {
                let existingDate = existing.playedAt ?? .distantPast
                let localDate = item.playedAt ?? .distantPast
                if localDate > existingDate {
                    byID[item.song.id] = item
                }
            } else {
                orderedIDs.append(item.song.id)
                byID[item.song.id] = item
            }
        }
        return Array(
            orderedIDs.compactMap { byID[$0] }
                .sorted { a, b in
                    let da = a.playedAt ?? .distantPast
                    let db = b.playedAt ?? .distantPast
                    if da != db { return da > db }
                    return false
                }
                .prefix(max(1, limit))
        )
    }

    static func mergeRank(remote: [PlayRecord], local: [PlayRecord], limit: Int = 100) -> [PlayRecord] {
        var merged: [Int: PlayRecord] = [:]
        for item in remote {
            guard item.song.id > 0 else { continue }
            if let existing = merged[item.song.id] {
                if item.playCount > existing.playCount { merged[item.song.id] = item }
            } else {
                merged[item.song.id] = item
            }
        }
        for item in local {
            guard item.song.id > 0 else { continue }
            if let existing = merged[item.song.id] {
                if item.playCount > existing.playCount {
                    merged[item.song.id] = PlayRecord(song: existing.song, playCount: item.playCount)
                }
            } else {
                merged[item.song.id] = item
            }
        }
        return Array(
            merged.values
                .sorted { $0.playCount > $1.playCount }
                .prefix(max(1, limit))
        )
    }

    // MARK: - Helpers

    private func rankedEntries(accountScope: String?, week: Bool, limit: Int) -> [(track: Track, count: Int, lastAt: TimeInterval)] {
        let snapshot = load(scope: normalizedScope(accountScope))
        let cutoff = Date().timeIntervalSince1970 - Self.weekSeconds
        return snapshot.counts.values
            .compactMap { entry -> (track: Track, count: Int, lastAt: TimeInterval)? in
                let times = week ? entry.timestamps.filter { $0 >= cutoff } : entry.timestamps
                guard !times.isEmpty else { return nil }
                return (entry.track, times.count, times.last ?? 0)
            }
            .sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                return a.lastAt > b.lastAt
            }
            .prefix(max(1, limit))
            .map { $0 }
    }

    private func normalizedScope(_ raw: String?) -> String {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? AccountStore.guestScope : trimmed
    }

    private func fileURL(for scope: String) -> URL {
        let safe = scope.map { ch -> Character in
            (ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == ".") ? ch : "_"
        }
        return KumonePaths.applicationSupport
            .appendingPathComponent("local-play-stats", isDirectory: true)
            .appendingPathComponent("\(String(safe)).json")
    }

    private func load(scope: String) -> Snapshot {
        if let hit = cache[scope] { return hit }
        let url = fileURL(for: scope)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return Snapshot()
        }
        cache[scope] = decoded
        return decoded
    }

    private func save(_ snapshot: Snapshot, scope: String) {
        let url = fileURL(for: scope)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
