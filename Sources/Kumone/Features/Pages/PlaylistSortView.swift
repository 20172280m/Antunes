import SwiftUI

#if os(iOS)

/// 「歌单排序」页（iOS 版，对齐安卓端那张面板）：序号 + 名称 + 上下箭头，
/// 底部一条「恢复服务端顺序」。改动即时写入 `PlaylistOrderStore`。
struct PlaylistSortView: View {
    let platform: String
    let items: [NamedPlaylist]
    /// 面板右上角的「新建歌单」（对齐安卓端排序面板标题栏的 ＋）。传 nil 则不显示。
    var onCreate: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var ordered: [NamedPlaylist] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { index, playlist in
                        HStack(spacing: 10) {
                            Text("\(index + 1)")
                                .font(.system(size: 13))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 20, alignment: .center)
                            CachedAsyncImage(url: playlist.coverURL, animated: false)
                                .frame(width: 38, height: 38)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(playlist.name).font(.system(size: 14)).lineLimit(1)
                                Text(playlist.subtitle ?? "\(playlist.trackCount) 首 · \(playlist.source ?? "自建")").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Button { move(index, index - 1) } label: {
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 13, weight: .semibold))
                                    .frame(width: 34, height: 34)
                                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(index == 0)
                            .opacity(index == 0 ? 0.28 : 1)
                            .accessibilityLabel("上移")
                            Button { move(index, index + 1) } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 13, weight: .semibold))
                                    .frame(width: 34, height: 34)
                                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(index == ordered.count - 1)
                            .opacity(index == ordered.count - 1 ? 0.28 : 1)
                            .accessibilityLabel("下移")
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    }
                } footer: {
                    Text("用箭头调整顺序，改完点「完成」。只改本机显示顺序，不会动官方歌单。")
                }
                Section {
                    Button(role: .destructive) {
                        let shown = Set(items.map(\.id))
                        PlaylistOrderStore.setOrder(PlaylistOrderStore.order(for: platform).filter { !shown.contains($0) }, for: platform)
                        ordered = items
                    } label: {
                        Text("恢复服务端顺序")
                    }
                }
            }
            .navigationTitle("歌单排序")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let onCreate {
                        Button {
                            onCreate()
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .accessibilityLabel("新建歌单")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { refreshItems() }
            .onChange(of: items) { _ in refreshItems() }
        }
    }

    private func refreshItems() {
        ordered = PlaylistOrderStore.ordered(items, platform: platform, key: \.id)
    }

    private func move(_ from: Int, _ to: Int) {
        guard to >= 0, to < ordered.count, from != to else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            ordered.swapAt(from, to)
        }
        let ids = ordered.map(\.id)
        let shown = Set(ids)
        PlaylistOrderStore.setOrder(ids + PlaylistOrderStore.order(for: platform).filter { !shown.contains($0) }, for: platform)
    }
}

struct NamedPlaylist: Identifiable, Hashable {
    let id: String
    let name: String
    let trackCount: Int
    var source: String? = nil
    var subtitle: String? = nil
    /// 同「我的」页一致的已处理封面地址；无封面时由两处的图片组件使用同一个占位。
    var coverURL: URL? = nil
}

#endif
