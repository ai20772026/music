import SwiftUI

/// Recommendations of every enabled platform on one page.
struct AggregateHomeView: View {
    private var phoneLayout = PhonePageLayout()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openDestination) private var openDestination
    @EnvironmentObject private var account: AccountStore
    @ObservedObject private var mode = AggregateMode.shared
    @StateObject private var model = AggregateHomeModel.shared
    @ObservedObject private var accounts = MusicAccountManager.shared

    private var providers: [MusicProvider] {
        AppPlatformRegistry.musicProviders(intersecting: mode.browsingProviders)
    }

    private var providerKey: String {
        providers.map { "\($0.rawValue):\(mode.userID(of: $0) ?? "")" }.joined(separator: "|")
    }

    /// The liked library arrives after the page; similar songs wait for it.
    private var likedKey: String {
        providers.map { "\($0.rawValue):\(mode.likedIDs(of: $0).isEmpty)" }.joined(separator: "|")
    }

    var body: some View {
        let slots = model.featureSlots
        let featured = Set(slots.compactMap { $0.feature?.playlistID })
        ScenePreservingScrollView {
            // The title stays outside the lazy stack: once unloaded it could no
            // longer report that it has scrolled away.
            VStack(alignment: .leading, spacing: HomeLayout.sectionSpacing) {
                AppTabRootTitleHeader(pageGapBelow: HomeLayout.sectionSpacing + 8)
                LazyVStack(alignment: .leading, spacing: HomeLayout.sectionSpacing) {
                    if providers.isEmpty {
                        emptyPage
                    } else {
                        AggregateFeaturedRow(slots: slots, homes: model.homes, resetKey: providerKey)
                            .pageHeaderTopPadding(8)
                        // One flat list, one view per section: platforms that expand into a
                        // changing number of rows make the lazy stack lose track of its rows.
                        ForEach(AggregateSection.all(in: model.homes, featured: featured)) { section in
                            AggregateSectionView(section: section)
                        }
                    }
                    PlayerClearanceSpacer()
                }
            }
            .pageHeaderTopPadding(phoneLayout.contentInset - 8)
            .appTabRootTitleLift(pageTopPadding: phoneLayout.contentInset - 8)
            .padding(.bottom, phoneLayout.contentInset - 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.denseTrackRows, true)
        .background(Theme.LikedMusic.background(colorScheme))
        .appTabRootNavigationTitle(String(localized: "推荐"))
        .task(id: likedKey) {
            for home in model.homes { await home.loadSuggestions(force: false) }
        }
        .onChange(of: mode.browsingProviders) { _ in model.sync() }
        .panelRefresh(key: "aggregate-home:\(providerKey)") { force in
            async let library: Void = mode.refresh(force: force)
            await model.load(force: force)
            await library
        }
    }

    private var emptyPage: some View {
        VStack(spacing: Theme.Spacing.component) {
            EmptyStateView(icon: "square.stack.3d.up.slash", title: "还没有启用的平台",
                           subtitle: "在账号管理中启用平台后，这里会展示它的推荐；未登录的平台以游客身份浏览")
            #if os(macOS)
            Button("前往账号管理") { openDestination(.sidebar(.settings)) }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
            #endif
        }
        .frame(maxWidth: .infinity, minHeight: 360)
    }
}

/// One card per provider; its recommendation options stay together.
private struct AggregateFeaturedRow: View {
    private struct ProviderFeatures: Identifiable {
        let home: AggregateProviderHome
        let features: [AggregateFeature]
        var id: String { home.id }
    }

    private let groups: [ProviderFeatures]
    private let resetKey: String
    private var phoneLayout = PhonePageLayout()

    init(slots: [AggregateFeatureSlot], homes: [AggregateProviderHome], resetKey: String) {
        let features = slots.compactMap(\.feature)
        groups = homes.map { home in
            ProviderFeatures(home: home, features: features.filter { $0.provider == home.provider })
        }
        self.resetKey = resetKey
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            Text("专属精选推荐")
                .font(Theme.Typography.sectionTitle.bold())
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, phoneLayout.contentInset)
            HorizontalPagingScrollView(itemCount: groups.count, resetKey: resetKey,
                                       pageSize: 10, horizontalInset: phoneLayout.contentInset,
                                       spacing: Theme.Spacing.control) { visibleCount in
                LazyHStack(spacing: Theme.Spacing.control) {
                    ForEach(groups.prefix(visibleCount)) { group in
                        AggregateProviderFeatureCard(home: group.home, features: group.features)
                    }
                }
                .frame(height: FeaturedCard.height, alignment: .top)
            } placeholder: {
                EmptyView()
            }
            .compatScrollClipDisabled()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aggregateFeaturedRow")
    }
}

