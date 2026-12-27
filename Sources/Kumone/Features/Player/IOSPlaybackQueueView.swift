import SwiftUI

#if os(iOS)
private struct EditRepeatCountKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var editRepeatCount: () -> Void {
        get { self[EditRepeatCountKey.self] }
        set { self[EditRepeatCountKey.self] = newValue }
    }
}

// 由常驻页面呈现输入框，让系统菜单和自制玻璃菜单都能先行关闭。
struct RepeatCountPresenter: ViewModifier {
    @EnvironmentObject private var player: PlayerService
    @State private var showing = false
    @State private var input = ""
    @State private var trackID: Int?

    func body(content: Content) -> some View {
        content
            .environment(\.editRepeatCount, {
                trackID = player.currentTrack?.id
                input = player.repeatPassesLeft > 0 ? String(player.repeatPassesLeft) : ""
                showing = true
            })
            .alert("单曲循环次数", isPresented: $showing) {
                TextField("输入正整数", text: $input).keyboardType(.numberPad)
                Button("取消", role: .cancel) {}
                Button("确定") {
                    guard let count = Int(input), count > 0, let trackID, trackID == player.currentTrack?.id else { return }
                    player.applyPlaybackMode(.loopOne, passes: count)
                }
                .disabled((Int(input) ?? 0) <= 0 || trackID != player.currentTrack?.id)
            } message: {
                Text("包含当前这一遍，播完后恢复列表循环。选择「单曲循环」可无限循环。")
            }
    }
}

struct RepeatCountButton: View {
    @EnvironmentObject private var player: PlayerService
    @Environment(\.editRepeatCount) private var edit

    var body: some View {
        Button(action: edit) {
            if player.repeatPassesLeft > 0 {
                Label("单曲循环次数 · 剩余 \(player.repeatPassesLeft) 遍", systemImage: "number")
            } else {
                Label("单曲循环次数", systemImage: "number")
            }
        }
        .disabled(player.isFMMode || player.isStyleRadioMode || player.currentTrack == nil)
    }
}

struct QueuePlaylistButton: View {
    @EnvironmentObject private var player: PlayerService
    @Environment(\.openDestination) private var openDestination
    var close: () -> Void = {}

