import Foundation
import SwiftUI

/// Matches and converts a track from its origin platform onto a target cloud platform
/// when liking or adding to a cloud playlist, handling unique auto-conversion, ambiguity, and copyright blocks.
enum CrossPlatformTrackMatcher {
    enum MatchOutcome: Sendable {
        case samePlatform(Track)
        case unique(Track)
        case multiple([Track])
        case noCopyright(MusicPlatform)
        case notFound(MusicPlatform)
    }

    @MainActor
    static func originPlatform(for track: Track) -> MusicPlatform {
        if let src = track.platformSong?.source.platform {
            return src
        }
        if track.album.qqMid != nil || track.artists.contains(where: { $0.qqMid != nil }) || QQMusicAuth.shared.trackMeta(for: track.id) != nil {
            return .qq
        }
        return .netease
    }

    @MainActor
    static func activeTargetPlatform() -> MusicPlatform {
        QQMusicAuth.shared.isActivePlatform ? .qq : AccountStore.shared.activePlatform
    }

    static func match(track: Track, targetPlatform: MusicPlatform) async -> MatchOutcome {
        let origin = await originPlatform(for: track)
        if origin == targetPlatform {
            return .samePlatform(track)
        }

        let artistHint = track.artists.first?.name ?? track.artistNames
        let rawQuery = (track.name + " " + artistHint).trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = PlaybackTrackMatch.strippedTitle(track.name)
        let altQuery = stripped.isEmpty ? rawQuery : (stripped + " " + artistHint).trimmingCharacters(in: .whitespacesAndNewlines)
        let queries = altQuery == rawQuery ? [rawQuery] : [rawQuery, altQuery]

        var allCandidates: [Track] = []
        var seenIDs = Set<Int>()
        for q in queries {
            let hits = await searchSongs(query: q, platform: targetPlatform, limit: 15)
            for item in hits where seenIDs.insert(item.id).inserted {
                allCandidates.append(item)
            }
            if !allCandidates.isEmpty { break }
        }

        let matching = allCandidates.filter { PlaybackTrackMatch.matches(track, title: $0.name, artist: $0.artistNames, durationMS: Double($0.durationMS)) }
        let pool = matching.isEmpty ? allCandidates : matching
        let playable = pool.filter { !$0.noCopyright && $0.fee != 4 }

        guard !playable.isEmpty else {
            let hasBlocked = matching.contains { $0.noCopyright }
            return hasBlocked ? .noCopyright(targetPlatform) : .notFound(targetPlatform)
        }

        let scored: [(Track, Int)] = playable.map { candidate in
            (candidate, similarityScore(original: track, candidate: candidate))
        }.filter { $0.1 >= 55 }.sorted { $0.1 > $1.1 }

        let ranked = scored.isEmpty ? playable.prefix(5).map { ($0, 50) } : scored
        if ranked.count == 1 {
            return .unique(ranked[0].0)
        }
        if let first = ranked.first, ranked.count >= 2, first.1 >= 120, first.1 - ranked[1].1 >= 35 {
            return .unique(first.0)
        }
        return .multiple(Array(ranked.prefix(8).map(\.0)))
    }

    private static func searchSongs(query: String, platform: MusicPlatform, limit: Int) async -> [Track] {
        switch platform {
        case .netease:
            return (try? await MusicAPI.search(query, type: .songs, limit: limit, useActivePlatform: false))?.songs ?? []
        case .qq:
            return await QQMusicAuth.shared.searchSongs(query: query, limit: limit)
        case .kugou, .qishui, .bodian:
            return (try? await ExtraPlatformRouter.shared.search(query, type: .songs, limit: limit, offset: 0, platform: platform))?.songs ?? []
        }
    }

    private static func similarityScore(original: Track, candidate: Track) -> Int {
        var score = 0
        let origKey = PlaybackTrackMatch.key(original.name)
        let candKey = PlaybackTrackMatch.key(candidate.name)
        let origBase = PlaybackTrackMatch.key(PlaybackTrackMatch.strippedTitle(original.name))
        let candBase = PlaybackTrackMatch.key(PlaybackTrackMatch.strippedTitle(candidate.name))
        if origKey == candKey { score += 110 }
        else if !origBase.isEmpty && origBase == candBase { score += 85 }
        else if !origBase.isEmpty && (candBase.contains(origBase) || origBase.contains(candBase)) { score += 45 }

        let origArt = PlaybackTrackMatch.key(original.artistNames)
        let candArt = PlaybackTrackMatch.key(candidate.artistNames)
        if !origArt.isEmpty && !candArt.isEmpty {
            if origArt == candArt { score += 60 }
            else {
                let firstA = PlaybackTrackMatch.key(original.artists.first?.name ?? original.artistNames)
                let firstB = PlaybackTrackMatch.key(candidate.artists.first?.name ?? candidate.artistNames)
                if !firstA.isEmpty && (candArt.contains(firstA) || origArt.contains(firstB)) { score += 40 }
            }
        }
        if original.durationMS > 0 && candidate.durationMS > 0 {
            let delta = abs(original.durationMS - candidate.durationMS)
            if delta <= 3_000 { score += 25 }
            else if delta <= 8_000 { score += 10 }
            else if delta > 20_000 { score -= 35 }
        }
        return score
    }
}

/// Global presenter for cross-platform candidate disambiguation when liking a song.
@MainActor
final class CrossPlatformLikePickerState: ObservableObject {
    static let shared = CrossPlatformLikePickerState()

    struct Request: Identifiable {
        let id = UUID()
        let original: Track
        let targetPlatform: MusicPlatform
        let candidates: [Track]
        let onSelect: @MainActor (Track) async -> Void
    }

    @Published var pendingRequest: Request?
}

struct CrossPlatformCandidatePickerView: View {
    let originalTitle: String
    let targetPlatform: MusicPlatform
    let candidates: [Track]
    let onSelect: (Track) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(candidates) { candidate in
                        Button {
                            onSelect(candidate)
                        } label: {
                            HStack(spacing: 12) {
                                CachedAsyncImage(url: candidate.album.picUrl?.resizedImageURL(120), animated: false)
                                    .frame(width: 44, height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(candidate.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text([candidate.artistNames, candidate.album.name].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(Formatters.duration(candidate.duration))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("在\(targetPlatform.shortBadge)找到多个《\(originalTitle)》候选版本，请选择：")
                }
            }
            .navigationTitle("选择匹配歌曲")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onCancel() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