private struct AggregateProviderFeatureCard: View {
    let home: AggregateProviderHome
    let features: [AggregateFeature]
    @Environment(\.openDestination) private var openDestination
    @ObservedObject private var player = PlayerService.shared

    private var provider: MusicProvider { home.provider }

    private var options: [AggregateFeature] {
        var result = features
        if provider == .qishui {
            result.removeAll {
                if case .qishuiScene(_) = $0.action { return true }
                return false
            }
            let scenes = home.scenes.isEmpty ? QishuiListeningScene.preferences : home.scenes
            result.append(contentsOf: QishuiListeningScene.preferences.map { scene in
                AggregateFeature(id: "scene:\(provider.rawValue):\(scene.id)", provider: provider,
                                 artwork: .mix(variant: 1), headline: scene.title,
                                 caption: String(localized: "听歌模式"), detail: provider.name,
                                 action: .qishuiScene(scene))
            })
            if scenes.contains(where: { scene in
                !QishuiListeningScene.preferences.contains(where: { $0.id == scene.id })
            }) {
                result.append(AggregateFeature(
                    id: "other-scenes:\(provider.rawValue)", provider: provider,
                    artwork: .mix(variant: 0), headline: String(localized: "其他模式"),
                    caption: String(localized: "更多听歌模式"), detail: provider.name,
                    action: .open(.aggregate(.qishuiModes(provider)))))
            }
        }
        if provider == .netease, !home.suggestions.likedTracks.isEmpty {
            result.append(AggregateFeature(
                id: "similar:\(home.id)", provider: provider,
                artwork: .mix(variant: 0), headline: String(localized: "相似歌曲"),
                caption: String(localized: "专属推荐"), detail: String(localized: "根据你喜爱的歌曲推荐"),
                action: .open(.aggregate(.liked(provider))), tracks: home.suggestions.likedTracks))
        }
        if provider == .netease, let track = player.currentTrack, track.provider == provider,
           let artist = track.artists.first, artist.id > 0 {
            result.append(AggregateFeature(
                id: "similar-artists:\(home.id):\(artist.id)", provider: provider,
                artwork: .mix(variant: 0), headline: String(localized: "相似艺人"),
                caption: String(localized: "基于当前播放"), detail: artist.name,
                action: .open(.artistSection(artist.id, .similar))))
        }
        if [.netease, .qq, .kugou].contains(provider) {
            result.append(AggregateFeature(
                id: "toplists:\(provider.rawValue)", provider: provider,
                artwork: .mix(variant: 0), headline: String(localized: "排行榜"),
                caption: String(localized: "音乐榜单"), detail: provider.name,
                action: .open(.providerToplists(provider))))
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            HStack(spacing: Theme.Spacing.small) {
                PlatformMark(provider: provider, size: 24)
                Text(provider.name)
                    .font(Theme.Typography.cardTitle)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            ScrollView(.vertical, showsIndicators: false) {
                if options.isEmpty {
                    VStack(spacing: Theme.Spacing.small) {
                        ForEach(0..<4, id: \.self) { _ in
                            SkeletonView(cornerRadius: Theme.Radius.standard)
                                .frame(height: 44)
                        }
                    }
                    .accessibilityLabel("正在加载推荐")
                } else {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Theme.Spacing.small) {
                        ForEach(options) { feature in
                            option(feature)
                        }
                    }
                }
            }
            .padding(.trailing, 2)
        }
        .padding(Theme.Spacing.component)
        .frame(width: FeaturedCard.width, height: FeaturedCard.height, alignment: .topLeading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous)
                .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aggregate-feature-provider-\(provider.rawValue)")
    }

