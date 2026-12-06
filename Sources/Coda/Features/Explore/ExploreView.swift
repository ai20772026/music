import SwiftUI

struct ExploreView: View {
    @ObservedObject private var aggregate = AggregateMode.shared
    #if os(iOS)
    @ObservedObject private var musicFreePlugins = ExternalPluginRegistry.musicFree
    @ObservedObject private var myGoPlugins = ExternalPluginRegistry.myGo
    #endif
    private var phoneLayout = PhonePageLayout()

    var body: some View {
        let providers = aggregate.browsingProviders
        let activeProviders = Set(providers)
        let platforms = AppPlatformRegistry.all().filter { platform in
            guard let provider = platform.provider else { return true }
            return activeProviders.contains(provider)
        }
        ScenePreservingScrollView {
            LazyVStack(alignment: .leading, spacing: HomeLayout.sectionSpacing) {
                AppTabRootTitleHeader(pageGapBelow: HomeLayout.sectionSpacing + 8)
                ForEach(platforms) { platform in
                    switch platform.source {
                    case .music(let provider):
                        providerSection(provider)
                    case .bilibili:
                        #if os(iOS)
                        bilibiliSection
                        #else
                        EmptyView()
                        #endif
                    case .plugin(let kind, let pluginID):
                        #if os(iOS)
                        pluginSection(platform.name, kind: kind, pluginID: pluginID)
                        #else
                        EmptyView()
                        #endif
                    }
                }
                if platforms.isEmpty {
                    EmptyStateView(icon: "safari", title: "没有可探索的平台",
                                   subtitle: "启用平台后，这里会按平台展示推荐歌单和排行榜")
                        .frame(maxWidth: .infinity, minHeight: 280)
                }
                PlayerClearanceSpacer()
            }
            .padding(.horizontal, phoneLayout.contentInset)
            .pageHeaderTopPadding(phoneLayout.contentInset)
            .appTabRootTitleLift(pageTopPadding: phoneLayout.contentInset)
        }
        .appTabRootNavigationTitle(String(localized: "探索"))
    }

    private func providerSection(_ provider: MusicProvider) -> some View {
        let playlistSlots = provider.homeDiscoverySlots.filter { !$0.showsSongRows && $0 != .radios }
        let recommendationTitle: LocalizedStringKey
        let recommendationDestination: Destination
        if let first = playlistSlots.first {
            recommendationTitle = provider == .kugou && first == .playlists
                ? "推荐"
                : LocalizedStringKey(first.title)
            recommendationDestination = .aggregate(.discovery(provider, first))
        } else {
            recommendationTitle = "推荐歌单"
            recommendationDestination = .providerPlaylistCategory(provider, "推荐歌单", .recommended)
        }
        return VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            HStack(spacing: Theme.Spacing.control) {
                PlatformMark(provider: provider, size: 28)
                Text(provider.name)
                    .font(Theme.Typography.sectionTitle)
                    .lineLimit(1)
                Spacer()
            }

            HStack(spacing: Theme.Spacing.control) {
                browseCard(recommendationTitle, icon: "sparkles",
                           destination: recommendationDestination)
                browseCard("其他歌单", icon: "music.note.list",
                           destination: .providerPlaylistCategories(provider))

                browseCard("排行榜", icon: "chart.bar",
                           destination: .providerToplists(provider))
            }
        }
        .padding(Theme.Spacing.component)
        .foregroundStyle(.white)
        .background {
            GeometryReader { proxy in
                MusicAccountCardBackground(style: .flowing(provider), size: proxy.size)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(.white.opacity(0.24), lineWidth: 0.5)
        }
        .accessibilityIdentifier("explore-provider-\(provider.rawValue)")
    }

