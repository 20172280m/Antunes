import CoreText
import Foundation
import SwiftUI

/// 用户导入的歌词字体。
///
/// 只影响歌词：`LyricText` 的文本分支与 `RubyText` 的画布路径都从这里取字体，
/// 曲名、列表、设置等界面仍走系统字体。字体文件复制进 Application Support，
/// 按 PostScript 名登记，启动时重新注册一遍，重启后依然有效。
public enum LyricFont {
    enum ImportError: LocalizedError {
        case unreadable
        case unregisterable
        /// 连文件都没读到（iCloud 未下载、权限没拿到、被安全策略挡下）。
        case readFailed(String)
        /// 登记成功后系统仍查不到这个 PostScript 名。
        case notUsable(String)

        var errorDescription: String? {
            switch self {
            case .unreadable: return "这个文件读不出字体信息，换一个 .ttf / .otf 试试。"
            case .unregisterable: return "系统没有接受这个字体，可能文件已损坏。"
            case .readFailed(let detail): return "读不到这个文件：\(detail)"
            case .notUsable(let name): return "字体已登记但系统查不到 \(name)，换一个字体文件试试。"
            }
        }
    }

    /// 复制过来的字体放在这里，名字就是净化后的 PostScript 名 + 原扩展名。
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("LyricFonts", isDirectory: true)
    }

    /// 当前选择的字体名（PostScript 名），空串表示用系统字体。
    static var selectedName: String {
        UserDefaults.standard.string(forKey: SettingsManager.Keys.lyricsFontName) ?? ""
    }

    static var canRestore: Bool { !selectedName.isEmpty }

    /// 面板里显示用的名字：调用方存下来的文件名更友好，取不到就退回 PostScript 名。
    static var displayName: String {
        let name = selectedName
        guard !name.isEmpty else { return "系统字体" }
        return UserDefaults.standard.string(forKey: SettingsManager.Keys.lyricsFontDisplayName) ?? name
    }

    /// 启动时把上次选的字体重新注册给进程。
    ///
    /// 文件是按「净化后的 PostScript 名」存的（括号、空格会变成下划线），
    /// 而 `selectedName` 存的是原始 PostScript 名，两者可能对不上——所以优先
    /// 用导入时记下的真实文件名，其次按净化名猜，最后兜底扫目录取第一个。
    /// 这个顺序能保证重启后一定重新登记，不会静默回落系统字体。
    public static func registerSelection() {
        if let file = UserDefaults.standard.string(forKey: "appleMusic.fontFile") {
            register(appleDirectory.appendingPathComponent(file))
        }
        let name = selectedName
        guard !name.isEmpty else { return }
        var url = fontFileURL(for: name)
        if url == nil {
            let items = (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil)) ?? []
            url = items.first { ["ttf", "otf", "ttc"].contains($0.pathExtension.lowercased()) }
        }
        guard let url else { return }
        register(url)
    }

    /// 找到选中字体对应的文件：先看记录的文件名，再试净化名 + 常见扩展。
    private static func fontFileURL(for postScript: String) -> URL? {
        let fm = FileManager.default
        if let stored = UserDefaults.standard.string(forKey: SettingsManager.Keys.lyricsFontFile),
           !stored.isEmpty {
            let candidate = directory.appendingPathComponent(stored)
            if fm.fileExists(atPath: candidate.path) { return candidate }
        }
        for ext in ["ttf", "otf", "ttc"] {
            let candidate = directory.appendingPathComponent("\(sanitize(postScript)).\(ext)")
            if fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    /// 导入一个字体文件，返回它的 PostScript 名。失败抛 `ImportError`。
    private static var appleDirectory: URL {
        directory.deletingLastPathComponent().appendingPathComponent("AppleLyricFonts", isDirectory: true)
    }

    static func importFont(from source: URL, appleMusic: Bool = false) throws -> (postScriptName: String, displayName: String) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        // 「文件」里的字体常常还是 iCloud 占位文件，直接 Data(contentsOf:) 会读到空数据或
        // 直接失败。先用 NSFileCoordinator 协调一次读访问并复制到临时目录，占位文件
        // 会在这一步被下载下来，沙盒权限也一并拿到。
        let ext = source.pathExtension.isEmpty ? "ttf" : source.pathExtension
        let staged = FileManager.default.temporaryDirectory
            .appendingPathComponent("lyric-font-\(UUID().uuidString).\(ext)")
        defer { try? FileManager.default.removeItem(at: staged) }

        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
            do { try FileManager.default.copyItem(at: url, to: staged) }
            catch { copyError = error }
        }
        if let coordinationError {
            throw ImportError.readFailed(coordinationError.localizedDescription)
        }
        if let copyError {
            throw ImportError.readFailed(copyError.localizedDescription)
        }

        guard let data = try? Data(contentsOf: staged), !data.isEmpty,
              let provider = CGDataProvider(data: data as CFData),
              let cgFont = CGFont(provider),
              let postScript = cgFont.postScriptName as String?,
              !postScript.isEmpty
        else { throw ImportError.unreadable }

        let fileManager = FileManager.default
        let directory = appleMusic ? appleDirectory : Self.directory
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        // 换字体时先把旧的清掉，避免目录里堆文件。
        clearFiles(in: directory)
        let fileName = "\(sanitize(postScript)).\(ext)"
        let destination = directory.appendingPathComponent(fileName)
        try data.write(to: destination, options: .atomic)
        guard register(destination) else {
            try? fileManager.removeItem(at: destination)
            throw ImportError.unregisterable
        }
        #if os(iOS)
        // 登记成功不代表能按名字取到：能取到才算真的可用，否则提示换字体，
        // 免得界面静默回落到系统字体让人以为「导入没反应」。
        guard UIFont(name: postScript, size: 12) != nil else {
            try? fileManager.removeItem(at: destination)
            throw ImportError.notUsable(postScript)
        }
        #endif
        UserDefaults.standard.set(fileName, forKey: appleMusic ? "appleMusic.fontFile" : SettingsManager.Keys.lyricsFontFile)
        return (postScript, source.deletingPathExtension().lastPathComponent)
    }

    /// 恢复系统字体：删文件、清记录。
    static func clear(appleMusic: Bool = false) {
        if appleMusic {
            clearFiles(in: appleDirectory)
            UserDefaults.standard.removeObject(forKey: "appleMusic.fontFile")
            UserDefaults.standard.removeObject(forKey: "appleMusic.fontDisplay")
            return
        }
        clearFiles(in: directory)
        UserDefaults.standard.removeObject(forKey: SettingsManager.Keys.lyricsFontName)
        UserDefaults.standard.removeObject(forKey: SettingsManager.Keys.lyricsFontDisplayName)
        UserDefaults.standard.removeObject(forKey: SettingsManager.Keys.lyricsFontFile)
    }

    /// 画布路径（注音、逐字擦亮）用的 `PlatformFont`：没有自定义字体时返回 nil，
    /// 调用方回落到系统字体。`systemWeight` 是本平台自己的字重类型。
    static func customPlatformFont(size: CGFloat, systemWeight: PlatformFont.Weight, appleMusic: Bool = false) -> PlatformFont? {
        let name = appleMusic ? (UserDefaults.standard.string(forKey: "appleMusic.lyricsFontName") ?? "") : selectedName
        guard !name.isEmpty else { return nil }
        #if os(macOS)
        guard let base = NSFont(name: name, size: size) else { return nil }
        guard systemWeight >= .semibold else { return base }
        return NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask)
        #else
        guard let base = UIFont(name: name, size: size) else { return nil }
        let descriptor = base.fontDescriptor.addingAttributes([
            .traits: [UIFontDescriptor.TraitKey.weight: systemWeight],
        ])
        return UIFont(descriptor: descriptor, size: size)
        #endif
    }

    /// SwiftUI 用的字体：有自定义字体就用它（字重交给 `.weight()`），否则系统字体。
    static func swiftUIFont(size: CGFloat, weight: Font.Weight, rounded: Bool, appleMusic: Bool = false) -> Font {
        let name = appleMusic ? (UserDefaults.standard.string(forKey: "appleMusic.lyricsFontName") ?? "") : selectedName
        if !name.isEmpty {
            return Font.custom(name, size: size).weight(weight)
        }
        return .system(size: size, weight: weight, design: rounded ? .rounded : .default)
    }

    @discardableResult
    private static func register(_ url: URL) -> Bool {
        var error: Unmanaged<CFError>?
        let ok = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
        if !ok {
            // 已注册过（比如同一字体导入两次）也算可用。
            let code = (error?.takeRetainedValue()).map { CFErrorGetCode($0) }
            return code == CTFontManagerError.alreadyRegistered.rawValue
        }
        return true
    }

    private static func clearFiles(in directory: URL) {
        let fileManager = FileManager.default
        guard let items = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return }
        for item in items { try? fileManager.removeItem(at: item) }
    }

    /// 把 PostScript 名里不适合当文件名的字符换掉。
    private static func sanitize(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let scalars = name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(scalars)
    }
}