    private func option(_ feature: AggregateFeature) -> some View {
        Button { open(feature) } label: {
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                Image(systemName: icon(for: feature))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(feature.headline)
                    .font(Theme.Typography.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.small)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: Theme.Radius.standard))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.standard))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("播放", systemImage: "play.fill") { play(feature) }
        }
        .accessibilityLabel("\(provider.name)，\(feature.headline)")
    }

    private func open(_ feature: AggregateFeature) {
        if case .open(let destination) = feature.action {
            openDestination(destination)
        } else {
            play(feature)
        }
    }

    private func play(_ feature: AggregateFeature) {
        switch feature.action {
        case .fm(let provider):
            player.startFM(provider: provider)
        case .qqScene:
            player.startFM(provider: .qq, qqScene: .guessYouLike)
        case .qishuiScene(let scene):
            player.playQishuiScene(scene)
        case .open:
            if !feature.tracks.isEmpty {
                player.play(tracks: feature.tracks, source: .none)
            } else if let id = feature.playlistID {
                player.play(context: .playlist(id: id, name: feature.headline))
            }
        }
    }

    private func icon(for feature: AggregateFeature) -> String {
        switch feature.action {
        case .fm, .qqScene, .qishuiScene: "waveform"
        case .open(.radarPlaylist): "dot.radiowaves.left.and.right"
        case .open(.aggregate(.daily)): "sun.max"
        default: "music.note.list"
        }
    }
}

/// One section of one platform, as data.
private struct AggregateSection: Identifiable {
    enum Content {
        case failure(title: String, message: String)
        case loading(title: String)
        case songs([Track], title: String, page: AggregatePage)
        case scenes([QishuiListeningScene])
        case playlists([PlaylistSummary], slot: HomeDiscoverySlot)
        case albums([AlbumSummary])
        case artists([ArtistSummary])
    }

    let id: String
    let home: AggregateProviderHome
    let content: Content

    /// Keep each platform's recommendation modules together and preserve its configured order.
    /// `featured` playlists already have a card in the first row.
    @MainActor
    static func all(in homes: [AggregateProviderHome], featured: Set<Int>) -> [AggregateSection] {
        homes.flatMap { modules(of: $0, featured: featured) }
    }

    @MainActor
    private static func modules(of home: AggregateProviderHome, featured: Set<Int>) -> [AggregateSection] {
        let discovery = home.discovery
        let songSlots = Set(home.songSlots)
        let shelves = Dictionary(home.playlistShelves(excluding: featured).map { ($0.slot, $0.playlists) },
                                 uniquingKeysWith: { first, _ in first })
        var result: [AggregateSection] = []
        // Daily songs live in their featured card; only a failure needs a row here.
        if home.daily.isEmpty, !home.isLoadingDaily, let error = home.dailyError {
            result.append(.init(id: "daily:\(home.id)", home: home,
                                content: .failure(title: home.dailyTitle, message: error)))
        }
        for module in home.provider.homeModules {
            let content: Content?
            switch module {
            case .scenes:
                content = .scenes(home.scenes)
            case .albums:
                content = home.albums.isEmpty ? nil : .albums(home.albums)
            case .artists:
                content = home.artists.isEmpty ? nil : .artists(home.artists)
            case .discovery(let slot) where slot.showsSongRows:
                if !songSlots.contains(slot) {
                    content = nil
                } else if case .songs(let tracks) = discovery.contents[slot], !tracks.isEmpty {
                    content = .songs(tracks, title: slot.title, page: .discovery(home.provider, slot))
                } else {
                    content = discovery.loadingSlots.contains(slot) && discovery.isLoading ? .loading(title: slot.title) : nil
                }
            case .discovery(let slot):
                content = shelves[slot].map { .playlists($0, slot: slot) }
            }
            if let content { result.append(.init(id: "\(module.id):\(home.id)", home: home, content: content)) }
        }
        if !discovery.failedSlots.isEmpty, !discovery.isLoading, discovery.contents.isEmpty {
            result.append(.init(id: "failed:\(home.id)", home: home,
                                content: .failure(title: String(localized: "推荐"),
                                                  message: String(localized: "推荐加载失败，请重试"))))
        }
        return result
    }
}

private struct AggregateSectionView: View {
    let section: AggregateSection
    @Environment(\.openDestination) private var openDestination

    private var home: AggregateProviderHome { section.home }
    private var provider: MusicProvider { home.provider }