    #if os(iOS)
    private var bilibiliSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            HStack(spacing: Theme.Spacing.control) {
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 24))
                Text("哔哩哔哩")
                    .font(Theme.Typography.sectionTitle)
                Spacer()
            }
            NavigationLink(value: Destination.bilibili) {
                Label("推荐、动态、收藏与视频搜索", systemImage: "safari")
                    .font(Theme.Typography.secondary.weight(.medium))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                    .padding(.horizontal, Theme.Spacing.component)
                    .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: Theme.Radius.standard))
            }
            .buttonStyle(.plain)
        }
        .padding(Theme.Spacing.component)
        .foregroundStyle(.white)
        .background(
            LinearGradient(colors: [Color(red: 0.92, green: 0.22, blue: 0.42),
                                    Color(red: 0.52, green: 0.12, blue: 0.32)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
        )
        .accessibilityIdentifier("explore-bilibili")
    }
    #endif

    #if os(iOS)
    private func pluginSection(_ name: String, kind: ExternalPluginKind, pluginID: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            HStack(spacing: Theme.Spacing.control) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.accent)
                Text(name)
                    .font(Theme.Typography.sectionTitle)
                    .lineLimit(1)
                Spacer()
            }
            NavigationLink(value: Destination.externalPluginBrowse(.init(
                pluginID: pluginID, pluginKind: kind, page: "__home__", title: name, payload: nil
            ))) {
                Label("打开插件主页", systemImage: "square.grid.2x2")
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                    .padding(.horizontal, Theme.Spacing.component)
                    .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: Theme.Radius.large))
            }
            .buttonStyle(.plain)
        }
        .padding(Theme.Spacing.component)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .accessibilityIdentifier("explore-plugin-\(kind.rawValue)-\(pluginID)")
    }
    #endif

    private func browseCard(_ title: LocalizedStringKey, icon: String, destination: Destination) -> some View {
        NavigationLink(value: destination) {
            VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                Text(title)
                    .font(Theme.Typography.secondary.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.component)
            .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

/// Every aggregated platform's charts, one two-row cover shelf per platform.
struct ToplistsView: View {
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openDestination) private var openDestination
    @ObservedObject private var aggregate = AggregateMode.shared
    @ObservedObject private var model = HomeViewModel.aggregateToplists

    var body: some View {
        let providers = aggregate.browsingProviders
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: HomeLayout.sectionSpacing) {
                ForEach(providers.filter { $0.supports(.toplists) }) { provider in
                    VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
                        AggregateSectionHeader(provider: provider, title: provider.name) {
                            openDestination(.providerToplists(provider))
                        }
                        content(of: provider, providers: providers)
                    }
                }
                PlayerClearanceSpacer()
            }
            .padding(.top, Theme.Layout.contentInset)
        }
        .navigationTitle("排行榜")
        .panelRefresh(key: "aggregate-toplists:\(providers.map(\.rawValue).joined(separator: "|"))") { force in
            await model.loadToplists(of: providers, force: force)
        }
    }

    @ViewBuilder
    private func content(of provider: MusicProvider, providers: [MusicProvider]) -> some View {
        if let charts = model.toplistsByProvider[provider], !charts.isEmpty {
            HomeCoverShelf(items: charts, cardWidth: HomeLayout.coverSize) { toplist in
                NavigationLink(value: Destination.playlist(toplist.id)) {
                    ToplistCoverCard(toplist: toplist, size: HomeLayout.coverSize,
                                     cornerRadius: HomeLayout.coverCornerRadius)
                }
                .buttonStyle(.interactiveCard)
            }
        } else if model.failedToplistProviders.contains(provider) {
            ErrorStateView(message: String(localized: "网络连接失败")) {
                Task { await model.loadToplists(of: providers, force: true) }
            }
            .padding(.horizontal, Theme.Layout.contentInset)
        } else if model.toplistsByProvider[provider] == nil {
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
        } else {
            Text("暂无内容").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
        }
    }
}

/// A chart as a cover card, titled by its name and update schedule.
struct ToplistCoverCard: View {
    let toplist: ToplistItem
    var size: CGFloat = Theme.Layout.cardSize
    var cornerRadius: CGFloat = Theme.Radius.cover

    var body: some View {
        CoverCardBody(coverURL: toplist.coverImgUrl?.resizedImageURL(384), playlistID: toplist.id,
                      title: toplist.name, subtitle: toplist.updateFrequency,
                      size: size, cornerRadius: cornerRadius, reservesTitleSpace: true)
    }
}

/// All charts of one platform, opened from its shelf header on the charts page.
struct ProviderToplistsView: View {
    let provider: MusicProvider
    @ObservedObject private var aggregate = AggregateMode.shared
    @ObservedObject private var model = HomeViewModel.aggregateToplists

    var body: some View {
        let providers = aggregate.browsingProviders
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                HStack(spacing: Theme.Spacing.control) {
                    PlatformMark(provider: provider, size: 32)
                    Text(provider.name).font(Theme.Typography.detailTitle).lineLimit(1)
                }
                if let charts = model.toplistsByProvider[provider], !charts.isEmpty {
                    CardGrid {
                        ForEach(charts) { toplist in
                            NavigationLink(value: Destination.playlist(toplist.id)) {
                                ToplistCoverCard(toplist: toplist)
                            }
                            .buttonStyle(.cardPress)
                        }
                    }
                } else if model.failedToplistProviders.contains(provider) {
                    ErrorStateView(message: String(localized: "网络连接失败")) {
                        Task { await model.loadToplists(of: providers, force: true) }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                }
                PlayerClearanceSpacer()
            }
            .padding(.horizontal, Theme.Layout.contentInset)
            .padding(.top, Theme.Layout.contentInset)
        }
        .navigationTitle(provider.name)
        .panelRefresh(key: "aggregate-toplists:\(providers.map(\.rawValue).joined(separator: "|"))") { force in
            await model.loadToplists(of: providers, force: force)
        }
    }
}
