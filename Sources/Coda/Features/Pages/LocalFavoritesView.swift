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
                        .disabled(displayedTracks.isEmpty)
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
        guard !displayedTracks.isEmpty else {
            ToastCenter.shared.show("没有可播放的本地收藏歌曲")
            return
        }
        if displayedTracks.contains(where: \.isLocalOnly) {
            ToastCenter.shared.show("正在按歌名和歌手匹配未匹配的歌曲")
        }
        player.play(tracks: displayedTracks, source: .none, context: .recents)
    }
}
