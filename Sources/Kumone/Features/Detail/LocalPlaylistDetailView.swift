import SwiftUI

struct LocalPlaylistsListView: View {
    @ObservedObject private var store = LocalPlaylistStore.shared
    @AppStorage("libraryShowsCreatedPlaylists") private var showsCreated = true
    private var visiblePlaylists: [LocalPlaylist] {
        #if os(iOS)
        store.playlists.filter { !showsCreated || $0.inCreated != true }
        #else
        store.playlists
        #endif
    }
    @State private var showNewAlert = false
    @State private var newName = ""

    var body: some View {
        List {
            if visiblePlaylists.isEmpty {
                Section {
                    Button {
                        showNewAlert = true
                    } label: {
                        Label("创建本地聚合歌单", systemImage: "plus.circle")
                            .font(.subheadline)
                    }
                } footer: {
                    Text("可在任意平台歌曲菜单中「收藏到歌单」加入本地聚合歌单。")
                }
            } else {
                ForEach(visiblePlaylists) { lp in
                    NavigationLink(value: Destination.localPlaylist(lp.id)) {
                        HStack(spacing: 12) {
                            Group {
                                if let url = lp.coverURL {
                                    CachedAsyncImage(url: url.absoluteString.resizedImageURL(120), animated: false)
                                } else {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Theme.accent.opacity(0.14))
                                        Image(systemName: "square.stack.3d.up.fill")
                                            .font(.system(size: 16))
                                            .foregroundStyle(Theme.accent)
                                    }
                                }
                            }
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(lp.name)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text("本地聚合 · \(lp.entries.count) 首")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("本地聚合")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    newName = ""
                    showNewAlert = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新建本地聚合歌单")
            }
        }
        .alert("新建本地聚合歌单", isPresented: $showNewAlert) {
            TextField("歌单名称", text: $newName)
            Button("取消", role: .cancel) { newName = "" }
            Button("创建") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                newName = ""
                guard !name.isEmpty else { return }
                let created = store.createPlaylist(name: name)
                ToastCenter.shared.show("已创建本地聚合歌单「\(created.name)」")
            }
        }
    }
}

struct LocalPlaylistDetailView: View {
    let playlistID: String

    @ObservedObject private var store = LocalPlaylistStore.shared
    @ObservedObject private var player = PlayerService.shared
    @ObservedObject private var settings = SettingsManager.shared
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    private var coverPreference = CollectionCoverPreference()
    #endif
    @State private var searchText = ""
    @State private var showSearch = false
    @State private var showRenameAlert = false
    @State private var showDeleteConfirm = false
    @State private var showRemoveSheet = false
    @State private var draftName = ""
    @State private var draftDesc = ""

    private var playlist: LocalPlaylist? {
        store.playlist(id: playlistID)
    }

