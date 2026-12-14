import Foundation

/// A song title as catalogs write it, split into what names the song, what
/// names the recording, and what merely annotates it.
struct RecordingTitle: Hashable, Sendable {
    /// Normalized title with brackets, dash suffixes and featured artists removed.
    let base: String
    /// Canonical recording tags such as "live", "inst", "remix".
    let versions: Set<String>
    /// Normalized annotation segments: translations, sources, featured artists.
    let annotations: [String]

    init(_ raw: String) {
        var outside = ""
        var segments: [String] = []
        var depth = 0
        var current = ""
        for character in raw {
            if Self.openers.contains(character) {
                if depth == 0 { current = "" } else { current.append(character) }
                depth += 1
            } else if Self.closers.contains(character), depth > 0 {
                depth -= 1
                if depth == 0 { segments.append(current) } else { current.append(character) }
            } else if depth > 0 {
                current.append(character)
            } else {
                outside.append(character)
            }
        }
        if depth > 0 { outside += current }
        if let dash = outside.range(of: #"\s+[-–—－]\s+"#, options: .regularExpression) {
            segments.append(String(outside[dash.upperBound...]))
            outside = String(outside[..<dash.lowerBound])
        }
        if let feat = outside.range(of: #"\s+(feat\.?|ft\.?|featuring)\s+"#,
                                    options: [.regularExpression, .caseInsensitive]) {
            segments.append(String(outside[feat.lowerBound...]))
            outside = String(outside[..<feat.lowerBound])
        }
        base = RecordingMatcher.normalized(outside)
        var versions = Set<String>()
        var annotations: [String] = []
        for segment in segments {
            let tags = Self.versionTags(in: segment)
            if tags.isEmpty {
                let key = RecordingMatcher.normalized(segment)
                if !key.isEmpty { annotations.append(key) }
            } else {
                versions.formUnion(tags)
            }
        }
        self.versions = versions
        self.annotations = annotations
    }

    private static let openers: Set<Character> = ["(", "（", "[", "【", "〔"]
    private static let closers: Set<Character> = [")", "）", "]", "】", "〕"]

