import SwiftUI

struct LocalAlbumFavoritesView: View {
    @ObservedObject private var favorites = LocalAlbumFavoritesStore.shared

    var body: some View {
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                if let error = favorites.loadError {
                    ErrorStateView(message: "本地收藏专辑读取失败：\(error)") {
                        favorites.reload()
                    }
                }
                if favorites.albums.isEmpty {
                    EmptyStateView(icon: "square.stack", title: "还没有本地收藏专辑",
                                   subtitle: "在专辑详情页的更多菜单中添加")
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    CardGrid {
                        ForEach(favorites.albums) { album in
                            NavigationLink(value: Destination.providerAlbum(album.provider, album.albumID)) {
                                CoverCardBody(coverURL: album.coverURL?.resizedImageURL(384),
                                              title: album.name,
                                              subtitle: album.artistName)
                            }
                            .buttonStyle(.cardPress)
                            .contextMenu {
                                Button("从本地收藏中移除", systemImage: "bookmark.slash", role: .destructive) {
                                    do {
                                        try favorites.toggle(album)
                                    } catch {
                                        ToastCenter.shared.show(error.localizedDescription)
                                    }
                                }
                            }
                        }
                    }
                }
                PlayerClearanceSpacer()
            }
            .padding(.horizontal, Theme.Layout.contentInset)
            .padding(.top, Theme.Layout.contentInset)
        }
        .navigationTitle("本地收藏专辑")
        .panelRefresh(key: "local-album-favorites") { _ in favorites.reload() }
    }
}
