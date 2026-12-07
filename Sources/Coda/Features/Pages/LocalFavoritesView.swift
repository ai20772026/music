import SwiftUI

struct LocalFavoritesView: View {
    @ObservedObject private var favorites = LocalFavoritesStore.shared
    @State private var filter = ""
    @State private var sort = MusicLibrarySort.original

    private let player = PlayerService.shared
    private var trackLayout = MusicLibraryTrackLayout()
    private var displayedTracks: [Track] {
        sort.tracks(favorites.tracks, matching: filter)
    }
    private var playableTracks: [Track] {
        displayedTracks.filter { !$0.isLocalOnly }
    }

    var body: some View {
        TrackListScrollView(trackIDs: displayedTracks.map(\.id), style: .compact,
                            spacing: Theme.Spacing.component) {
            VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                if trackLayout.usesPanel {
                    MusicLibraryHeader(title: "本地收藏夹", icon: "bookmark.fill",
                                       tracks: favorites.tracks, filter: $filter, sort: $sort) {
                        playDisplayedTracks()
                    }
                } else {
                    HStack {
                        Text("\(favorites.tracks.count) 首歌曲")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            playDisplayedTracks()
                        } label: {
                            Label("播放全部", systemImage: "play.fill")
                                .font(Theme.Typography.body.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(playableTracks.isEmpty)
                    }
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .pageHeaderTopPadding(Theme.Spacing.control)
                }

                if let error = favorites.loadError {
                    ErrorStateView(message: "本地收藏夹读取失败：\(error)",
                                   retry: { favorites.reload() })
                }
                if favorites.tracks.isEmpty {
                    EmptyStateView(icon: "bookmark", title: "本地收藏夹还是空的",
                                   subtitle: "在任意歌曲的菜单中选择“添加到本地收藏夹”")
                        .frame(minHeight: 300)
                }
            }
        } rows: { layout in
            TrackListView(tracks: displayedTracks,
                          style: trackLayout.usesPanel ? .likedMusic : .compact,
                          showsLikeButton: true,
                          showsAlbumSubtitle: trackLayout.usesPanel,
                          columns: trackLayout.columns,
                          context: .recents,
                          layout: layout)
                .environment(\.trackSourceControlsEnabled, true)
        } footer: {
            PlayerClearanceSpacer()
        }
        .navigationTitle("本地收藏夹")
        .musicLibraryNavigationTitle("本地收藏夹", enabled: trackLayout.usesPanel)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func playDisplayedTracks() {
        guard !playableTracks.isEmpty else {
            ToastCenter.shared.show("没有可播放的本地收藏歌曲")
            return
        }
        if playableTracks.count < displayedTracks.count {
            ToastCenter.shared.show("未匹配音源的歌曲已保留在收藏中，暂不可播放")
        }
        player.play(tracks: playableTracks, source: .none, context: .recents)
    }
}
