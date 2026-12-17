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
        case searchFailed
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

        var seen = Set<Int>()
        var candidates: [Track] = []
        var succeeded = false
        for q in queries {
            guard !Task.isCancelled else { return .searchFailed }
            guard let hits = try? await searchSongs(query: q, platform: targetPlatform, limit: 15) else { continue }
            succeeded = true
            for hit in hits where seen.insert(hit.id).inserted { candidates.append(hit) }
            let result = rank(track, candidates, targetPlatform)
            switch result {
            case .unique, .multiple: return result
            default: continue
            }
        }
        return succeeded ? rank(track, candidates, targetPlatform) : .searchFailed
    }

    static func rank(_ source: Track, _ candidates: [Track], _ platform: MusicPlatform) -> MatchOutcome {
        func normalized(_ s: String) -> String {
            s.precomposedStringWithCompatibilityMapping.lowercased()
                .replacingOccurrences(of: #"[\s\p{P}\p{S}]+"#, with: "", options: .regularExpression)
        }
        func artists(_ track: Track) -> Set<String> {
            let parts = track.artistNames.components(separatedBy: CharacterSet(charactersIn: "、/,，;；&"))
            return Set(parts.map(normalized).filter { !$0.isEmpty })
        }
        func edition(_ track: Track) -> String {
            let name = track.name.lowercased()
            guard let range = name.range(of: "live|现场|伴奏|纯音乐|remix|dj|翻唱|cover", options: .regularExpression) else { return "" }
            return String(name[range])
        }
        let title = normalized(PlaybackTrackMatch.strippedTitle(source.name))
        guard !title.isEmpty else { return .notFound(platform) }
        let names = artists(source)
        let sourceEdition = edition(source)
        var blocked = false
        var ranked: [(track: Track, score: Int)] = []
        for item in candidates {
            guard normalized(PlaybackTrackMatch.strippedTitle(item.name)) == title else { continue }
            let other = artists(item)
            let shared = !names.isDisjoint(with: other)
            if !names.isEmpty && !other.isEmpty && !shared { continue }
            let delta = source.durationMS > 0 && item.durationMS > 0 ? abs(source.durationMS - item.durationMS) : 0
            if delta > 10_000 { continue }
            if item.noCopyright { blocked = true; continue }
            let exact = sourceEdition == edition(item) && delta <= 3_500
            ranked.append((item, (shared ? 2 : 0) + (exact ? 1 : 0)))
        }
        guard !ranked.isEmpty else { return blocked ? .noCopyright(platform) : .notFound(platform) }
        if ranked.count == 1, ranked[0].score == 3 { return .unique(ranked[0].track) }
        return .multiple(ranked.sorted { $0.score > $1.score }.prefix(8).map(\.track))
    }

    private static func searchSongs(query: String, platform: MusicPlatform, limit: Int) async throws -> [Track] {
        switch platform {
        case .netease:
            return (try await MusicAPI.search(query, type: .songs, limit: limit, useActivePlatform: false)).songs ?? []
        case .qq:
            return try await QQMusicAuth.shared.matchingSongs(query: query, limit: limit)
        case .kugou, .qishui, .bodian:
            return (try await ExtraPlatformRouter.shared.search(query, type: .songs, limit: limit, offset: 0, platform: platform)).songs ?? []
        }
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
        var isRemoval = false
        let onSelect: @MainActor (Track) async -> Void
    }

    @Published var pendingRequest: Request?
    @Published var favoriteTrack: Track?

    func add(_ track: Track, platform: MusicPlatform, accountID: String) async {
        let perform: @MainActor (Track) async -> Void = { chosen in
            do {
                try await OtherAccountPlaylistsModel.addFavorite(track: chosen, platform: platform, accountID: accountID)
                ToastCenter.shared.show("已收藏到\(platform.displayName)")
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
        switch await CrossPlatformTrackMatcher.match(track: track, targetPlatform: platform) {
        case .samePlatform(let item), .unique(let item): await perform(item)
        case .multiple(let options):
            pendingRequest = Request(original: track, targetPlatform: platform, candidates: options, onSelect: perform)
        case .noCopyright: ToastCenter.shared.show("\(platform.displayName)暂无该歌曲版权")
        case .notFound: ToastCenter.shared.show("未找到匹配歌曲")
        case .searchFailed: ToastCenter.shared.show("匹配请求失败，请稍后重试")
        }
    }

    /// Cancels a like in another account. When a platform has several liked
    /// versions of the same song, reuse the candidate sheet to pick the exact
    /// entry to remove instead of guessing.
    func remove(_ track: Track, platform: MusicPlatform, accountID: String, likedCandidates: [Track]? = nil) async {
        let perform: @MainActor (Track) async -> Void = { chosen in
            do {
                try await OtherAccountPlaylistsModel.removeFavorite(
                    track: chosen, platform: platform, accountID: accountID
                )
                ToastCenter.shared.show("已取消在\(platform.displayName)的收藏")
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
        guard let likedCandidates else {
            await perform(track)
            return
        }
        if likedCandidates.count == 1 {
            await perform(likedCandidates[0])
        } else if !likedCandidates.isEmpty {
            pendingRequest = Request(original: track, targetPlatform: platform,
                                     candidates: likedCandidates, isRemoval: true, onSelect: perform)
        }
    }
}

struct CrossPlatformCandidatePickerView: View {
    let originalTitle: String
    let targetPlatform: MusicPlatform
    let candidates: [Track]
    var isRemoval = false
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
                    Text(isRemoval
                         ? "\(targetPlatform.shortBadge)收藏中有多个《\(originalTitle)》版本，请选择要取消的版本："
                         : "在\(targetPlatform.shortBadge)找到多个《\(originalTitle)》候选版本，请选择：")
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