    var body: some View {
        // The container keeps every section exactly one row of the lazy stack.
        VStack(alignment: .leading, spacing: 0) {
            switch section.content {
            case .scenes(let scenes): sceneShelf(scenes)
            case .failure(let title, let message): failure(title, message: message)
            case .loading(let title): loading(title)
            case .songs(let tracks, let title, let page): songs(tracks, title: title, page: page)
            case .playlists(let playlists, let slot): playlistShelf(playlists, slot: slot)
            case .albums(let albums): albumShelf(albums)
            case .artists(let artists): artistShelf(artists)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func sceneShelf(_ scenes: [QishuiListeningScene]) -> some View {
        VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
            AggregateSectionHeader(provider: provider, title: String(localized: "听歌模式"))
            QishuiScenesModule(scenes: scenes, isLoading: home.isLoadingScenes)
        }
    }

    private func playlistShelf(_ playlists: [PlaylistSummary], slot: HomeDiscoverySlot) -> some View {
        VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
            AggregateSectionHeader(provider: provider, title: slot.title) {
                openDestination(.aggregate(.discovery(provider, slot)))
            }
            HomeCoverShelf(items: playlists, cardWidth: HomeLayout.coverSize) { playlist in
                NavigationLink(value: Destination.playlist(playlist.id)) {
                    PlaylistCoverCard(playlist: playlist,
                                      subtitle: slot == .radios ? playlist.copywriter ?? playlist.creator?.nickname : nil,
                                      size: HomeLayout.coverSize, cornerRadius: HomeLayout.coverCornerRadius)
                }
                .buttonStyle(.interactiveCard)
            }
        }
    }

    private func albumShelf(_ albums: [AlbumSummary]) -> some View {
        VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
            AggregateSectionHeader(provider: provider, title: String(localized: "新碟上架")) {
                openDestination(.aggregate(.albums(provider)))
            }
            HomeCoverShelf(items: albums, cardWidth: HomeLayout.coverSize) { album in
                NavigationLink(value: Destination.album(album.id)) {
                    CoverCardBody(coverURL: album.picUrl?.resizedImageURL(384), title: album.name,
                                  subtitle: album.artistName, size: HomeLayout.coverSize,
                                  cornerRadius: HomeLayout.coverCornerRadius, reservesTitleSpace: true)
                }
                .buttonStyle(.interactiveCard)
            }
        }
    }

    private func artistShelf(_ artists: [ArtistSummary]) -> some View {
        VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
            AggregateSectionHeader(provider: provider, title: String(localized: "推荐歌手")) {
                openDestination(.aggregate(.artists(provider)))
            }
            ProfileDetailCoverShelf(itemCount: artists.count, resetKey: artists.first?.id,
                                    circularCover: true) { visibleCount in
                ForEach(artists.prefix(visibleCount)) { artist in
                    NavigationLink(value: Destination.artist(artist.id)) {
                        ProfileDetailArtistCardBody(artist: artist)
                    }
                    .buttonStyle(.interactiveCard)
                }
            }
            .compatScrollClipDisabled()
        }
    }

    private func songs(_ tracks: [Track], title: String, page: AggregatePage) -> some View {
        VStack(alignment: .leading, spacing: HomeLayout.songHeaderSpacing) {
            AggregateSectionHeader(provider: provider, title: title) { openDestination(.aggregate(page)) }
            MusicTrackPanel(tracks: tracks, scrollsHorizontally: true,
                            horizontalRowLimit: 3, horizontalInset: Theme.Layout.trackListInset,
                            showsHorizontalPanel: false, showsRowSeparators: false)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func loading(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: HomeLayout.songHeaderSpacing) {
            AggregateSectionHeader(provider: provider, title: title)
            MusicLibraryLoadingView(rowsPerColumn: 3, scrollsHorizontally: true, showsHorizontalPanel: false,
                                    horizontalInset: Theme.Layout.trackListInset)
        }
    }

    private func failure(_ title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: HomeLayout.songHeaderSpacing) {
            AggregateSectionHeader(provider: provider, title: title)
            HStack(spacing: Theme.Spacing.control) {
                Text(message).foregroundStyle(.secondary).lineLimit(2)
                Button("重试") { Task { await home.load(force: true) } }
            }
            .font(Theme.Typography.secondary)
            .frame(maxWidth: .infinity, minHeight: 64)
            .padding(.horizontal, Theme.Layout.contentInset)
        }
    }
}

/// The platform's mark before the usual section header.
struct AggregateSectionHeader: View {
    let provider: MusicProvider
    let title: String
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            PlatformMark(provider: provider, size: 24)
            SectionHeader(title: LocalizedStringKey(title), action: action)
        }
        .frame(maxWidth: .infinity, minHeight: HomeLayout.songHeaderHeight, alignment: .leading)
        .padding(.horizontal, Theme.Layout.contentInset)
        .aboveHorizontalScroller()
    }
}

