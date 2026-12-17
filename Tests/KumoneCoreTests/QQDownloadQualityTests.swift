import Foundation
import Testing
@testable import KumoneCore

@Suite("QQ 下载音质")
struct QQDownloadQualityTests {
    @Test func mediaID() {
        let sparse: [String: Any] = ["file": ["media_mid": ""], "strMediaMid": "audio"]
        #expect(QQMusicAuth.mediaIdentifier(sparse, fallback: "song") == "audio")
        #expect(QQMusicAuth.mediaIdentifier(["mediaMid": "audio"], fallback: "song") == "audio")
        #expect(QQMusicAuth.mediaIdentifier([:], fallback: "song") == "song")
    }

    @Test func sqResponse() {
        #expect(QQMusicAuth.sqCandidate(URL(string: "https://example.invalid/file.mp3?name=x.flac")) == nil)
        #expect(QQMusicAuth.sqCandidate(URL(string: "https://example.invalid/file.M4A")) == nil)
        #expect(QQMusicAuth.sqCandidate(URL(string: "https://example.invalid/file.flac")) != nil)
        #expect(QQMusicAuth.sqCandidate(nil) == nil)
    }

    @Test func observedQualityWins() {
        #expect(AudioQuality.confirmedTier(measured: "lossless", declared: "standard") == "lossless")
        #expect(AudioQuality.confirmedTier(measured: "exhigh", declared: "lossless") == "exhigh")
    }
}
