import SwiftUI

/// The explore page's browse content: every enabled platform's charts, then one
/// two-row cover shelf per playlist category with all platforms' playlists.
struct ExploreShelves: View {
    @EnvironmentObject private var account: AccountStore
    @ObservedObject private var aggregate = AggregateMode.shared
    @ObservedObject private var catalog = ExploreCatalog.shared

    var body: some View {
        LazyVStack(alignment: .leading, spacing: HomeLayout.sectionSpacing) {
            if aggregate.browsingProviders.contains(where: { $0.supports(.toplists) }) { ExploreToplists(providers: aggregate.browsingProviders) }
            ForEach(catalog.categories) { category in
                ExploreCategoryShelf(category: category)
            }
        }
        .task(id: ExploreCatalog.providers) { await catalog.load() }
    }
}

/// The charts of every aggregated platform in one shelf.
private struct ExploreToplists: View {
    let providers: [MusicProvider]
    private var phoneLayout = PhonePageLayout()
    @ObservedObject private var model = HomeViewModel.aggregateToplists

    init(providers: [MusicProvider]) { self.providers = providers }

    var body: some View {
        // The container keeps the shelf exactly one row of the lazy stack.
        VStack(alignment: .leading, spacing: 0) {
            HomeToplistsSection(model: model, contentInset: phoneLayout.contentInset)
            if model.toplists.isEmpty, !model.loadingModules.contains(.toplists) {
                HStack(spacing: Theme.Spacing.control) {
                    Text("暂无内容").foregroundStyle(.secondary)
                    Button("重试") { Task { await model.loadToplists(of: providers, force: true) } }
                }
                .font(Theme.Typography.secondary)
                .frame(maxWidth: .infinity, minHeight: 64)
            }
        }
        .environment(\.denseTrackRows, true)
        .accessibilityIdentifier("exploreToplists")
        .task(id: providers) { await model.loadToplists(of: providers) }
    }
}

private struct ExploreCategoryShelf: View {
    let category: ExploreCategory
    private var phoneLayout = PhonePageLayout()
    @Environment(\.openDestination) private var openDestination
    @ObservedObject private var model: ExploreCategoryModel

    init(category: ExploreCategory) {
        self.category = category
        model = .shared(category.title)
    }

    /// Same cover size as the home shelves and radar cards.
    private var cardWidth: CGFloat { HomeLayout.coverSize }

    var body: some View {
        VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
            SectionHeader(title: LocalizedStringKey(category.title), action: {
                openDestination(.exploreCategory(category.title))
            })
                .frame(maxWidth: .infinity, minHeight: HomeLayout.headerHeight, alignment: .leading)
                .padding(.horizontal, phoneLayout.contentInset)

            if model.items.isEmpty, let error = model.errorMessage {
                HStack(spacing: Theme.Spacing.control) {
                    Text(error).foregroundStyle(.secondary).lineLimit(2)
                    Button("重试") { Task { await model.refresh(category, force: true) } }
                }
                .font(Theme.Typography.secondary)
                .frame(maxWidth: .infinity, minHeight: 64)
                .padding(.horizontal, phoneLayout.contentInset)
            } else if model.items.isEmpty, !model.isLoading, model.isSettled {
                Text("暂无歌单")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                HomeCoverShelf(items: model.items, loading: pageLoading, cardWidth: cardWidth) { item in
                    NavigationLink(value: Destination.playlist(item.playlist.id)) {
                        PlaylistCoverCard(playlist: item.playlist, size: cardWidth,
                                          cornerRadius: HomeLayout.coverCornerRadius, badge: item.provider) {
                            Task { await ExplorePlayback.play(item.playlist, provider: item.provider) }
                        }
                    }
                    .buttonStyle(.interactiveCard)
                }
            }
        }
        .accessibilityIdentifier("exploreShelf-\(category.title)")
        .task(id: ExploreCategoryModel.refreshKey(of: category)) { await model.refresh(category) }
    }

    private var pageLoading: HorizontalPageLoading {
        .init(hasMore: model.hasMore, isLoading: model.isLoading, error: model.errorMessage,
              loadMore: { await model.loadMore() }, revision: model.revision)
    }
}

/// The full playlist list of one 精选 category, opened from its shelf header.
struct ExploreCategoryView: View {
    let title: String
    private var phoneLayout = PhonePageLayout()
    @EnvironmentObject private var account: AccountStore
    @ObservedObject private var aggregate = AggregateMode.shared
    @ObservedObject private var catalog = ExploreCatalog.shared
    @ObservedObject private var model: ExploreCategoryModel

    init(category: String) {
        title = category
        model = .shared(category)
    }

    var body: some View {
        let category = catalog.category(titled: title) ?? ExploreCategory(title: title, sources: [])
        ScenePreservingScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.section) {
                CardGrid {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        NavigationLink(value: Destination.playlist(item.playlist.id)) {
                            PlaylistCoverCard(playlist: item.playlist, badge: item.provider) {
                                Task { await ExplorePlayback.play(item.playlist, provider: item.provider) }
                            }
                        }
                        .buttonStyle(.cardPress)
                        .staggeredAppearance(index: index % 10, id: "explore-category-\(item.id)")
                    }
                }
                .padding(.horizontal, phoneLayout.contentInset)
                .pageHeaderTopPadding(8)

