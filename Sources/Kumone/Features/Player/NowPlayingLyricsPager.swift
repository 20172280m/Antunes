import SwiftUI

#if os(iOS)
/// The iPhone now-playing lyrics with the song's comments one page to their
/// right: swipe left for the comments, right for the lyrics again. Songs
/// without a public thread (cloud uploads) show the lyrics alone.
///
/// Paged by hand rather than with a paged `TabView`: the page controller
/// rubber-bands to the right on its first page, which dragged the lyrics
/// sideways. Here the lyrics page has a hard wall on its right — a right
/// swipe never moves it — and leaving the player is that swipe's meaning.
struct NowPlayingLyricsPager<Lyrics: View>: View {
    private enum Page: Hashable {
        case lyrics, comments
    }

    /// Whether the lyrics are on screen. Hiding them returns to the lyrics
    /// page, so they open on the lyrics next time.
    let isShown: Bool
    /// The layout's horizontal margin. Pages slide edge to edge across it
    /// and keep it inside.
    let horizontalInset: CGFloat
    private let lyrics: Lyrics

    @EnvironmentObject private var player: PlayerService
    @Environment(\.dismissNowPlayingAction) private var dismissNowPlaying
    @State private var page = Page.lyrics
    /// Finger offset while dragging, always clamped into the page the drag
    /// started on, so the lyrics page cannot be pushed past its right edge.
    @State private var dragOffset: CGFloat = 0
    /// The drag was judged horizontal, so it belongs to paging rather than
    /// to scrolling the page's own content.
    @State private var isHorizontalDrag = false
    /// Presented from here, outside the pager: a sheet raised from inside
    /// one of its pages closed again a moment later, when the pages refreshed.
    @State private var sharedComment: SharedComment?

    init(isShown: Bool, horizontalInset: CGFloat, @ViewBuilder lyrics: () -> Lyrics) {
        self.isShown = isShown
        self.horizontalInset = horizontalInset
        self.lyrics = lyrics()
    }

    var body: some View {
        if let track = player.currentTrack, SongCommentsMenuButton.isAvailable(for: track) {
            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)

                ZStack(alignment: .topLeading) {
                    lyrics
                        .padding(.horizontal, horizontalInset)
                        .frame(width: width, height: proxy.size.height, alignment: .topLeading)
                        .offset(x: pagerOffset(width: width))
                        .allowsHitTesting(page == .lyrics)
                        .accessibilityHidden(page != .lyrics)

                    // The list keeps a 16pt margin of its own.
                    NowPlayingCommentsPage(
                        track: track,
                        isActive: isShown && page == .comments
                    ) { comment in
                        sharedComment = SharedComment(track: track, comment: comment)
                    }
                        .id(track.id)
                        .padding(.horizontal, max(horizontalInset - 16, 0))
                        .frame(width: width, height: proxy.size.height)
                        .offset(x: width + pagerOffset(width: width))
                        .allowsHitTesting(page == .comments)
                        .accessibilityHidden(page != .comments)
                }
                .clipped()
                .simultaneousGesture(horizontalSwipe(width: width))
            }
            .padding(.horizontal, -horizontalInset)
            .overlay(alignment: .bottom) {
                pageIndicator
            }
            .sheet(item: $sharedComment) { shared in
                CommentShareSheet(track: shared.track, comment: shared.comment)
            }
            .onChange(of: isShown) { shown in
                guard !shown, page != .lyrics else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    page = .lyrics
                    dragOffset = 0
                }
            }
        } else {
            // Nothing to page to: the lyrics still answer a right swipe by
            // leaving the player.
            lyrics.simultaneousGesture(exitSwipe)
        }
    }

    /// Slides the pages: the settled page plus whatever the finger added.
    private func pagerOffset(width: CGFloat) -> CGFloat {
        (page == .comments ? -width : 0) + dragOffset
    }

    private func horizontalSwipe(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if !isHorizontalDrag {
                    guard abs(dx) > 12, abs(dx) > abs(dy) * 1.4 else { return }
                    isHorizontalDrag = true
                }
                switch page {
                case .lyrics:
                    // 歌词页右边没有下一页：向左跟手翻评论，向右顶死不位移。
                    dragOffset = min(0, max(-width, dx))
                case .comments:
                    dragOffset = max(0, min(width, dx))
                }
            }
            .onEnded { value in
                // 无论怎样都复位方向锁，免得被打断的手势把下一次纵向滑动当成横向。
                let wasHorizontal = isHorizontalDrag
                isHorizontalDrag = false
                guard wasHorizontal else { return }
                let dx = value.translation.width
                switch page {
                case .lyrics:
                    if dx <= -width * 0.28 {
                        settle(to: .comments)
                    } else if dx >= 56, let dismissNowPlaying {
                        dragOffset = 0
                        dismissNowPlaying()
                    } else {
                        settle(to: .lyrics)
                    }
                case .comments:
                    settle(to: dx >= width * 0.28 ? .lyrics : .comments)
                }
            }
    }

    /// Right swipe with nowhere to page to — the single-page case.
    private var exitSwipe: some Gesture {
        DragGesture(minimumDistance: 16)
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                guard dx > 56, abs(dx) > abs(dy) * 1.4, let dismissNowPlaying else { return }
                dismissNowPlaying()
            }
    }

    private func settle(to target: Page) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
            page = target
            dragOffset = 0
        }
    }

    private var pageIndicator: some View {
        HStack(spacing: 6) {
            ForEach([Page.lyrics, .comments], id: \.self) { item in
                Capsule()
                    .fill(.white.opacity(item == page ? 0.8 : 0.28))
                    .frame(width: item == page ? 14 : 5, height: 5)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: page)
        .padding(.bottom, 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The current song's comments on the now-playing page. They load the
/// first time the page is turned to, not with every song that plays.
private struct SharedComment: Identifiable {
    let track: Track
    let comment: SongComment
    var id: Int { comment.id }
}

private struct NowPlayingCommentsPage: View {
    let track: Track
    let isActive: Bool
    let onShare: (SongComment) -> Void

    @StateObject private var content: SongCommentsContent

    init(track: Track, isActive: Bool, onShare: @escaping (SongComment) -> Void) {
        self.track = track
        self.isActive = isActive
        self.onShare = onShare
        _content = StateObject(wrappedValue: SongCommentsContent(track: track))
    }

    var body: some View {
        SongCommentsList(track: track, content: content, onShare: onShare)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 12)
            .mask(edgeMask)
            .environment(\.colorScheme, .dark)
            .accessibilityIdentifier("nowPlayingComments")
            .onAppear { load(if: needsLoad) }
            // Watching the page and the phase together also restarts a load
            // that ended back at idle, as a cancelled one does, rather than
            // leaving the spinner up until the page is turned again (#214).
            .onChange(of: needsLoad) { load(if: $0) }
    }

    private var needsLoad: Bool { isActive && content.phase == .idle }

    /// Unstructured so that turning back to the lyrics mid-load doesn't
    /// cancel it into an error.
    private func load(if needed: Bool) {
        guard needed else { return }
        Task { await content.loadFirstPage() }
    }

    private var edgeMask: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.03),
                .init(color: .black, location: 0.94),
                .init(color: .clear, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
#endif
