import Foundation

extension QQMusicAuth {
    struct PlaylistSummary: Identifiable, Equatable, Hashable, Codable {
        let id: String
        let name: String
        let coverURL: String
        var trackCount: Int
        var isToplist: Bool = false
        var dirid: Int = 0
    }

    struct TrackMeta: Sendable, Equatable, Codable {
        let mid: String
        let mediaMid: String
    }

    struct PlaylistDetail: Sendable {
        let tracks: [Track]
        let playCount: Int
        let description: String
    }

    struct AlbumSummary: Identifiable, Hashable, Sendable, Codable {
        let id: String
        let mid: String
        let name: String
        let artistName: String
        let coverURL: String
    }

    struct ArtistSummary: Identifiable, Hashable, Sendable, Codable {
        let id: String
        let mid: String
        let name: String
        let coverURL: String
    }

    struct AlbumDetail: Sendable {
        let album: AlbumSummary
        let description: String
        let songs: [Track]
    }

    struct ArtistDetail: Sendable {
        let artist: ArtistSummary
        let hotSongs: [Track]
        let albums: [AlbumSummary]
    }
}