enum AggregatePage: Hashable {
    case daily(MusicProvider), liked(MusicProvider), qishuiModes(MusicProvider)
    case discovery(MusicProvider, HomeDiscoverySlot)
    case albums(MusicProvider), artists(MusicProvider)

    var provider: MusicProvider {
        switch self {
        case .daily(let provider), .liked(let provider), .qishuiModes(let provider), .discovery(let provider, _),
             .albums(let provider), .artists(let provider): return provider
        }
    }

    var title: String {
        switch self {
        case .daily(let provider): return AggregateProviderHome.dailyTitle(of: provider)
        case .liked: return String(localized: "根据你喜爱的歌曲推荐")
        case .qishuiModes: return String(localized: "其他模式")
        case .discovery(_, let slot): return slot.title
        case .albums: return String(localized: "新碟上架")
        case .artists: return String(localized: "推荐歌手")
        }
    }
}

/// The full content of one section of the aggregated home page: songs as a
/// playlist page, anything else as a grid.
struct AggregatePageView: View {
    let page: AggregatePage
    @ObservedObject private var model = AggregateHomeModel.shared

    private var home: AggregateProviderHome? { model.home(of: page.provider) }

    private var songs: [Track]? {
        switch page {
        case .daily: return home?.daily ?? []
        case .liked: return home?.suggestions.likedTracks ?? []
        case .discovery(_, let slot):
            guard slot.showsSongRows else { return nil }
            if case .songs(let tracks) = home?.discovery.contents[slot] { return tracks }
            return []
        case .albums, .artists, .qishuiModes: return nil
        }
    }

    var body: some View {
        Group {
            if case .qishuiModes = page {
                qishuiModesPage
            } else if let songs {
                AggregateSongsPage(page: page, home: home, tracks: songs)
            } else {
                grid
            }
        }
        .panelRefresh(key: "aggregate-page:\(page):\(home?.id ?? "")") { force in
            model.sync()
            await home?.load(force: force)
        }
    }

    private var qishuiModesPage: some View {
        let scenes = home?.scenes.filter { scene in
            !QishuiListeningScene.preferences.contains(where: { $0.id == scene.id })
        } ?? []
        return ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                HStack(spacing: Theme.Spacing.control) {
                    PlatformMark(provider: page.provider, size: 32)
                    Text(page.title).font(Theme.Typography.detailTitle).lineLimit(1)
                }
                if scenes.isEmpty {
                    EmptyStateView(icon: "waveform", title: "暂无其他听歌模式")
                        .frame(minHeight: 220)
                } else {
                    CardGrid {
                        ForEach(scenes) { scene in
                            Button {
                                PlayerService.shared.playQishuiScene(scene)
                            } label: {
                                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                                    Image(systemName: "waveform")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(Theme.accent)
                                    Text(scene.title).font(Theme.Typography.cardTitle).lineLimit(2)
                                    Text(page.provider.name).font(Theme.Typography.secondary).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
                            }
                            .buttonStyle(.cardPress)
                        }
                    }
                }
                PlayerClearanceSpacer()
            }
            .padding(.horizontal, Theme.Layout.contentInset)
            .padding(.top, Theme.Layout.contentInset)
        }
        .navigationTitle(page.title)
    }

    private var grid: some View {
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                HStack(spacing: Theme.Spacing.control) {
                    PlatformMark(provider: page.provider, size: 32)
                    Text(page.title).font(Theme.Typography.detailTitle).lineLimit(1)
                }
                CardGrid { cards }
                PlayerClearanceSpacer()
            }
            .padding(.horizontal, Theme.Layout.contentInset)
            .padding(.top, Theme.Layout.contentInset)
        }
        .navigationTitle(page.title)
    }

    @ViewBuilder
    private var cards: some View {
        switch page {
        case .albums:
            ForEach(home?.albums ?? []) { album in
                NavigationLink(value: Destination.album(album.id)) {
                    CoverCardBody(coverURL: album.picUrl?.resizedImageURL(384), title: album.name, subtitle: album.artistName)
                }
                .buttonStyle(.cardPress)
            }
        case .artists:
            ForEach(home?.artists ?? []) { artist in
                NavigationLink(value: Destination.artist(artist.id)) { ProfileDetailArtistCardBody(artist: artist) }
                    .buttonStyle(.cardPress)
            }
        case .discovery(_, let slot):
            ForEach(home?.playlists(in: slot) ?? []) { playlist in
                NavigationLink(value: Destination.playlist(playlist.id)) {
                    PlaylistCoverCard(playlist: playlist, subtitle: playlist.copywriter ?? playlist.creator?.nickname)
                }
                .buttonStyle(.cardPress)
            }
        case .daily, .liked, .qishuiModes:
            EmptyView()
        }
    }
}

