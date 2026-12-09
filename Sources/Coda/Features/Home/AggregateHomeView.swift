import SwiftUI
#if os(macOS)
import CoreGraphics
#endif

/// Recommendations of every enabled platform on one page.
struct AggregateHomeView: View {
    private var phoneLayout = PhonePageLayout()
    @AppStorage(Theme.pageBackgroundEnabledKey) private var pageBackgroundEnabled = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openDestination) private var openDestination
    @ObservedObject private var mode = AggregateMode.shared
    @StateObject private var model = AggregateHomeModel.shared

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
        let features = model.featureCards
        ScenePreservingScrollView {
            // The title stays outside the lazy stack: once unloaded it could no
            // longer report that it has scrolled away.
            VStack(alignment: .leading, spacing: HomeLayout.sectionSpacing) {
                AppTabRootTitleHeader(pageGapBelow: HomeLayout.sectionSpacing + 8)
                LazyVStack(alignment: .leading, spacing: HomeLayout.sectionSpacing) {
                    if providers.isEmpty {
                        #if os(iOS)
                        AggregateFeaturedRow(features: features, homes: model.homes)
                        #else
                        emptyPage
                        #endif
                    } else {
                        AggregateFeaturedRow(features: features, homes: model.homes)
                            .pageHeaderTopPadding(8)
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
        .background(pageBackgroundEnabled ? Color.clear : Theme.LikedMusic.background(colorScheme))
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
    private var phoneLayout = PhonePageLayout()

    init(features: [AggregateFeature], homes: [AggregateProviderHome]) {
        groups = homes.map { home in
            ProviderFeatures(home: home, features: features.filter { $0.provider == home.provider })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            Text("专属精选推荐")
                .font(Theme.Typography.sectionTitle.bold())
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: Theme.Spacing.control) {
                ForEach(groups) { group in
                    AggregateProviderFeatureCard(home: group.home, features: group.features)
                }
                #if os(iOS)
                AggregateBilibiliFeatureCard()
                #endif
            }
        }
        .padding(.horizontal, phoneLayout.contentInset)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aggregateFeaturedRow")
    }
}

#if os(iOS)
private struct AggregateBilibiliFeatureCard: View {
    private struct Option: Identifiable {
        let title: String
        let icon: String
        let query: String?
        var id: String { title }
    }

    private let options = [
        Option(title: "每日音乐推荐", icon: "sun.max.fill", query: "每日音乐推荐"),
        Option(title: "宝藏音乐推荐", icon: "sparkles", query: "宝藏音乐推荐"),
        Option(title: "热门歌曲", icon: "flame.fill", query: "热门歌曲"),
        Option(title: "宝藏神曲", icon: "music.note", query: "宝藏神曲"),
        Option(title: "音乐合集", icon: "square.stack.fill", query: "音乐合集"),
        Option(title: "其他探索", icon: "magnifyingglass", query: nil)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            HStack {
                Text("比站")
                    .font(Theme.Typography.cardTitle)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                      spacing: Theme.Spacing.small) {
                ForEach(options) { option in
                    NavigationLink(value: Destination.bilibiliExploreSearch(option.query)) {
                        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                            Image(systemName: option.icon)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                            Text(option.title)
                                .font(Theme.Typography.caption.weight(.medium))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                        .padding(.horizontal, Theme.Spacing.small)
                        .background(.white.opacity(0.16),
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.standard))
                        .overlay {
                            RoundedRectangle(cornerRadius: Theme.Radius.standard)
                                .strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.standard))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("比站，\(option.title)")
                }
            }
        }
        .padding(Theme.Spacing.component)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .foregroundStyle(.white)
        .background(
            LinearGradient(colors: [Color(red: 0.92, green: 0.22, blue: 0.42),
                                    Color(red: 0.52, green: 0.12, blue: 0.32)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous)
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous)
                .strokeBorder(.white.opacity(0.28), lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aggregate-feature-provider-bilibili")
    }
}
#endif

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
            result.append(contentsOf: QishuiListeningScene.preferences.map { scene in
                AggregateFeature(id: "scene:\(provider.rawValue):\(scene.id)", provider: provider,
                                 artwork: .mix(variant: 1), headline: scene.title,
                                 caption: String(localized: "听歌模式"), detail: provider.name,
                                 action: .qishuiScene(scene))
            })
            result.append(AggregateFeature(
                id: "other-scenes:\(provider.rawValue)", provider: provider,
                artwork: .mix(variant: 0), headline: String(localized: "其他模式"),
                caption: String(localized: "更多听歌模式"), detail: provider.name,
                action: .open(.aggregate(.qishuiModes(provider)))))
        }
        func addShortcut(_ id: String, _ headline: String, _ action: AggregateFeatureAction,
                         caption: String = String(localized: "平台推荐")) {
            let featureID = "\(id):\(provider.rawValue)"
            guard !result.contains(where: { $0.id == id || $0.id == featureID }) else { return }
            result.append(AggregateFeature(
                id: featureID, provider: provider,
                artwork: .mix(variant: 0), headline: headline,
                caption: caption, detail: provider.name,
                action: action))
        }
        if provider != .bodian, provider.supports(.dailySongs) {
            addShortcut("daily:\(home.id)", home.dailyTitle, .open(.aggregate(.daily(provider))),
                        caption: String(localized: "每日精选"))
        }
        switch provider {
        case .netease:
            addShortcut("fm:\(home.id)", String(localized: "漫游"), .fm(provider))
            addShortcut("heartbeat", String(localized: "心动"), .heartbeat)
            addShortcut("radars", String(localized: "雷达歌单"), .open(.aggregate(.radars(provider))))
            addShortcut("similar:\(home.id)", String(localized: "相似歌曲"),
                        .open(.aggregate(.liked(provider))), caption: String(localized: "根据喜爱的歌曲推荐"))
            addShortcut("similar-artists", String(localized: "相似艺人"), .similarArtists,
                        caption: String(localized: "基于当前播放"))
        case .qq:
            addShortcut("fm:\(home.id)", String(localized: "猜你喜欢"), .qqScene)
        case .kugou:
            addShortcut("fm:\(home.id)", String(localized: "私人漫游"), .fm(provider))
            addShortcut("for-you", String(localized: "猜你喜欢"),
                        .open(.aggregate(.discovery(provider, .forYou))))
            addShortcut("most-collected", String(localized: "热藏"),
                        .open(.exploreCategory("热藏")), caption: String(localized: "收藏量排序"))
            addShortcut("new-songs", String(localized: "新歌推荐"),
                        .open(.aggregate(.discovery(provider, .newSongs))))
            addShortcut("trending", String(localized: "大家都在听的热歌"),
                        .open(.aggregate(.discovery(provider, .trending))))
        case .bodian:
            addShortcut("fm:\(home.id)", String(localized: "AI DJ"), .fm(provider))
            addShortcut("personal-playlists", String(localized: "心流智能推荐"),
                        .open(.aggregate(.discovery(provider, .personalPlaylists))))
            addShortcut("treasure-playlists", String(localized: "宝藏歌单库"),
                        .open(.aggregate(.discovery(provider, .treasurePlaylists))))
        case .qishui:
            break
        case .migu, .kuwo:
            break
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
            HStack {
                Text(provider.name)
                    .font(Theme.Typography.cardTitle)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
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
        .padding(Theme.Spacing.component)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .foregroundStyle(.white)
        .background {
            GeometryReader { proxy in
                MusicAccountCardBackground(style: .flowing(provider), size: proxy.size)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous)
                .strokeBorder(.white.opacity(0.28), lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aggregate-feature-provider-\(provider.rawValue)")
    }

    private func option(_ feature: AggregateFeature) -> some View {
        Button { open(feature) } label: {
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                Image(systemName: icon(for: feature))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text(feature.headline)
                    .font(Theme.Typography.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.small)
            .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: Theme.Radius.standard))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.standard)
                    .strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.standard))
        }
        .buttonStyle(.plain)
        .contextMenu {
            if canPlay(feature) {
                Button("播放", systemImage: "play.fill") { play(feature) }
            }
        }
        .accessibilityLabel("\(provider.name)，\(feature.headline)")
    }

    private func canPlay(_ feature: AggregateFeature) -> Bool {
        switch feature.action {
        case .fm, .qqScene, .qishuiScene, .heartbeat:
            return true
        case .open(.aggregate(.daily)):
            return !feature.tracks.isEmpty
        case .open(.playlist), .open(.radarPlaylist):
            return true
        case .open, .similarArtists:
            return false
        }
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
        case .heartbeat:
            startHeartbeat()
        case .similarArtists:
            guard let track = player.currentTrack, track.provider == .netease,
                  let artist = track.artists.first, artist.id > 0 else {
                ToastCenter.shared.show(String(localized: "播放云村后可查看相似艺人"))
                return
            }
            openDestination(.artistSection(artist.id, .similar))
        case .open:
            if !feature.tracks.isEmpty {
                player.play(tracks: feature.tracks, source: .none)
            } else if let id = feature.playlistID {
                player.play(context: .playlist(id: id, name: feature.headline))
            }
        }
    }

    private func startHeartbeat() {
        let mode = AggregateMode.shared
        guard let playlist = mode.likedPlaylist(of: .netease),
              let seed = mode.likedIDs(of: .netease).randomElement() else {
            ToastCenter.shared.show(String(localized: "先收藏一些云村歌曲吧"))
            return
        }
        Task {
            do {
                let tracks = try await MusicProviderContext.scope(.netease) {
                    try await NeteaseAPI.intelligenceList(songID: seed, playlistID: playlist.id)
                }
                guard !tracks.isEmpty else {
                    ToastCenter.shared.show(String(localized: "心动模式暂时不可用"))
                    return
                }
                player.play(tracks: tracks, source: .playlist(playlist.id), context: .heartbeat)
                ToastCenter.shared.show(String(localized: "已开启心动模式"))
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    private func icon(for feature: AggregateFeature) -> String {
        switch feature.action {
        case .fm, .qqScene, .qishuiScene, .heartbeat: "waveform"
        case .similarArtists: "person.2"
        case .open(.radarPlaylist): "dot.radiowaves.left.and.right"
        case .open(.aggregate(.radars)): "dot.radiowaves.left.and.right"
        case .open(.aggregate(.daily)): "sun.max"
        default: "music.note.list"
        }
    }

}

/// The platform's mark before the usual section header.
struct AggregateSectionHeader: View {
    let provider: MusicProvider
    let title: String
    var action: (() -> Void)?

    var body: some View {
        SectionHeader(title: LocalizedStringKey(title), action: action)
        .frame(maxWidth: .infinity, minHeight: HomeLayout.songHeaderHeight, alignment: .leading)
        .padding(.horizontal, Theme.Layout.contentInset)
        .aboveHorizontalScroller()
    }
}

enum AggregatePage: Hashable {
    case daily(MusicProvider), liked(MusicProvider), qishuiModes(MusicProvider), radars(MusicProvider)
    case discovery(MusicProvider, HomeDiscoverySlot)

    var provider: MusicProvider {
        switch self {
        case .daily(let provider), .liked(let provider), .qishuiModes(let provider), .radars(let provider),
             .discovery(let provider, _): return provider
        }
    }

    var title: String {
        switch self {
        case .daily(let provider): return AggregateProviderHome.dailyTitle(of: provider)
        case .liked: return String(localized: "根据你喜爱的歌曲推荐")
        case .qishuiModes: return String(localized: "其他模式")
        case .radars: return String(localized: "雷达歌单")
        case .discovery(_, let slot): return slot.title
        }
    }
}

/// A dedicated page opened by a recommendation option.
struct AggregatePageView: View {
    let page: AggregatePage
    @ObservedObject private var model = AggregateHomeModel.shared
    @State private var qishuiModeStyleSeed = Int.random(in: 0..<112)
    #if os(macOS)
    @State private var qishuiModeIcons: [String: CGImage] = [:]
    #endif

    private var home: AggregateProviderHome? { model.home(of: page.provider) }

    private var songs: [Track]? {
        switch page {
        case .daily: return home?.daily ?? []
        case .liked: return home?.suggestions.likedTracks ?? []
        case .discovery(_, let slot):
            guard slot.showsSongRows else { return nil }
            if case .songs(let tracks) = home?.discovery.contents[slot] { return tracks }
            return []
        case .qishuiModes, .radars: return nil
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
        .background {
            FlowingPalettePageBackground(
                palette: page.provider.palette,
                paletteKey: "provider-\(page.provider.rawValue)"
            )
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
                HStack {
                    Text(page.title).font(Theme.Typography.detailTitle).lineLimit(1)
                }
                if scenes.isEmpty {
                    EmptyStateView(icon: "waveform", title: "暂无其他听歌模式")
                        .frame(minHeight: 220)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: ListeningModeCard.side))],
                              alignment: .leading, spacing: Theme.Spacing.small) {
                        ForEach(scenes) { scene in
                            ListeningModeCard(
                                title: scene.title,
                                mode: qishuiModeStyleKey(for: scene),
                                icon: qishuiModeIcon(for: scene.mode),
                                status: .idle
                            ) {
                                PlayerService.shared.playQishuiScene(scene)
                            }
                        }
                    }
                }
                PlayerClearanceSpacer()
            }
            .padding(.horizontal, Theme.Layout.contentInset)
            .padding(.top, Theme.Layout.contentInset)
        }
        .navigationTitle(page.title)
        #if os(macOS)
        .task {
            let icons = await ListeningModeIcons.thumbnails.value
            if !Task.isCancelled { qishuiModeIcons = icons }
        }
        #endif
    }

    private func qishuiModeIcon(for mode: String) -> Image {
        #if os(macOS)
        ListeningModeIcons.image(for: mode, in: qishuiModeIcons)
        #else
        ListeningModeIcons.image(for: mode)
        #endif
    }

    private func qishuiModeStyleKey(for scene: QishuiListeningScene) -> String {
        let modeHash = (scene.mode + scene.title).utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF }
        return "random-\((modeHash + qishuiModeStyleSeed) % 112)"
    }

    private var grid: some View {
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                HStack {
                    Text(page.title).font(Theme.Typography.detailTitle).lineLimit(1)
                }
                if case .radars = page, home?.radars.isEmpty == true {
                    if let error = home?.radarError {
                        ErrorStateView(message: error) { Task { await home?.load(force: true) } }
                            .frame(minHeight: 180)
                    } else if home?.isLoadingRadars == true {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 180)
                    } else {
                        EmptyStateView(icon: "dot.radiowaves.left.and.right",
                                       title: home?.isSignedIn == true ? "暂无雷达歌单" : "登录后查看雷达歌单")
                            .frame(minHeight: 180)
                    }
                } else {
                    CardGrid { cards }
                }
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
        case .radars:
            ForEach(home?.radars ?? []) { radar in
                NavigationLink(value: Destination.radarPlaylist(radar.id)) {
                    CoverCardBody(coverURL: radar.coverURL?.resizedImageURL(384),
                                  title: radar.title, subtitle: radar.subtitle)
                }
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
        case .qishuiModes, .radars: return nil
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
        .background {
            FlowingPalettePageBackground(
                palette: page.provider.palette,
                paletteKey: "provider-\(page.provider.rawValue)"
            )
        }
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
