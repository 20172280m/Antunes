import SwiftUI

/// A favorite control that lets the system anchor the account list to the
/// control itself. On iOS a native menu keeps the arrow attached to the
/// pressed heart/star (including inside scrollable lists and custom chrome).
struct FavoriteAccountButton<Label: View>: View {
    let track: Track
    @ViewBuilder let label: () -> Label
    @EnvironmentObject private var account: AccountStore
    @ObservedObject private var likedModel = AllPlatformLikedModel.shared

    var body: some View {
        #if os(iOS)
        if PlaybackSources.shared.savedAccounts().count > 1 {
            Menu {
                FavoriteAccountMenuItems(track: track)
            } label: {
                label()
            }
            // Let the native menu animate from the original control frame.
            .buttonStyle(.plain)
            .task { likedModel.load() }
        } else {
            directButton
        }
        #else
        directButton
        #endif
    }

    private var directButton: some View {
        Button {
            Task { await account.toggleLike(track: track) }
        } label: {
            label()
        }
        .buttonStyle(.pressable)
    }
}

/// Shared account choices for the anchored favorite menus. The current
/// account toggles immediately; every other signed-in account goes through
/// the cross-platform matcher.
struct FavoriteAccountMenuItems: View {
    let track: Track
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var likePicker = CrossPlatformLikePickerState.shared
    @ObservedObject private var likedModel = AllPlatformLikedModel.shared

    private var currentKey: String? {
        let platform = account.activePlatform
        let id: String?
        switch platform {
        case .qq: id = QQMusicAuth.shared.uin
        case .netease: id = account.authenticatedAccountID.map(String.init)
        default: id = ExtraPlatformAuthStore.shared.activeAccountID
        }
        return OtherAccountPlaylistsModel.activeAccountKey(platform: platform, accountID: id)
    }

    var body: some View {
        Button((account.isLiked(track) ? "取消喜欢" : "收藏") + " · " + account.activePlatform.displayName + "（当前账号）") {
            Task { await account.toggleLike(track: track, chooseAccount: false) }
        }
        ForEach(PlaybackSources.shared.savedAccounts().filter { $0.key != currentKey }, id: \.key) { row in
            let platform = row.platform.platform
            let nickname = AllPlatformLikedModel.profile(for: row, platform: platform).name
            let label = "\(platform.displayName) · \(nickname)"
            let likedEntries = likedModel.likedEntries(for: row.key, matching: track)
            if let likedEntries {
                if likedEntries.isEmpty {
                    Button("收藏 · \(label)") {
                        Task { await likePicker.add(track, platform: platform, accountID: row.id) }
                    }
                } else {
                    Button("取消喜欢 · \(label)") {
                        Task {
                            await likePicker.remove(track, platform: platform,
                                                    accountID: row.id, likedCandidates: likedEntries)
                        }
                    }
                }
            } else if likedModel.isLoading {
                Button("同步收藏状态… · \(label)") {}
                    .disabled(true)
            } else {
                Button("同步失败，点此重试 · \(label)") {
                    likedModel.load(force: true)
                }
            }
        }
    }
}
