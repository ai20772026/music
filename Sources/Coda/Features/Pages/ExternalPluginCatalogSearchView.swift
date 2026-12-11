import SwiftUI

struct ExternalPluginCatalogSearchView: View {
    let query: String
    let mediaKind: ExternalPluginMediaKind
    var compact = false
    var pluginKind: ExternalPluginKind? = nil
    var pluginID: String? = nil
    var existingAlbums: [AlbumSummary] = []
    var existingArtists: [ArtistSummary] = []
    var showsResults = true
    var onSearchStateChanged: ((ExternalPluginSearchStatus) -> Void)? = nil
    var onItemsChanged: (([ExternalPluginCatalogItem]) -> Void)? = nil

    @ObservedObject private var musicFree = ExternalPluginRegistry.musicFree
    @ObservedObject private var myGo = ExternalPluginRegistry.myGo
    @State private var pages: [ExternalPluginCatalogPage] = []
    @State private var isLoading = false
    @State private var loadingPluginIDs: Set<String> = []

    private let pageSize = 12

    var body: some View {
        Group {
            if isLoading && pages.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.section)
            } else {
                VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                    if showsResults, !compact,
                       (mediaKind == .album ? existingAlbums.isEmpty : existingArtists.isEmpty),
                       visiblePages.isEmpty || visiblePages.allSatisfy({
                           $0.pageItems.isEmpty && $0.page.error == nil && !$0.page.hasMore
                       }) {
                        Text("没有找到相关\(mediaKind.title)")
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .padding(.horizontal, Theme.Layout.contentInset)
                    }
                    ForEach(Array(visiblePages.enumerated()), id: \.offset) { _, result in
                        let page = result.page
                        let showsPage = showsResults
                            ? (!result.pageItems.isEmpty || page.hasMore)
                            : (page.hasMore || page.error != nil)
                        if showsPage {
                            pluginPage(page, items: showsResults ? result.pageItems : [])
                        } else if let error = page.error {
                            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                                SectionHeader(title: LocalizedStringKey(page.source))
                                    .padding(.horizontal, Theme.Layout.contentInset)
                                ErrorStateView(message: error) {
                                    Task { await loadMore(page) }
                                }
                                .frame(minHeight: 100)
                            }
                        }
                    }
                }
            }
        }
        .task(id: "\(mediaKind.rawValue):\(query):\(pluginKind?.rawValue ?? ""):\(pluginID ?? ""):\(pluginConfigurationKey)") {
            await loadInitial()
        }
        .onChange(of: existingAlbums) { _ in reportSearchState() }
        .onChange(of: existingArtists) { _ in reportSearchState() }
    }

    private var pluginConfigurationKey: String {
        let musicFreeKey = musicFree.plugins.map { "mf:\($0.id):\($0.isEnabled)" }.joined(separator: "|")
        let myGoKey = myGo.plugins.map { "mg:\($0.id):\($0.isEnabled)" }.joined(separator: "|")
        return "\(musicFreeKey)#\(myGoKey)"
    }

    private func reportSearchState() {
        onItemsChanged?(visiblePages.flatMap(\.pageItems))
        if visiblePages.contains(where: { !$0.pageItems.isEmpty }) {
            onSearchStateChanged?(.results)
        } else if isLoading || !loadingPluginIDs.isEmpty {
            onSearchStateChanged?(.loading)
        } else if pages.contains(where: { $0.error != nil }) {
            onSearchStateChanged?(.failed)
        } else if pages.contains(where: \.hasMore) {
            onSearchStateChanged?(.loading)
        } else {
            onSearchStateChanged?(.empty)
        }
    }

    private var visiblePages: [(page: ExternalPluginCatalogPage, pageItems: [ExternalPluginCatalogItem])] {
        var knownIDs = Set<String>()
        var albumIdentities = existingAlbums.compactMap(SearchIdentity.album)
        var artistIdentities = existingArtists.compactMap(SearchIdentity.artist)
        return pages.map { page in
            let items = page.items.filter { item in
                guard knownIDs.insert(item.id).inserted else { return false }
                switch mediaKind {
                case .album:
                    guard let identity = SearchIdentity.album(
                        named: item.reference.title,
                        artist: item.reference.subtitle,
                        trackCount: item.itemCount ?? 0
                    ) else { return true }
                    guard !albumIdentities.contains(where: {
                        $0.matches(identity) && identity.matches($0)
                    }) else { return false }
                    albumIdentities.append(identity)
                case .artist:
                    guard let identity = SearchIdentity.artist(named: item.reference.title) else { return true }
                    guard !artistIdentities.contains(where: {
                        $0.matches(identity) && identity.matches($0)
                    }) else { return false }
                    artistIdentities.append(identity)
                default:
                    break
                }
                return true
            }
            return (page, items)
        }
    }

    @ViewBuilder
    private func pluginPage(_ page: ExternalPluginCatalogPage, items: [ExternalPluginCatalogItem]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            SectionHeader(title: LocalizedStringKey(page.source))
                .padding(.horizontal, Theme.Layout.contentInset)
            if compact {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: Theme.Spacing.control) {
                        catalogCards(items)
                    }
                    .padding(.horizontal, Theme.Layout.contentInset)
                }
            } else {
                CardGrid(minWidth: 140, fixedColumnWidth: false) {
                    catalogCards(items)
                }
                .padding(.horizontal, Theme.Layout.contentInset)
            }
            if let error = page.error {
                Text(error)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Theme.Layout.contentInset)
            }
            if page.hasMore || page.error != nil {
                if loadingPluginIDs.contains(page.id) {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Button(page.error == nil ? "加载更多" : "重试") {
                        Task { await loadMore(page) }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    @ViewBuilder
    private func catalogCards(_ items: [ExternalPluginCatalogItem]) -> some View {
        ForEach(items) { item in
            NavigationLink(value: Destination.externalPluginMedia(item.reference)) {
                if mediaKind == .artist {
                    VStack(spacing: Theme.Spacing.small) {
                        CachedAsyncImage(url: item.reference.imageURL?.resizedImageURL(256))
                            .frame(width: 128, height: 128)
                            .clipShape(Circle())
                        Text(item.reference.title)
                            .font(Theme.Typography.cardTitle)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if !item.reference.subtitle.isEmpty {
                            Text(item.reference.subtitle)
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(width: 140)
                } else {
                    CoverCardBody(coverURL: item.reference.imageURL?.resizedImageURL(384),
                                  title: item.reference.title,
                                  subtitle: item.reference.subtitle)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func loadInitial() async {
        let requestedQuery = query
        let requestedMediaKind = mediaKind
        let requestedPluginKind = pluginKind
        let requestedPluginID = pluginID
        isLoading = false
        pages = []
        loadingPluginIDs = []
        onItemsChanged?([])
        onSearchStateChanged?(.loading)
        guard !requestedQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            onSearchStateChanged?(.empty)
            return
        }
        isLoading = true
        defer {
            if !Task.isCancelled, query == requestedQuery, mediaKind == requestedMediaKind,
               pluginKind == requestedPluginKind, pluginID == requestedPluginID {
                isLoading = false
            }
        }
        let results: [ExternalPluginCatalogPage]
        if let pluginKind {
            results = await ExternalPluginRegistry.store(for: pluginKind).searchMedia(
                requestedQuery, kind: requestedMediaKind, limit: pageSize, offset: 0,
                pluginID: requestedPluginID)
        } else {
            async let musicFree = ExternalPluginRegistry.musicFree.searchMedia(
                requestedQuery, kind: requestedMediaKind, limit: pageSize, offset: 0)
            async let myGo = ExternalPluginRegistry.myGo.searchMedia(
                requestedQuery, kind: requestedMediaKind, limit: pageSize, offset: 0)
            results = await musicFree + myGo
        }
        guard !Task.isCancelled, query == requestedQuery, mediaKind == requestedMediaKind,
              pluginKind == requestedPluginKind, pluginID == requestedPluginID else { return }
        pages = results
        isLoading = false
        reportSearchState()
    }

    private func loadMore(_ page: ExternalPluginCatalogPage) async {
        let requestedQuery = query
        let requestedMediaKind = mediaKind
        let requestedPluginKind = pluginKind
        let requestedPluginID = pluginID
        guard !loadingPluginIDs.contains(page.id) else { return }
        loadingPluginIDs.insert(page.id)
        reportSearchState()
        defer {
            if query == requestedQuery, mediaKind == requestedMediaKind,
               pluginKind == requestedPluginKind, pluginID == requestedPluginID {
                loadingPluginIDs.remove(page.id)
                reportSearchState()
            }
        }
        let store = ExternalPluginRegistry.store(for: page.pluginKind)
        let results = await store.searchMedia(requestedQuery, kind: requestedMediaKind, limit: pageSize,
                                              offset: page.nextOffset, pluginID: page.pluginID)
        guard query == requestedQuery, mediaKind == requestedMediaKind,
              pluginKind == requestedPluginKind, pluginID == requestedPluginID else { return }
        guard let next = results.first else { return }
        guard let index = pages.firstIndex(where: { $0.id == page.id }) else { return }
        var known = Set(pages[index].items.map(\.id))
        let merged = pages[index].items + next.items.filter { known.insert($0.id).inserted }
        pages[index] = ExternalPluginCatalogPage(
            pluginKind: next.pluginKind, pluginID: next.pluginID, source: next.source, items: merged,
            nextOffset: next.nextOffset, hasMore: next.hasMore, error: next.error)
        reportSearchState()
    }
}
