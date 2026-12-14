import SwiftUI
import UniformTypeIdentifiers

/// 「歌词显示」：字号倍率 + 自定义字体。
///
/// 字号倍率存在 `SettingsManager.lyricsScale`，实际的排版缩放发生在 `LyricMainText`，
/// 也就是按字号重新排版而不是整体缩放，长句会重新折行、不溢出屏幕。
/// 字体只作用于歌词：导入的 ttf/otf 由 `LyricFont` 注册并保存，`LyricText` /
/// `RubyText` 取字体时优先用它，界面其它地方仍是系统字体。
struct LyricSizeSheet: View {
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.dismiss) private var dismiss

    @State private var showImporter = false
    @State private var showColorPicker = false
    @State private var colorTarget: LyricColorPickerSheet.Target = .lyric
    @State private var importError: String?

    private var percent: Int { Int((settings.lyricsScale * 100).rounded()) }

    /// 颜色那一行右侧的缩写：设了就是十六进制，没设就是「跟随系统」。
    private var colorSummary: String {
        settings.lyricsColor.isEmpty ? "跟随系统" : settings.lyricsColor.uppercased()
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("我遇见谁 会有怎样的对白")
                    .font(LyricFont.swiftUIFont(size: 27 * CGFloat(settings.lyricsScale), weight: .bold, rounded: false))
                    .environment(\.dynamicTypeSize, .large)
                    .foregroundStyle(settings.usesWhitePlayerLyrics ? Color.white : (settings.lyricInk ?? .primary))
                    .multilineTextAlignment(settings.lyricsAlignment.textAlignment)
                    .lineLimit(2)
                    .minimumScaleFactor(0.55)
                    .frame(maxWidth: .infinity, alignment: settings.lyricsAlignment.frameAlignment)
                    .frame(minHeight: 76)
                    .background {
                        if settings.usesWhitePlayerLyrics {
                            RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.62))
                        }
                    }
                    .padding(.horizontal, 24)
                    .animation(.easeOut(duration: 0.12), value: settings.lyricsScale)
                    .animation(.easeOut(duration: 0.12), value: settings.lyricsFontName)

                HStack(spacing: 12) {
                    Text("A").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Slider(value: $settings.lyricsScale, in: SettingsManager.lyricsScaleRange)
                        .accessibilityLabel("歌词显示")
                        .accessibilityValue(Text("\(percent)%"))
                    Text("A").font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24)

                HStack {
                    Text("\(percent)%")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复默认") {
                        settings.lyricsScale = 1
                    }
                    .disabled(abs(settings.lyricsScale - 1) < 0.005)
                }
                .padding(.horizontal, 24)

                List {
                    Section("对齐") {
                        Picker("歌词对齐", selection: $settings.lyricsAlignment) {
                            ForEach(LyricsAlignment.allCases) { option in
                                Text(option.displayName).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    Section("字体") {
                        HStack {
                            Text("歌词字体")
                            Spacer()
                            Text(LyricFont.displayName)
                                .foregroundStyle(.secondary)
                        }
                        Button("导入字体文件…") { showImporter = true }
                        Button("恢复系统字体") {
                            LyricFont.clear()
                            settings.lyricsFontName = ""
                        }
                        .disabled(!LyricFont.canRestore)
                    }
                    Section("颜色") {
                        #if os(iOS)
                        Toggle("使用自定义配色", isOn: $settings.playerCustomInk)
                        #endif
                        if !settings.usesWhitePlayerLyrics {
                            Button {
                                colorTarget = .lyric
                                showColorPicker = true
                            } label: {
                                HStack {
                                    Text("歌词颜色")
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Circle()
                                        .fill(settings.lyricInk ?? .primary)
                                        .frame(width: 18, height: 18)
                                        .overlay(Circle().strokeBorder(.black.opacity(0.08)))
                                    Text(colorSummary)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Toggle(isOn: $settings.lyricsFlowEnabled) {
                                Text("流光字体")
                            }
                            if settings.lyricsFlowEnabled {
                                Button {
                                    colorTarget = .flowFrom
                                    showColorPicker = true
                                } label: {
                                    HStack {
                                        Text("起始颜色")
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        Circle()
                                            .fill(settings.flowFromColor)
                                            .frame(width: 18, height: 18)
                                            .overlay(Circle().strokeBorder(.black.opacity(0.08)))
                                        Text(settings.lyricsFlowFrom.uppercased())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Button {
                                    colorTarget = .flowTo
                                    showColorPicker = true
                                } label: {
                                    HStack {
                                        Text("末尾颜色")
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        Circle()
                                            .fill(settings.flowToColor)
                                            .frame(width: 18, height: 18)
                                            .overlay(Circle().strokeBorder(.black.opacity(0.08)))
                                        Text(settings.lyricsFlowTo.uppercased())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Button("恢复默认颜色") {
                                settings.lyricsColor = ""
                            }
                            .disabled(settings.lyricsColor.isEmpty)
                        }
                    }
                    Section {
                        Text("只作用于歌词与翻译行，界面其它地方保持系统字体。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.insetGrouped)
            }
            .padding(.top, 6)
            .navigationTitle("歌词显示")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            // 颜色调色盘：亮色/深色各存一份，确认后才写回。
            .sheet(isPresented: $showColorPicker) {
                LyricColorPickerSheet(target: colorTarget)
                    .environmentObject(settings)
            }
            #if os(iOS)
            // 用 UIKit 的文档选择器：SwiftUI 的 .fileImporter 放在 sheet 里会卡在文件页不回调。
            .sheet(isPresented: $showImporter) {
                FontDocumentPicker(types: importTypes) { result in
                    showImporter = false
                    handleImport(result)
                }
            }
            #else
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: importTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    handleImport(.success(url))
                case .failure(let error):
                    handleImport(.failure(error))
                }
            }
            #endif
            .alert("字体导入失败", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("好", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
        }
        #if os(iOS)
        .presentationDetents([.height(460), .large])
        .presentationDragIndicator(.visible)
        #endif
    }

    /// 导入结果统一在这里收口：取消不算错误，其它错误弹窗。
    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            do {
                let imported = try LyricFont.importFont(from: url)
                UserDefaults.standard.set(imported.displayName, forKey: SettingsManager.Keys.lyricsFontDisplayName)
                settings.lyricsFontName = imported.postScriptName
            } catch {
                importError = error.localizedDescription
            }
        case .failure(let error):
            if error is CancellationError { return }
            importError = error.localizedDescription
        }
    }

    /// `.font` 在部分系统上只认已安装字体，这里把常见字体格式都放开，
    /// 真伪交给 `LyricFont.importFont` 用 CoreText 判断。
    private var importTypes: [UTType] {
        var types: [UTType] = [.font, .data]
        for identifier in ["public.truetype-font", "public.opentype-font", "public.truetype-ttf-font",
                           "public.truetype-otf-font", "public.truetype-collection-font",
                           "com.microsoft.truetype", "com.apple.truetype"] {
            if let type = UTType(identifier) { types.append(type) }
        }
        return types
    }
}
