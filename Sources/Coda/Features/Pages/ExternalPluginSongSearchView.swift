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
                        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                            SectionHeader(title: LocalizedStringKey(page.source))
                                .padding(.horizontal, Theme.Layout.contentInset)
                            if !page.tracks.isEmpty {
                                MusicTrackPanel(tracks: page.tracks, scrollsHorizontally: compact)
                            } else if let error = page.error {
                                ErrorStateView(message: error)
                                    .frame(minHeight: 100)
                            }
                            if page.hasMore || page.error != nil {
                                if loadingPluginIDs.contains(loadingKey(for: page)) {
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
                }
            }
        }
        .task(id: "\(query):\(pluginKind?.rawValue ?? ""):\(pluginID ?? "")") {
            await loadInitial()
        }
    }

    private func loadInitial() async {
        pages = []
        loadingPluginIDs = []
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        if let pluginKind {
            pages = await ExternalPluginRegistry.store(for: pluginKind)
                .searchSongs(query, limit: pageSize, offset: 0, pluginID: pluginID)
        } else {
            async let musicFree = ExternalPluginRegistry.musicFree.searchSongs(query, limit: pageSize, offset: 0)
            async let myGo = ExternalPluginRegistry.myGo.searchSongs(query, limit: pageSize, offset: 0)
            pages = await musicFree + myGo
        }
    }

    struct ExternalPluginPlatformSearchView: View {
        let query: String
        let kind: ExternalPluginKind
        let pluginID: String

        var body: some View {
            VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                    SectionHeader(title: "单曲")
                    ExternalPluginSongSearchView(query: query, pluginKind: kind, pluginID: pluginID)
                }
                VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                    SectionHeader(title: "歌单")
                    ExternalPluginCatalogSearchView(query: query, mediaKind: .playlist, pluginKind: kind, pluginID: pluginID)
                }
                VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                    SectionHeader(title: "专辑")
                    ExternalPluginCatalogSearchView(query: query, mediaKind: .album, pluginKind: kind, pluginID: pluginID)
                }
                VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                    SectionHeader(title: "歌手")
                    ExternalPluginCatalogSearchView(query: query, mediaKind: .artist, pluginKind: kind, pluginID: pluginID)
                }
            }
        }
        #endif
    }

    private func loadMore(_ page: ExternalPluginSearchPage) async {
        let key = loadingKey(for: page)
        guard !loadingPluginIDs.contains(key) else { return }
        loadingPluginIDs.insert(key)
        defer { loadingPluginIDs.remove(key) }
        let results = await ExternalPluginRegistry.store(for: page.pluginKind).searchSongs(
            query, limit: pageSize, offset: page.tracks.count, pluginID: page.pluginID)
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
            hasMore: next.hasMore,
            error: next.error)
    }

    private func loadingKey(for page: ExternalPluginSearchPage) -> String {
        "\(page.pluginKind.rawValue):\(page.pluginID)"
    }
}