    private static let tagPatterns: [(tag: String, pattern: String)] = [
        ("live", #"\blive\b|现场|現場|演唱会|演唱會|音乐会|ライブ"#),
        ("inst", #"伴奏|\binst\b|\binst\.|instrumental|karaoke|off\s*vocal|オフボーカル|纯音乐版|純音樂版|消音"#),
        ("remix", #"remix|\brmx\b|\bmix\b"#),
        ("dj", #"\bdj\b|dj版|慢摇|慢搖"#),
        ("acoustic", #"acoustic|不插电|不插電|unplugged"#),
        ("piano", #"钢琴|鋼琴|piano"#),
        ("guitar", #"吉他|guitar"#),
        ("orchestra", #"交响|交響|orchestra|symphon"#),
        ("female", #"女声|女聲|女生版|female"#),
        ("male", #"男声|男聲|男生版|(?<!fe)\bmale\b"#),
        ("chorus", #"合唱版|对唱版|對唱版|duet"#),
        ("demo", #"\bdemo\b|小样|小樣"#),
        ("cover", #"\bcover\b|翻唱|翻自"#),
        ("speed", #"加速|降速|减速|慢速|倍速|sped\s*up|slowed|nightcore|\d(\.\d+)?\s*x\b"#),
        ("extended", #"extended|加长|加長"#),
        ("edit", #"radio\s*edit|\bedit\b|剪辑版|剪輯版"#),
        ("short", #"tv\s*size|tv版|short\s*ver|片段"#),
        ("lang:yue", #"粤语|粵語"#),
        ("lang:zh", #"国语|國語|普通话|普通話"#),
        ("lang:ja", #"日语版|日語版|日文版|japanese\s*ver"#),
        ("lang:en", #"英文版|英语版|英語版|english\s*ver"#),
        ("lang:ko", #"韩语版|韓語版|韩文版|korean\s*ver"#),
    ]

    static func versionTags(in segment: String) -> Set<String> {
        let text = segment.lowercased()
        return Set(tagPatterns.compactMap { item in
            text.range(of: item.pattern, options: .regularExpression) == nil ? nil : item.tag
        })
    }

    static func searchKeyword(for track: Track) -> String {
        var title = track.name.replacingOccurrences(of: #"[(（\[【〔][^)）\]】〕]*[)）\]】〕]"#, with: " ",
                                                    options: .regularExpression)
        if let dash = title.range(of: #"\s+[-–—－]\s+"#, options: .regularExpression) {
            title = String(title[..<dash.lowerBound])
        }
        title = title.trimmingCharacters(in: .whitespaces)
        let artists = track.artists.map { RecordingArtistName.chineseScript($0.name) }.joined(separator: " ")
        return [title.isEmpty ? track.name : title, artists].filter { !$0.isEmpty }.joined(separator: " ")
    }

    func names(aliases: [String] = []) -> Set<String> {
        Set([base] + annotations + aliases.map { RecordingTitle($0).base }).subtracting([""])
    }
}

enum RecordingArtistName {
    static func key(_ name: String) -> String {
        String(RecordingMatcher.normalized(name).map { shinjitai[$0] ?? $0 })
    }

    static func spellings(of name: String) -> Set<String> {
        var outside = "", inside = ""
        var depth = 0
        for character in name {
            if "(（[【".contains(character) { depth += 1; inside.append(" ") }
            else if ")）]】".contains(character) { depth = max(0, depth - 1) }
            else if depth > 0 { inside.append(character) }
            else { outside.append(character) }
        }
        return Set([name, outside, inside].map(key)).subtracting([""])
    }

    static func chineseScript(_ name: String) -> String {
        String(name.map { shinjitai[$0] ?? $0 })
    }

    private static let shinjitai: [Character: Character] = [
        "譲": "让", "沢": "泽", "浜": "滨", "広": "广", "歩": "步", "竜": "龙", "桜": "樱",
        "恵": "惠", "斎": "斋", "斉": "齐", "辺": "边", "邉": "边", "渕": "渊", "栄": "荣",
        "亜": "亚", "円": "圆", "駅": "驿", "嶋": "岛", "嶌": "岛", "徳": "德", "瀬": "濑",
        "滝": "泷", "鉄": "铁", "塚": "冢", "剣": "剑", "薫": "薰", "黒": "黑", "涼": "凉",
        "霊": "灵", "聡": "聪", "伝": "传", "継": "继", "続": "续", "対": "对", "単": "单",
        "戦": "战", "鶴": "鹤", "亀": "龟", "髙": "高", "﨑": "崎", "実": "实", "穂": "穗",
        "県": "县", "険": "险", "検": "检", "験": "验", "楽": "乐", "気": "气", "帰": "归",
        "団": "团", "様": "样", "経": "经", "総": "总", "読": "读", "顕": "显", "芸": "艺",
    ]
}

struct RecordingTarget: Sendable, Hashable {
    let title: RecordingTitle
    let rawTitle: String
    let names: Set<String>
    let artists: [Set<String>]
    let album: String
    let duration: TimeInterval

    init(title: String, artists: [String], album: String, duration: TimeInterval,
         aliases: [String] = [], artistAliases: [Set<String>] = []) {
        self.title = RecordingTitle(title)
        rawTitle = title
        names = self.title.names(aliases: aliases)
        self.artists = RecordingMatcher.targetCredits(artists, aliases: artistAliases)
        self.album = RecordingTitle(album).base
        self.duration = duration.isFinite && duration > 0 ? duration : 0
    }

    init(track: Track) {
        self.init(title: track.name, artists: track.artists.map(\.name), album: track.album.name,
                  duration: track.duration, aliases: track.alias + track.transNames, artistAliases: [])
    }
}

enum RecordingMatcher {
    struct Policy: Sendable {
        var durationCap: TimeInterval
        var requiresDuration: Bool
        var allowsUncreditedInstrumental: Bool

        static let playback = Policy(durationCap: 5, requiresDuration: true, allowsUncreditedInstrumental: false)
        static let lyrics = Policy(durationCap: 12, requiresDuration: false, allowsUncreditedInstrumental: true)
    }

    struct TitleMatch: Equatable {
        let exact: Bool
        let sameBase: Bool
        let needsDuration: Bool
    }

    static func normalized(_ text: String) -> String {
        let simplified = text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        return simplified.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                  locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }

    static func credits(in text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: "/、,，;；&＆"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    static func targetCredits(_ names: [String], aliases: [Set<String>]) -> [Set<String>] {
        names.enumerated().flatMap { index, name -> [Set<String>] in
            let extra = index < aliases.count ? aliases[index] : []
            let whole = RecordingArtistName.spellings(of: name)
            let parts = credits(in: name)
            guard parts.count > 1 else { return [whole.union(extra)] }
            return parts.map { RecordingArtistName.spellings(of: $0).union(whole).union(extra) }
        }.filter { !$0.isEmpty }
    }

    static func candidateCredits(_ names: [String], target: RecordingTarget) -> [Set<String>] {
        names.flatMap { name -> [Set<String>] in
            let whole = RecordingArtistName.spellings(of: name)
            if target.artists.contains(where: { !$0.isDisjoint(with: whole) }) { return [whole] }
            return credits(in: name).map(RecordingArtistName.spellings(of:))
        }.filter { !$0.isEmpty }
    }

    static func titleMatch(_ title: String, target: RecordingTarget) -> TitleMatch? {
        let found = RecordingTitle(title), own = target.title
        let untaggedLive = found.versions.isEmpty && own.versions == ["live"]
        guard !found.base.isEmpty, found.versions == own.versions || untaggedLive else { return nil }
        if found.base == own.base {
            return TitleMatch(exact: normalized(title) == normalized(target.rawTitle), sameBase: true,
                              needsDuration: untaggedLive)
        }
        return found.names().isDisjoint(with: target.names) ? nil
            : TitleMatch(exact: false, sameBase: false, needsDuration: untaggedLive)
    }

    static func creditsMainArtist(_ artists: [String], target: RecordingTarget) -> Bool {
        guard let main = target.artists.first else { return false }
        return candidateCredits(artists, target: target).contains { !$0.isDisjoint(with: main) }
    }

    static func score(title: String, artists: [String], album: String?, duration: TimeInterval?,
                      target: RecordingTarget, policy: Policy, instrumental: Bool? = nil) -> Double? {
        guard let match = titleMatch(title, target: target) else { return nil }
        var score: Double = 40 + (match.exact ? 4 : match.sameBase ? 0 : -4)

        var delta: TimeInterval?
        if let duration, duration.isFinite, duration > 0, target.duration > 0 {
            let difference = abs(duration - target.duration)
            guard difference <= min(policy.durationCap, max(3, target.duration * 0.04)) else { return nil }
            delta = difference
            score += max(0, 18 - difference * 2)
        }
        if policy.requiresDuration, delta == nil { return nil }
        if match.needsDuration {
            guard let delta, delta <= 2 else { return nil }
            score -= 6
        }

        let albumKey = album.map { RecordingTitle($0).base } ?? ""
        if !albumKey.isEmpty, !target.album.isEmpty {
            score += albumKey == target.album ? 20 : -10
        }

        let expected = target.artists
        guard !expected.isEmpty else { return nil }
        let found = candidateCredits(artists, target: target)
        let matched = expected.map { spellings in found.contains { !$0.isDisjoint(with: spellings) } }
        if matched[0] {
            let artistScore = 30 * Double(matched.filter { $0 }.count) / Double(expected.count)
            let extras = found.filter { credit in !expected.contains { !$0.isDisjoint(with: credit) } }.count
            return score + artistScore - min(8, Double(extras) * 4)
        }
        guard policy.allowsUncreditedInstrumental, match.sameBase, let delta, delta <= 2,
              instrumental != false else { return nil }
        return score - 15
    }
}