    private var entries: [LocalPlaylistEntry] {
        let base = playlist?.entries ?? []
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.track.name.localizedCaseInsensitiveContains(q)
                || $0.track.artistNames.localizedCaseInsensitiveContains(q)
                || $0.originPlatform.shortBadge.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        Group {
            if let playlist {
                content(for: playlist)
            } else {
                EmptyStateView(icon: "music.note.list", title: "歌单不存在或已删除")
            }
        }
        .navigationTitle(playlist?.name ?? "本地聚合歌单")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        #if os(iOS)
        .sheet(isPresented: $showRenameAlert) {
            if let playlist { LocalPlaylistEditor(playlist: playlist) }
        }
        #else
        .alert("编辑本地聚合歌单", isPresented: $showRenameAlert) {
            TextField("歌单名称", text: $draftName)
            TextField("简介（可选）", text: $draftDesc)
            Button("取消", role: .cancel) {}
            Button("保存") {
                store.renamePlaylist(id: playlistID, name: draftName, description: draftDesc)
            }
        }
        #endif
        .confirmationDialog("删除此本地聚合歌单？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("删除歌单", role: .destructive) {
                store.deletePlaylist(id: playlistID)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后也会通过 iCloud 从其他设备同步移除。")
        }
        .sheet(isPresented: $showRemoveSheet) {
            NavigationStack {
                List {
                    ForEach(entries) { entry in
                        HStack(spacing: 12) {
                            CachedAsyncImage(url: entry.track.album.picUrl?.resizedImageURL(96), animated: false)
                                .frame(width: 40, height: 40)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.track.name)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text("\(entry.track.artistNames) · \(entry.originPlatform.shortBadge)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                store.removeEntry(id: entry.id, from: playlistID)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .navigationTitle("管理歌曲")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { showRemoveSheet = false }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func content(for playlist: LocalPlaylist) -> some View {
        let tracks = playlist.activeTracks
        let filtered = entries.map(\.track)
        #if os(iOS)
        GeometryReader { geo in
            let isLandscape = HomeView.splitsLandscape(geo.size)
            let leftWidth = isLandscape ? max(240, min(420, geo.size.width * 0.42)) : nil
            let styleRaw = coverPreference.style(landscape: geo.size.width > geo.size.height)
            let gradientStyle = CollectionGradientStyle(rawValue: styleRaw)
            Group {
                if let gradientStyle {
                    GradientCollectionPage(
                        width: geo.size.width,
                        landscapeLeftWidth: leftWidth,
                        coverURL: playlist.coverURL?.absoluteString.resizedImageURL(1200) ?? playlist.coverURL,
                        style: gradientStyle,
                        portraitSquareCover: true,
                        coverFlowItems: gradientStyle == .coverFlow ? tracks.map { track in
                            CoverFlowStripItem(
                                id: String(track.id),
                                coverURL: track.album.picUrl?.resizedImageURL(768),
                                title: track.name,
                                subtitle: track.artistNames
                            )
                        } : [],
                        coverFlowOpen: { index in
                            guard tracks.indices.contains(index) else { return }
                            for e in playlist.entries { e.hydratePlaybackMetadata() }
                            player.play(tracks: tracks, source: .playlist(0),
                                        startAt: tracks[index],
                                        context: .playlist(id: 0, name: playlist.name))
                        },
                        title: playlist.name,
                        author: "本地聚合 · \(tracks.count) 首",
                        description: playlist.description.isEmpty ? nil : playlist.description,
                        canPlay: !tracks.isEmpty,
                        play: {
                            for e in playlist.entries { e.hydratePlaybackMetadata() }
                            player.play(tracks: tracks, source: .playlist(0), context: .playlist(id: 0, name: playlist.name))
                        },
                        shuffle: {
                            for e in playlist.entries { e.hydratePlaybackMetadata() }
                            player.playShuffled(tracks: tracks, source: .playlist(0), context: .playlist(id: 0, name: playlist.name))
                        },
                        searchLabel: "在歌单内查找",
                        search: { showSearch.toggle() }
                    ) {
                        actionTools(playlist: playlist, tracks: tracks)
                    } rows: {
                        trackRows(tracks: tracks, filtered: filtered)
                    }
                } else {
                    classicScrollContent(playlist: playlist, tracks: tracks, filtered: filtered)
                }
            }
            .toolbarBackground(gradientStyle != nil ? .hidden : .automatic, for: .navigationBar)
        }
        #else
        classicScrollContent(playlist: playlist, tracks: tracks, filtered: filtered)
        #endif
    }

    @ViewBuilder
    private func actionTools(playlist: LocalPlaylist, tracks: [Track]) -> some View {
        HStack(spacing: 10) {
            Text("\(tracks.count) 首跨平台歌曲")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            if !tracks.isEmpty {
                Button {
                    showRemoveSheet = true
                } label: {
                    Label("管理", systemImage: "checklist")
                        .font(.footnote.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Button {
                draftName = playlist.name
                draftDesc = playlist.description
                showRenameAlert = true
            } label: {
                Image(systemName: "pencil")
                    .font(.footnote.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            #if os(iOS)
            .accessibilityLabel("编辑封面、简介和显示位置")
            #endif
            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                Image(systemName: "trash")
                    .font(.footnote.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func trackRows(tracks: [Track], filtered: [Track]) -> some View {
        VStack(spacing: 12) {
            if showSearch {
                TextField("搜索歌曲 / 歌手 / 平台", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 16)
            }
            if filtered.isEmpty {
                EmptyStateView(icon: "music.note.list", title: tracks.isEmpty ? "暂无歌曲" : "没有匹配的歌曲", subtitle: tracks.isEmpty ? "可在任意平台歌曲菜单中「收藏到歌单」加入" : nil)
                    .padding(.vertical, 32)
            } else {
                TrackListView(tracks: filtered)
                    .padding(.horizontal, Theme.Layout.contentInset - 10)
            }
        }
    }

    private func classicScrollContent(playlist: LocalPlaylist, tracks: [Track], filtered: [Track]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 16) {
                    Group {
                        if let url = playlist.coverURL?.absoluteString.resizedImageURL(480) ?? playlist.coverURL {
                            CachedAsyncImage(url: url, animated: false)
                        } else {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Theme.accent.opacity(0.14))
                                Image(systemName: "square.stack.3d.up.fill")
                                    .font(.system(size: 32))
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                    }
                    .frame(width: 112, height: 112)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(playlist.name)
                            .font(.title3.bold())
                            .lineLimit(2)
                        Text("本地聚合 · \(tracks.count) 首")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if !playlist.description.isEmpty {
                            Text(playlist.description)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        HStack(spacing: 8) {
                            Button {
                                for e in playlist.entries { e.hydratePlaybackMetadata() }
                                player.play(tracks: tracks, source: .playlist(0), context: .playlist(id: 0, name: playlist.name))
                            } label: {
                                Label("播放全部", systemImage: "play.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(tracks.isEmpty)
                            Button {
                                for e in playlist.entries { e.hydratePlaybackMetadata() }
                                player.playShuffled(tracks: tracks, source: .playlist(0), context: .playlist(id: 0, name: playlist.name))
                            } label: {
                                Label("随机播放", systemImage: "shuffle")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(tracks.isEmpty)
                            Button {
                                showSearch.toggle()
                            } label: {
                                Image(systemName: "magnifyingglass")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                actionTools(playlist: playlist, tracks: tracks)
                    .padding(.horizontal, 16)
                trackRows(tracks: tracks, filtered: filtered)
            }
            .padding(.bottom, 24)
        }
    }
}
