import Foundation

/// 「我的」页歌单的手动排序（与安卓端 `prefs.playlistOrders` 同一套语义）：
/// 存的是键数组（`self:123` / `netease:456`），没排过的条目按原顺序接在后面；
/// 清空即恢复服务端顺序。顺序只影响本机显示，不会写到任何平台。
enum PlaylistOrderStore {
    private static func defaultsKey(_ platform: String) -> String { "playlistOrder.\(platform)" }

    static func order(for platform: String) -> [String] {
        UserDefaults.standard.stringArray(forKey: defaultsKey(platform)) ?? []
    }

    static func setOrder(_ keys: [String], for platform: String) {
        if keys.isEmpty {
            UserDefaults.standard.removeObject(forKey: defaultsKey(platform))
        } else {
            UserDefaults.standard.set(keys, forKey: defaultsKey(platform))
        }
    }

    static func clear(_ platform: String) {
        UserDefaults.standard.removeObject(forKey: defaultsKey(platform))
    }

    /// 将指定条目移到最前，其余已保存的手工顺序保持不变。
    static func moveToFront(_ key: String, for platform: String) {
        let remaining = order(for: platform).filter { $0 != key }
        setOrder([key] + remaining, for: platform)
    }

    /// 按已保存的顺序重排；不在顺序表里的条目保持原有相对顺序排在后面。
    static func ordered<T>(_ items: [T], platform: String, key: (T) -> String) -> [T] {
        let order = order(for: platform)
        guard !order.isEmpty else { return items }
        var rank: [String: Int] = [:]
        for (i, k) in order.enumerated() where rank[k] == nil { rank[k] = i }
        return items.enumerated().sorted { lhs, rhs in
            let l = rank[key(lhs.element)], r = rank[key(rhs.element)]
            switch (l, r) {
            case let (l?, r?): return l == r ? lhs.offset < rhs.offset : l < r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }
}
