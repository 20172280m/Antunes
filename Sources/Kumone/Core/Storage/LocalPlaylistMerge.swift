import Foundation

extension LocalPlaylist {
    static func merging(_ a: Self, _ b: Self) -> Self {
        // Playlist IDs are never reused. Whole-playlist deletion is final.
        if a.deleted != b.deleted { return a.deleted ? a : b }
        let newer = a.updatedAt >= b.updatedAt ? a : b
        // An older client cannot describe individual removals. Respect its
        // newer snapshot rather than resurrecting items it intentionally removed.
        if newer.deleted || newer.removedAt == nil { return newer }
        let detailsA = a.detailsUpdatedAt ?? a.updatedAt
        let detailsB = b.detailsUpdatedAt ?? b.updatedAt
        var result = detailsA >= detailsB ? a : b
        result.detailsUpdatedAt = max(detailsA, detailsB)
        result.updatedAt = newer.updatedAt
        let removals = (a.removedAt ?? [:]).merging(b.removedAt ?? [:], uniquingKeysWith: max)
        result.removedAt = removals
        var entries: [String: LocalPlaylistEntry] = [:]
        var order: [String] = []
        let older = a.updatedAt >= b.updatedAt ? b : a
        for item in newer.entries + older.entries {
            if let deleted = removals[item.id], deleted >= item.addedAt { continue }
            if let current = entries[item.id] {
                if current.addedAt >= item.addedAt { continue }
            } else {
                order.append(item.id)
            }
            entries[item.id] = item
        }
        result.entries = order.compactMap { entries[$0] }
        return result
    }
}