                if model.isLoading {
                    ProgressView().controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Spacing.phonePage)
                } else if let error = model.errorMessage {
                    ErrorStateView(message: error) { Task { await model.loadMore() } }
                } else if model.hasMore {
                    Color.clear.frame(height: 1)
                        .onAppear { Task { await model.loadMore() } }
                } else if model.items.isEmpty, model.isSettled {
                    EmptyStateView(icon: "music.note.list", title: "暂无歌单")
                        .padding(.vertical, Theme.Spacing.section)
                }

                PlayerClearanceSpacer()
            }
        }
        .navigationTitle(LocalizedStringKey(title))
        .task { await catalog.load() }
        .task(id: ExploreCategoryModel.refreshKey(of: category)) { await model.refresh(category) }
    }
}

struct ProviderPlaylistCategoriesView: View {
    let provider: MusicProvider
    @ObservedObject private var catalog = ExploreCatalog.shared

    private var categories: [ExploreCategory] { catalog.otherCategories(of: provider) }

    var body: some View {
        ScenePreservingScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.small) {
                ForEach(categories) { category in
                    if let feed = category.sources.first?.feed {
                        NavigationLink(value: Destination.providerPlaylistCategory(provider, category.title, feed)) {
                            HStack {
                                Text(category.title)
                                    .font(Theme.Typography.body)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, Theme.Spacing.page)
                            .frame(minHeight: 56)
                            .contentShape(Rectangle())
                            .background(.ultraThinMaterial,
                                        in: RoundedRectangle(cornerRadius: Theme.Radius.standard, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, Theme.Spacing.component)
                    }
                }

                if provider == .qq && catalog.isLoadingQQCategories {
                    ProgressView().controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Spacing.section)
                } else if provider == .qq, let error = catalog.qqCategoriesError {
                    ErrorStateView(message: error) { Task { await catalog.load(force: true) } }
                } else if categories.isEmpty && (provider != .qq || catalog.hasLoadedQQCategories) {
                    EmptyStateView(icon: "music.note.list", title: "暂无其他公开歌单分类")
                        .padding(.vertical, Theme.Spacing.section)
                }

                PlayerClearanceSpacer()
            }
        }
        .navigationTitle("其他歌单")
        .background {
            FlowingPalettePageBackground(
                palette: provider.palette,
                paletteKey: "provider-\(provider.rawValue)"
            )
        }
        .accessibilityIdentifier("provider-playlist-category-picker-\(provider.rawValue)")
        .task { await catalog.load() }
    }
}

struct ProviderPlaylistCategoryView: View {
    let provider: MusicProvider
    let title: String
    private let category: ExploreCategory
    private var phoneLayout = PhonePageLayout()
    @StateObject private var model: ExploreCategoryModel

    init(provider: MusicProvider, title: String, feed: ExploreFeed) {
        self.provider = provider
        self.title = title
        category = ExploreCategory(title: title, sources: [.init(provider: provider, feed: feed)])
        _model = StateObject(wrappedValue: ExploreCategoryModel())
    }

    var body: some View {
        ScenePreservingScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.section) {
                CardGrid {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        NavigationLink(value: Destination.playlist(item.playlist.id)) {
                            PlaylistCoverCard(playlist: item.playlist, badge: item.provider) {
                                Task { await ExplorePlayback.play(item.playlist, provider: item.provider) }
                            }
                        }
                        .buttonStyle(.cardPress)
                        .staggeredAppearance(index: index % 10, id: "provider-playlists-\(item.id)")
                    }
                }
                .padding(.horizontal, phoneLayout.contentInset)
                .pageHeaderTopPadding(8)

                if model.isLoading {
                    ProgressView().controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Spacing.phonePage)
                } else if let error = model.errorMessage {
                    ErrorStateView(message: error) { Task { await model.loadMore() } }
                } else if model.hasMore {
                    Color.clear.frame(height: 1)
                        .onAppear { Task { await model.loadMore() } }
                } else if model.items.isEmpty, model.isSettled {
                    EmptyStateView(icon: "music.note.list", title: "暂无歌单")
                        .padding(.vertical, Theme.Spacing.section)
                }

                PlayerClearanceSpacer()
            }
        }
        .navigationTitle(LocalizedStringKey(title))
        .background {
            FlowingPalettePageBackground(
                palette: provider.palette,
                paletteKey: "provider-\(provider.rawValue)"
            )
        }
        .task(id: ExploreCategoryModel.refreshKey(of: category)) { await model.refresh(category) }
    }
}

private enum ExplorePlayback {
    @MainActor
    static func play(_ playlist: PlaylistSummary, provider: MusicProvider) async {
        do {
            let tracks = try await MusicProviderContext.scope(provider) {
                let detail = try await NeteaseAPI.playlistDetail(id: playlist.id)
                if detail.playlist.tracks.isEmpty {
                    return try await NeteaseAPI.songDetails(ids: Array(detail.playlist.trackIds.prefix(500).map(\.id))).songs
                }
                return detail.playlist.tracks
            }
            guard !Task.isCancelled else { return }
            PlayerService.shared.play(tracks: tracks, source: .playlist(playlist.id),
                                      context: .playlist(id: playlist.id, name: playlist.name))
        } catch {
            ToastCenter.shared.show(error.localizedDescription)
        }
    }
}
