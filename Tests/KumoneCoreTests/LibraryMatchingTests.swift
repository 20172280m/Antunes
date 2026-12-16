import Foundation
import Testing
@testable import KumoneCore

@Suite("跨平台收藏与本地歌单")
struct LibraryMatchingTests {
    private func track(_ id: Int, name: String = "示例", artist: String = "甲", fee: Int = 0) throws -> Track {
        let fields: [String: Any] = ["id": id, "name": name, "ar": [["name": artist]], "dt": 180000, "fee": fee]
        return try JSONDecoder().decode(Track.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    @Test func libraryMatch() throws {
        let source = try track(1)
        let unrelated = try track(2, name: "另一首")
        let paid = try track(3, fee: 4)
        let live = try track(4, name: "示例 (Live)")
        if case .notFound = CrossPlatformTrackMatcher.rank(source, [unrelated], .qq) {} else {
            Issue.record("不能自动收藏不相关的搜索结果")
        }
        if case .unique(let selected) = CrossPlatformTrackMatcher.rank(source, [paid], .qq) {
            #expect(selected.id == paid.id)
        } else { Issue.record("付费标记不代表无版权") }
        if case .multiple(let choices) = CrossPlatformTrackMatcher.rank(source, [paid, live], .qq) {
            #expect(choices.count == 2)
        } else { Issue.record("多个候选需要用户选择") }
    }

    @Test func mergeIndependentEdits() throws {
        func date(_ time: Double) -> Date { Date(timeIntervalSince1970: time) }
        func entry(_ id: Int, _ time: Double) throws -> LocalPlaylistEntry {
            LocalPlaylistEntry(id: String(id), originPlatform: .qq, track: try track(id),
                               qqMid: nil, qqMediaMid: nil, addedAt: date(time))
        }
        var a = LocalPlaylist(id: "test", name: "旧名", description: "", createdAt: date(1),
                              updatedAt: date(6), deleted: false, entries: [try entry(2, 6)],
                              removedAt: ["1": date(4)], detailsUpdatedAt: date(1))
        var b = a
        b.name = "新名"
        b.detailsUpdatedAt = date(5)
        b.updatedAt = date(5)
        b.entries = [try entry(1, 1), try entry(3, 5)]
        b.removedAt = [:]
        let merged = LocalPlaylist.merging(a, b)
        #expect(merged.name == "新名")
        #expect(merged.entries.map(\.id) == ["2", "3"])
        #expect(merged == LocalPlaylist.merging(b, a))
        #expect(merged == LocalPlaylist.merging(merged, b))
        b.entries.append(try entry(1, 7))
        b.updatedAt = date(7)
        #expect(LocalPlaylist.merging(merged, b).entries.contains { $0.id == "1" })
        a.deleted = true
        a.entries = []
        #expect(LocalPlaylist.merging(a, b).deleted)
    }
}