    var body: some View {
        if let origin = player.playlistOrigin, !player.isFMMode, !player.isStyleRadioMode, !player.playbackList.isEmpty {
            Button {
                let track = player.currentTrack
                let platform = track.map { CrossPlatformTrackMatcher.originPlatform(for: $0) }
                close()
                openDestination(.queuePlaylist(origin.target, track?.id, platform, UUID()))
            } label: {
                Text(verbatim: origin.label)
                    .font(.subheadline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityHint("打开来源歌单并定位正在播放的歌曲")
        }
    }
}

// 目标页使用独立的导航标识。未找到当前歌曲时保持新页面的初始位置。
struct QueuePlaylistPage: View {
    let target: QueuePlaylistOrigin.Target
    let trackID: Int?
    let platform: MusicPlatform?
    @State private var located = false

    var body: some View {
        ScrollViewReader { proxy in
            page.environment(\.queuePlaylistLocator, locator(proxy))
        }
    }

    private func locator(_ proxy: ScrollViewProxy) -> QueuePlaylistLocator? {
        guard !located, let trackID else { return nil }
        return QueuePlaylistLocator(trackID: trackID, platform: platform) { entryID in
            guard !located else { return }
            located = true
            if let entryID { proxy.scrollTo(entryID, anchor: .center) }
            else { proxy.scrollTo(trackID, anchor: .center) }
        }
    }

    @ViewBuilder private var page: some View {
        switch target {
        case .playlist(let id, let platform, let chart, let radar, let liked, let owner):
            PlaylistDetailView(playlistID: id, isLikedList: liked, recommendationContext: radar ? .radar : nil,
                               openedFromChart: chart, sourcePlatform: platform, otherOwner: owner)
        case .qq(let playlist, let publicRead, let accountID, let ownerName):
            if let accountID {
                QQPlaylistDetailView(playlist: playlist,
                    credentialsOverride: QQMusicAuth.shared.savedPlaybackAccounts().first { $0.id == accountID }?.credentials ?? [:],
                    accountUinOverride: accountID, ownerNameOverride: ownerName, publicRead: publicRead)
            } else {
                QQPlaylistDetailView(playlist: playlist, publicRead: publicRead)
            }
        case .local(let id): LocalPlaylistDetailView(playlistID: id)
        case .liked: AllPlatformLikedView()
        }
    }
}

struct IOSPlaybackQueueView: View {
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if #available(iOS 16.4, *) {
            content
                .modifier(RepeatCountPresenter())
                .modifier(ReadableGlassSheet())
                .presentationDetents([.fraction(0.78), .large])
                .presentationDragIndicator(.visible)
                .presentationContentInteraction(.scrolls)
        } else {
            content
                .modifier(RepeatCountPresenter())
                .modifier(ReadableGlassSheet())
                .presentationDetents([.fraction(0.78), .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var content: some View {
        let entries = player.playbackList
        return VStack(spacing: 0) {
            HStack {
                Text("播放列表").font(.headline).fixedSize().accessibilityAddTraits(.isHeader)
                QueuePlaylistButton { dismiss() }
                Spacer()
                Button("完成") { dismiss() }.fixedSize()
            }
            .padding(.top, 22)
            .padding(.bottom, 10)
            .padding(.horizontal, 20)

            // 数量和播放模式固定在顶部（在 ScrollView 之外），列表滚动时不跟着走。
            HStack {
                Text("\(entries.count) 首歌曲")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Menu {
                    modeOption("随机播放", .shuffle)
                    modeOption("列表循环", .loopAll)
                    modeOption("单曲循环", .loopOne)
                    RepeatCountButton()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: playbackModeSymbol)
                            .font(.system(size: 13, weight: .semibold))
                        Text(playbackMode)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(Theme.accent)
                }
                .disabled(player.isFMMode || player.isStyleRadioMode)
                .accessibilityLabel("选择播放模式")
                .accessibilityValue(Text(playbackMode))
            }
            .font(.subheadline)
            .padding(.horizontal, 20)
            .padding(.bottom, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        PlaybackHandoffList()
                        ForEach(entries) { entry in
                            PlaybackQueueRow(entry: entry)
                                .id(entry.id)
                        }
                        if entries.isEmpty {
                            Text("播放队列是空的")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 160)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .scrollIndicators(.hidden)
                .overlay(alignment: .bottomTrailing) {
                    if let current = entries.first(where: \.isCurrent) {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut) {
                                proxy.scrollTo(current.id, anchor: .center)
                            }
                        } label: {
                            LocateGlyph(size: 20, color: Theme.accent)
                                .frame(width: 38, height: 38)
                                .background(.primary.opacity(0.06), in: Circle())
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel("定位当前歌曲")
                        .padding(.trailing, 64)
                        .padding(.bottom, 88)
                    }
                }
                .onAppear {
                    guard let current = entries.first(where: \.isCurrent) else { return }
                    DispatchQueue.main.async {
                        proxy.scrollTo(current.id, anchor: .center)
                    }
                }
            }
        }
        .overlay(alignment: .top) {
            if let toast = toasts.current {
                ToastView(toast: toast).padding(.top, 8)
            }
        }
    }

    private var playbackMode: LocalizedStringKey {
        switch currentMode {
        case .shuffle: return "随机播放"
        case .loopAll: return "列表循环"
        case .loopOne: return "单曲循环"
        }
    }

    private var playbackModeSymbol: String {
        switch currentMode {
        case .shuffle: return "shuffle"
        case .loopAll: return "repeat"
        case .loopOne: return "repeat.1"
        }
    }

    private var currentMode: PlayerService.PlaybackMode {
        if player.shuffleEnabled { return .shuffle }
        switch player.repeatMode {
        case .off, .all: return .loopAll
        case .one: return .loopOne
        }
    }

    @ViewBuilder
    private func modeOption(_ title: LocalizedStringKey, _ mode: PlayerService.PlaybackMode) -> some View {
        Button {
            player.applyPlaybackMode(mode)
        } label: {
            if currentMode == mode {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

private struct PlaybackQueueRow: View {
    let entry: PlaybackQueuePlan.ListEntry
    private var track: Track { entry.track }
    @ScaledMetric(relativeTo: .body) private var artworkSize: CGFloat = 44

    @EnvironmentObject private var player: PlayerService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: 2) {
            Button {
                player.jumpToPlaylistEntry(entry)
                dismiss()
            } label: {
                HStack(spacing: 10) {
                    CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(96), animated: false)
                        .frame(width: artworkSize, height: artworkSize)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(entry.isCurrent ? Theme.accent : .primary)
                            .lineLimit(1)
                        Text(track.artistNames)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if entry.isCurrent {
                        PlayingIndicator(animating: player.isPlaying)
                    }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(entry.isCurrent ? .isSelected : [])

            if !entry.isCurrent {
                Button {
                    player.removePlaylistEntry(entry)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("从队列移除：\(track.name)")
            }
        }
        .padding(.leading, 8)
    }
}
#endif