/// A recommended song list, laid out exactly like a playlist.
private struct AggregateSongsPage: View {
    let page: AggregatePage
    let home: AggregateProviderHome?
    let tracks: [Track]
    @State private var filter = ""
    @State private var sort: MusicLibrarySort = .original
    @State private var searchFocused = false
    private let player = PlayerService.shared

    init(page: AggregatePage, home: AggregateProviderHome?, tracks: [Track]) {
        self.page = page
        self.home = home
        self.tracks = tracks
    }

    private var isDaily: Bool { if case .daily = page { return true } else { return false } }

    private var isLoading: Bool {
        guard tracks.isEmpty, let home else { return false }
        switch page {
        case .daily: return home.isLoadingDaily
        case .liked: return home.suggestions.isLoading
        default: return home.discovery.isLoading
        }
    }

    private var error: String? {
        switch page {
        case .daily: return home?.dailyError
        case .liked: return home?.suggestions.likedError
        case .discovery(_, let slot):
            return home?.discovery.failedSlots.contains(slot) == true ? String(localized: "推荐加载失败，请重试") : nil
        case .albums, .artists, .qishuiModes: return nil
        }
    }

    var body: some View {
        let displayed = sort.tracks(tracks, matching: filter)
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                if isLoading {
                    MusicLibraryHeaderSkeleton(showsSaveButton: false)
                    MusicLibraryLoadingView()
                } else {
                    header(displayed)
                    if tracks.isEmpty, let error {
                        ErrorStateView(message: error) { Task { await home?.load(force: true) } }
                            .frame(minHeight: 300)
                    } else if tracks.isEmpty {
                        EmptyStateView(icon: "music.note.list", title: "暂无推荐歌曲").frame(minHeight: 300)
                    } else if displayed.isEmpty {
                        EmptyStateView(icon: "magnifyingglass", title: "没有匹配的歌曲",
                                       subtitle: "试试其他歌名、歌手或专辑")
                            .frame(minHeight: 180)
                    } else {
                        MusicTrackPanel(
                            tracks: displayed,
                            showsLikeButton: true,
                            recommendationContext: isDaily && page.provider.supports(.recommendationFeedback) ? .daily : nil,
                            onRecommendationReduced: { home?.replaceDaily($0, with: $1) }
                        )
                    }
                }
                PlayerClearanceSpacer()
            }
        }
        .loadingCrossfade(isLoading)
        .phoneCoverFlow(title: page.title, tracks: tracks, isLoading: isLoading && error == nil, cover: nil, source: .none, context: nil)
        .modifier(DetailArtworkBackground(artworkURL: tracks.first?.album.picUrl))
        .musicLibraryNavigationTitle(page.title, enabled: true)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        #endif
    }

    private func header(_ displayed: [Track]) -> some View {
        PlaylistHeader(
            artworkURL: tracks.first?.album.picUrl,
            title: page.title,
            subtitle: page.provider.name,
            avatarURL: nil,
            metadataText: isDaily && page.provider == .netease ? "\(tracks.count) 首歌曲 · 每天 6:00 更新" : "\(tracks.count) 首歌曲",
            filter: $filter, searchFocused: $searchFocused,
            searchPlaceholder: String(localized: "在推荐中搜索")
        ) {
            PlaylistPrimaryActions(
                isSaved: false, canSave: false, canPlay: !displayed.isEmpty, isSaving: false,
                onToggleSaved: {},
                onPlayAll: { player.play(tracks: displayed, source: .none) },
                showsSaveButton: false
            ) {
                Menu {
                    Menu {
                        Picker("排序方式", selection: $sort) {
                            ForEach(MusicLibrarySort.allCases, id: \.self) { order in
                                Text(LocalizedStringKey(order.rawValue)).tag(order)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } label: { Label("排序方式", systemImage: "arrow.up.arrow.down") }
                    DownloadCollectionButton(tracks: tracks, owner: "aggregate:\(page):\(SidebarResources.dailyPeriod())",
                                             name: page.title, enabled: !tracks.isEmpty, menuPresentation: true)
                } label: { PlaylistMoreLabel() }
                .accessibilityLabel("更多操作")
            }
        }
    }
}
