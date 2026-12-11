#if os(iOS)
import SwiftUI

struct ExternalPluginSongSearchView: View {
    let query: String
    var compact = false
    var pluginKind: ExternalPluginKind? = nil
    var pluginID: String? = nil
    var existingTracks: [Track] = []
    var showsResults = true
    var onSearchStateChanged: ((ExternalPluginSearchStatus) -> Void)? = nil
    var onTracksChanged: (([Track]) -> Void)? = nil

    @ObservedObject private var musicFree = ExternalPluginRegistry.musicFree
    @ObservedObject private var myGo = ExternalPluginRegistry.myGo
    @State private var pages: [ExternalPluginSearchPage] = []
    @State private var isLoading = false
    @State private var loadingPluginIDs: Set<String> = []

    private let pageSize = 30

    var body: some View {
        Group {
            if isLoading && pages.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.section)
            } else {
                VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                    if showsResults, !compact, existingTracks.isEmpty,
                       visiblePages.isEmpty || visiblePages.allSatisfy({
                           $0.pageTracks.isEmpty && $0.page.error == nil && !$0.page.hasMore
                       }) {
                        Text("没有找到相关单曲")
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .padding(.horizontal, Theme.Layout.contentInset)
                    }
                    ForEach(Array(visiblePages.enumerated()), id: \.offset) { _, result in
                        let page = result.page
                        let key = loadingKey(for: page)
                        let isLoadingPage = loadingPluginIDs.contains(key)
                        let showsPage = showsResults
                            ? (!result.pageTracks.isEmpty || page.error != nil || page.hasMore)
                            : (page.error != nil || page.hasMore)
                        if showsPage {
                            VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                                SectionHeader(title: LocalizedStringKey(page.source))
                                    .padding(.horizontal, Theme.Layout.contentInset)
                                if showsResults, !result.pageTracks.isEmpty {
                                    MusicTrackPanel(tracks: result.pageTracks, scrollsHorizontally: compact)
                                }
                                if let error = page.error, !isLoadingPage {
                                    ErrorStateView(message: error) {
                                        Task { await loadMore(page) }
                                    }
                                    .frame(minHeight: 100)
                                }
                                if isLoadingPage {
                                    ProgressView().frame(maxWidth: .infinity)
                                } else if page.error == nil && page.hasMore {
                                    Button("加载更多") {
                                        Task { await loadMore(page) }
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                }
            }
        }
        .task(id: "\(query):\(pluginKind?.rawValue ?? ""):\(pluginID ?? ""):\(pluginConfigurationKey)") {
            await loadInitial()
        }
        .onChange(of: existingTracks) { _ in reportSearchState() }
    }

    private var pluginConfigurationKey: String {
        let musicFreeKey = musicFree.plugins.map { "mf:\($0.id):\($0.isEnabled)" }.joined(separator: "|")
        let myGoKey = myGo.plugins.map { "mg:\($0.id):\($0.isEnabled)" }.joined(separator: "|")
        return "\(musicFreeKey)#\(myGoKey)"
    }

    private var visiblePages: [(page: ExternalPluginSearchPage, pageTracks: [Track])] {
        var knownTracks = existingTracks
        return pages.map { page in
            let tracks = page.tracks.filter { candidate in
                guard !knownTracks.contains(where: {
                    $0.identityKey == candidate.identityKey || SearchIdentity.hasSameSong($0, candidate)
                }) else { return false }
                knownTracks.append(candidate)
                return true
            }
            return (page, tracks)
        }
    }

    private func loadInitial() async {
        let requestedQuery = query
        isLoading = false
        pages = []
        loadingPluginIDs = []
        onTracksChanged?([])
        onSearchStateChanged?(.loading)
        guard !requestedQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            onSearchStateChanged?(.empty)
            return
        }
        isLoading = true
        defer {
            if !Task.isCancelled, query == requestedQuery {
                isLoading = false
            }
        }
        let results: [ExternalPluginSearchPage]
        if let pluginKind {
            results = await ExternalPluginRegistry.store(for: pluginKind)
                .searchSongs(requestedQuery, limit: pageSize, offset: 0, pluginID: pluginID)
        } else {
            async let musicFree = ExternalPluginRegistry.musicFree.searchSongs(requestedQuery, limit: pageSize, offset: 0)
            async let myGo = ExternalPluginRegistry.myGo.searchSongs(requestedQuery, limit: pageSize, offset: 0)
            results = await musicFree + myGo
        }
        guard !Task.isCancelled, query == requestedQuery else { return }
        pages = results
        isLoading = false
        reportSearchState()
    }

    private func loadMore(_ page: ExternalPluginSearchPage) async {
        let requestedQuery = query
        let key = loadingKey(for: page)
        guard !loadingPluginIDs.contains(key) else { return }
        loadingPluginIDs.insert(key)
        reportSearchState()
        defer {
            if query == requestedQuery {
                loadingPluginIDs.remove(key)
                reportSearchState()
            }
        }
        let results = await ExternalPluginRegistry.store(for: page.pluginKind).searchSongs(
            requestedQuery, limit: pageSize, offset: page.nextOffset, pluginID: page.pluginID)
        guard query == requestedQuery else { return }
        guard let next = results.first,
              let index = pages.firstIndex(where: { $0.pluginKind == page.pluginKind && $0.pluginID == page.pluginID }) else {
            return
        }
        var known = Set(pages[index].tracks.map(\.id))
        pages[index] = ExternalPluginSearchPage(
            pluginKind: next.pluginKind,
            pluginID: next.pluginID,
            source: next.source,
            tracks: pages[index].tracks + next.tracks.filter { known.insert($0.id).inserted },
            nextOffset: next.nextOffset,
            hasMore: next.hasMore,
            error: next.error)
        reportSearchState()
    }

    private func reportSearchState() {
        onTracksChanged?(visiblePages.flatMap(\.pageTracks))
        if visiblePages.contains(where: { !$0.pageTracks.isEmpty }) {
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

    private func loadingKey(for page: ExternalPluginSearchPage) -> String {
        "\(page.pluginKind.rawValue):\(page.pluginID)"
    }
}

struct ExternalPluginPlatformSearchView: View {
    let query: String
    let kind: ExternalPluginKind
    let pluginID: String
    let tab: SearchViewModel.Tab

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.section) {
            if tab == .all || tab == .songs {
                VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                    SectionHeader(title: "单曲")
                    ExternalPluginSongSearchView(query: query, pluginKind: kind, pluginID: pluginID)
                }
            }
            if tab == .all || tab == .playlists {
                VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                    SectionHeader(title: "歌单")
                    ExternalPluginCatalogSearchView(query: query, mediaKind: .playlist, pluginKind: kind, pluginID: pluginID)
                }
            }
            if tab == .all || tab == .albums {
                VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                    SectionHeader(title: "专辑")
                    ExternalPluginCatalogSearchView(query: query, mediaKind: .album, pluginKind: kind, pluginID: pluginID)
                }
            }
            if tab == .all || tab == .artists {
                VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                    SectionHeader(title: "歌手")
                    ExternalPluginCatalogSearchView(query: query, mediaKind: .artist, pluginKind: kind, pluginID: pluginID)
                }
            }
        }
    }
}
#endif
