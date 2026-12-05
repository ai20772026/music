#if os(iOS)
import SwiftUI

struct ExternalPluginSongSearchView: View {
    let query: String
    var compact = false
    var pluginKind: ExternalPluginKind? = nil
    var pluginID: String? = nil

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
                    if pages.isEmpty || pages.allSatisfy({ $0.tracks.isEmpty && $0.error == nil }) {
                        Text("没有找到相关单曲")
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .padding(.horizontal, Theme.Layout.contentInset)
                    }
                    ForEach(Array(pages.enumerated()), id: \.offset) { _, page in
                        let key = loadingKey(for: page)
                        let isLoadingPage = loadingPluginIDs.contains(key)
                        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                            SectionHeader(title: LocalizedStringKey(page.source))
                                .padding(.horizontal, Theme.Layout.contentInset)
                            if !page.tracks.isEmpty {
                                MusicTrackPanel(tracks: page.tracks, scrollsHorizontally: compact)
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
        .task(id: "\(query):\(pluginKind?.rawValue ?? ""):\(pluginID ?? "")") {
            await loadInitial()
        }
    }

    private func loadInitial() async {
        let requestedQuery = query
        pages = []
        loadingPluginIDs = []
        guard !requestedQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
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
    }

    private func loadMore(_ page: ExternalPluginSearchPage) async {
        let requestedQuery = query
        let key = loadingKey(for: page)
        guard !loadingPluginIDs.contains(key) else { return }
        loadingPluginIDs.insert(key)
        defer {
            if query == requestedQuery {
                loadingPluginIDs.remove(key)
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
