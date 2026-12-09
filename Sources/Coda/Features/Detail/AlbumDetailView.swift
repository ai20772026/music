import SwiftUI
import OSLog

struct AlbumDetailView: View {
    let albumID: Int
    private let providerOverride: MusicProvider?

    @State private var album: AlbumDetail?
    @State private var tracks: [Track] = []
    @StateObject private var otherAlbumPages = HorizontalPageSource<AlbumSummary>(pageSize: 12)
    @State private var otherAlbumArtistID: Int?
    private var otherAlbums: [AlbumSummary] { otherAlbumPages.items.filter { $0.id != albumID } }
    @State private var isSubscribed = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showFullDescription = false
    @State private var refreshGate = PanelRefreshGate()
    @State private var authentication: String?
    @State private var filter = ""
    @State private var searchFocused = false
    @State private var isSubscribing = false
    @State private var animatedArtworkURL: URL?
    @ObservedObject private var downloads = DownloadManager.shared
    #if os(iOS)
    @ObservedObject private var localAlbumFavorites = LocalAlbumFavoritesStore.shared
    #endif

    private let player = PlayerService.shared
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.detailArtworkPalette) private var detailArtworkPalette
    @Environment(\.replaceDestination) private var replaceDestination
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Coda", category: "AnimatedArtwork")

    private var isCompact: Bool { phoneLayout.isEnabled }

    var phoneLayout = PhonePageLayout()
    private var usesPlaylistStyle: Bool { phoneLayout.isEnabled }

    private var animatedArtworkLookupKey: String {
        #if os(iOS)
        guard settings.animatedArtworkEnabled, let album else { return "disabled" }
        return "\(album.artist?.name ?? tracks.first?.artistNames ?? "")|\(album.name)"
        #else
        return "disabled"
        #endif
    }

    init(albumID: Int, provider: MusicProvider? = nil) {
        self.albumID = albumID
        providerOverride = provider
    }

    private var displayedTracks: [Track] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return tracks.filter {
            query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
                || $0.artistNames.localizedCaseInsensitiveContains(query)
                || $0.album.name.localizedCaseInsensitiveContains(query)
        }
    }

    /// Only a collection with songs to show may replace the online page,
    /// otherwise an empty list would hide the error and its retry button.
    private var savedCollectionID: String? {
        let id = "album:\(albumID)"
        return downloads.downloadedSongs(in: id).isEmpty ? nil : id
    }

    var body: some View {
        Group {
            if let savedCollectionID, !downloads.network.connected || errorMessage != nil {
                DownloadedMusicView(collectionID: savedCollectionID)
            } else { onlineContent }
        }
        .panelRefresh(key: "album:\(albumID):\(account.libraryRevision):\(MusicProviderContext.shared.authenticationKey ?? "guest")") { force in
            if downloads.network.connected || savedCollectionID == nil { await load(force: force) }
        }
        .phoneCoverFlow(title: album?.name ?? "", tracks: displayedTracks, isLoading: isLoading && errorMessage == nil, cover: album?.picUrl, source: .album(albumID),
                        context: album.map { .album(id: albumID, name: $0.name) })
        .safeAreaInset(edge: .top) {
            PanelRefreshFailure(message: album == nil || savedCollectionID != nil ? nil : errorMessage) {
                Task { await load() }
            }
        }
        .toolbar {
            if errorMessage != nil, downloads.network.connected, album != nil || savedCollectionID != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("重试")
                        .help("重试")
                }
            }
        }
    }

    private var otherAlbumLoading: HorizontalPageLoading {
        otherAlbumPages.loading { limit, offset in
            guard let id = otherAlbumArtistID else { return .init(items: [], hasMore: false) }
            let result = try await MusicProviderContext.scope(provider) {
                try await NeteaseAPI.artistAlbums(id: id, limit: limit, offset: offset)
            }
            return .init(items: result.hotAlbums, hasMore: result.more ?? (result.hotAlbums.count == limit))
        }
    }

    private var onlineContent: some View {
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                if let album {
                    albumHeader(album)
                        .aboveHorizontalScroller()
                } else if isLoading {
                    loadingHeader
                    MusicLibraryLoadingView(rowsPerColumn: usesPlaylistStyle ? 6 : 7,
                                            scrollsHorizontally: !usesPlaylistStyle,
                                            showsHorizontalPanel: !usesPlaylistStyle)
                } else if let errorMessage {
                    ErrorStateView(message: errorMessage) { Task { await load() } }
                        .frame(minHeight: 400)
                }
                if !tracks.isEmpty {
                    MusicTrackPanel(tracks: displayedTracks,
                                    scrollsHorizontally: !usesPlaylistStyle,
                                    showsHorizontalPanel: !usesPlaylistStyle,
                                    source: .album(albumID),
                                              context: album.map { .album(id: albumID, name: $0.name) })
                }
                if let album {
                    albumFooter(album)
                }
                VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                    if !otherAlbums.isEmpty {
                        SectionHeader(title: "该歌手的其他专辑")
                            .padding(.horizontal, Theme.Layout.contentInset)
                            .padding(.top, Theme.Spacing.control)

                        ProfileDetailCoverShelf(itemCount: otherAlbums.count, resetKey: albumID, loading: otherAlbumLoading) { visibleCount in
                            ForEach(otherAlbums.prefix(visibleCount)) { item in
                                NavigationLink(value: destination(for: item.id)) {
                                    CoverCardBody(coverURL: item.picUrl?.resizedImageURL(384),
                                                  title: item.name,
                                                  subtitle: Formatters.date(fromMS: item.publishTime))
                                }
                                .buttonStyle(.interactiveCard)
                            }
                        }
                    }
                    PlayerClearanceSpacer()
                }
            }
        }
        .loadingCrossfade(album == nil && isLoading)
        .musicLibraryArtworkBackground(album?.picUrl)
        .musicLibraryNavigationTitle(album?.name ?? String(localized: "专辑"), enabled: true)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: animatedArtworkLookupKey) {
            await loadAnimatedArtwork()
        }
    }

    private var provider: MusicProvider { providerOverride ?? account.provider(for: albumID) }

    private func destination(for id: Int) -> Destination {
        providerOverride.map { .providerAlbum($0, id) } ?? .album(id)
    }

    private func loadAnimatedArtwork() async {
        #if os(iOS)
        animatedArtworkURL = nil
        guard settings.animatedArtworkEnabled,
              let album,
              let artist = album.artist?.name ?? tracks.first?.artistNames,
              !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !album.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        do {
            let result = try await AnimatedArtworkAPI.shared.search(artist: artist, album: album.name)
            guard !Task.isCancelled else { return }
            animatedArtworkURL = result?.squareURL
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !Task.isCancelled else { return }
            animatedArtworkURL = nil
            logger.error("Album artwork lookup failed: \(error.localizedDescription, privacy: .public)")
        }
        #endif
    }

    private var isCollected: Bool {
        guard provider == account.provider else { return AggregateCollections.shared.isCollected(album: albumID) }
        return account.likedAlbums.contains { $0.id == albumID }
    }

    private func refreshCollection(force: Bool) async {
        guard provider == account.provider else { await AggregateCollections.shared.load(provider, force: force); return }
        await account.refreshSublists(force: force)
    }

    private func load(force: Bool = true) async {
        guard !isSubscribing else { return }
        let binding = MusicProviderContext.shared.authenticationKey
        if authentication != binding {
            authentication = binding; isSubscribed = false
            otherAlbumPages.replace([], hasMore: false)
            otherAlbumArtistID = nil
        }
        let key = "\(albumID):\(binding ?? "guest"):\(account.libraryRevision):\(downloads.network.connected)"
        guard let ticket = refreshGate.begin(key: key, lifetime: 300, force: force) else { return }
        var success = false
        otherAlbumPages.invalidate()
        isLoading = album == nil
        errorMessage = nil
        defer {
            if refreshGate.isCurrent(ticket) { isLoading = false }
            refreshGate.finish(ticket, success: success)
        }
        do {
            let response = try await MusicProviderContext.scope(provider) {
                try await NeteaseAPI.album(id: albumID)
            }
            guard refreshGate.accepts(ticket), binding == MusicProviderContext.shared.authenticationKey else { return }
            album = response.album
            tracks = response.songs
            if provider != .qq { isLoading = false }
            if provider == .qq { isSubscribed = isCollected }
            if provider == .qishui, account.isLoggedIn(on: provider) {
                await refreshCollection(force: force)
                guard refreshGate.accepts(ticket), binding == MusicProviderContext.shared.authenticationKey else { return }
                isSubscribed = isCollected
            } else if provider.supports(.collectionAlbums), account.isLoggedIn(on: provider) {
                let dynamic = try? await MusicProviderContext.scope(provider) {
                    try await NeteaseAPI.albumDynamic(id: albumID)
                }
                if let dynamic {
                    guard refreshGate.accepts(ticket), binding == MusicProviderContext.shared.authenticationKey else { return }
                    isSubscribed = dynamic.isSub ?? false
                }
            }
            isLoading = false
            if let artistID = response.album.artist?.id {
                let albums = try? await MusicProviderContext.scope(provider) {
                    try await NeteaseAPI.artistAlbums(id: artistID, limit: 12)
                }
                if let albums {
                    guard refreshGate.accepts(ticket), binding == MusicProviderContext.shared.authenticationKey else { return }
                    otherAlbumArtistID = artistID
                    otherAlbumPages.replace(albums.hotAlbums, hasMore: albums.more ?? (albums.hotAlbums.count == 12))
                }
            }
            success = refreshGate.accepts(ticket) && binding == MusicProviderContext.shared.authenticationKey
        } catch {
            guard refreshGate.accepts(ticket), binding == MusicProviderContext.shared.authenticationKey else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func page(_ album: AlbumDetail) -> PlatformPage {
        .album(album, id: albumID, tracks: tracks, provider: provider)
    }

    @ViewBuilder
    private func albumFooter(_ album: AlbumDetail) -> some View {
        let details = [album.subType, album.company]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !details.isEmpty || album.artist != nil {
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                if !details.isEmpty {
                    Text(details.joined(separator: " · "))
                }
                if let artist = album.artist {
                    Text(artist.name)
                }
            }
            .font(Theme.Typography.secondary)
            .foregroundStyle(.secondary)
            .padding(.horizontal, phoneLayout.contentInset)
            .padding(.top, -Theme.Spacing.small)
        }
    }

    @ViewBuilder
    private func albumHeader(_ album: AlbumDetail) -> some View {
        Group {
            if usesPlaylistStyle {
                if animatedArtworkURL != nil {
                    VStack(spacing: Theme.Spacing.component) {
                        DetailArtworkHero(artworkURL: album.picUrl, animatedArtworkURL: animatedArtworkURL) {
                            VStack(spacing: 4) {
                                Text(album.name)
                                    .font(.system(size: 34, weight: .bold))
                                    .foregroundStyle(detailArtworkPalette.onBackground)
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.72)
                                    .accessibilityAddTraits(.isHeader)
                                Text(album.artist?.name ?? String(localized: "专辑"))
                                    .font(Theme.Typography.secondary)
                                    .foregroundStyle(detailArtworkPalette.onBackgroundVariant)
                                    .lineLimit(1)
                                Text(albumMetadata(album))
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(detailArtworkPalette.onBackgroundVariant)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                        }
                        albumActionRow(album)
                        PlaylistSearchBar(
                            text: $filter,
                            isFocused: $searchFocused,
                            placeholder: String(localized: "在专辑中搜索")
                        )
                        .padding(.horizontal, phoneLayout.contentInset)
                    }
                } else {
                    PlaylistHeader(
                        artworkURL: album.picUrl, title: album.name,
                        subtitle: album.artist?.name ?? String(localized: "专辑"),
                        avatarURL: album.artist?.picUrl,
                        metadataText: albumMetadata(album),
                        showsArtworkGlow: false,
                        usesArtworkPageStyle: false,
                        filter: $filter, searchFocused: $searchFocused,
                        searchPlaceholder: String(localized: "在专辑中搜索")
                    ) {
                        albumActionRow(album)
                    }
                }
            } else {
                PlaylistHeader(
                    artworkURL: album.picUrl, animatedArtworkURL: animatedArtworkURL, title: album.name,
                    subtitle: album.artist?.name ?? String(localized: "专辑"),
                    avatarURL: album.artist?.picUrl,
                    metadataText: albumMetadata(album),
                    showsArtworkGlow: animatedArtworkURL != nil,
                    usesArtworkPageStyle: true,
                    filter: $filter, searchFocused: $searchFocused,
                    searchPlaceholder: String(localized: "在专辑中搜索")
                ) {
                    albumActionRow(album)
                }
            }
        }
        .sheet(isPresented: $showFullDescription) {
            NavigationStack {
                ScenePreservingScrollView {
                    Text(album.description ?? "").padding(Theme.Spacing.phonePage)
                }
                .navigationTitle("专辑简介")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { showFullDescription = false }
                    }
                }
            }
        }
    }

    private func albumMetadata(_ album: AlbumDetail) -> String {
        let trackSummary = "\(tracks.count) 首歌曲 · \(totalDuration)"
        guard album.publishTime > 0 else { return trackSummary }
        return "\(trackSummary) · \(Formatters.date(fromMS: album.publishTime))"
    }

    private func albumActionRow(_ album: AlbumDetail) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            Button {
                if !player.shuffleEnabled { player.toggleShuffle() }
                player.play(tracks: displayedTracks, source: .album(albumID),
                            context: .album(id: albumID, name: album.name))
            } label: {
                albumActionIcon("shuffle")
            }
            .disabled(displayedTracks.isEmpty)
            .accessibilityLabel("随机播放专辑")
            .accessibilityIdentifier("albumShuffle")

            Button {
                player.play(tracks: displayedTracks, source: .album(albumID),
                            context: .album(id: albumID, name: album.name))
            } label: {
                Label("播放", systemImage: "play.fill")
                    .font(Theme.Typography.cardTitle)
                    .frame(minWidth: 100, maxWidth: .infinity)
                    .frame(height: 52)
                    .foregroundStyle(.black)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(displayedTracks.isEmpty)
            .accessibilityIdentifier("albumPlay")

            Button(action: toggleSubscribe) {
                CollectionStarIcon(isSelected: isSubscribed)
                    .font(.title2.weight(.semibold))
                    .frame(width: 52, height: 52)
                    .compatGlass(interactive: true, in: Circle())
                    .overlay(Circle().stroke(.primary.opacity(0.12), lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!provider.supports(.collectionAlbums) || !account.isLoggedIn(on: provider)
                      || isLoading || isSubscribing)
            .accessibilityLabel(isSubscribed ? String(localized: "取消收藏专辑") : String(localized: "收藏专辑"))
            .accessibilityIdentifier("albumSubscribe")

            Menu {
                #if os(iOS)
                Button {
                    let favorite = LocalAlbumFavorite(
                        albumID: albumID,
                        provider: provider,
                        name: album.name,
                        artistName: album.artist?.name ?? "",
                        coverURL: album.picUrl,
                        publishTime: album.publishTime
                    )
                    do {
                        try localAlbumFavorites.toggle(favorite)
                        ToastCenter.shared.show(localAlbumFavorites.contains(albumID: albumID, provider: provider)
                                                ? String(localized: "已添加到本地收藏专辑")
                                                : String(localized: "已从本地收藏专辑移除"))
                    } catch {
                        ToastCenter.shared.show("保存本地专辑收藏失败：\(error.localizedDescription)")
                    }
                } label: {
                    Label(localAlbumFavorites.contains(albumID: albumID, provider: provider)
                          ? "从本地收藏专辑移除" : "添加到本地收藏专辑",
                          systemImage: localAlbumFavorites.contains(albumID: albumID, provider: provider)
                            ? "bookmark.slash" : "bookmark")
                }
                #endif
                if let artist = album.artist {
                    NavigationLink(value: Destination.artist(artist.id)) {
                        Label("查看歌手", systemImage: "person.fill")
                    }
                }
                if let description = album.description, !description.isEmpty {
                    Button { showFullDescription = true } label: {
                        Label("专辑简介", systemImage: "text.alignleft")
                    }
                }
                PlatformPageMenu(page: page(album), replace: replaceDestination)
                DownloadCollectionButton(tracks: tracks, owner: "album:\(albumID)",
                                         name: album.name, menuPresentation: true)
            } label: {
                PlaylistMoreLabel()
            }
            .preparesPlatforms(of: page(album))
            .accessibilityLabel("更多操作")
            .accessibilityIdentifier("albumMoreActions")
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 380)
        .padding(.horizontal, phoneLayout.contentInset)
    }

    private func albumActionIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.title2.weight(.semibold))
            .frame(width: 52, height: 52)
            .compatGlass(interactive: true, in: Circle())
            .overlay(Circle().stroke(.primary.opacity(0.12), lineWidth: 1))
            .contentShape(Circle())
    }

    private var totalDuration: String {
        let totalMS = tracks.reduce(into: 0) { $0 += $1.durationMS }
        return Formatters.longDuration(TimeInterval(totalMS) / 1000)
    }

    private func toggleSubscribe() {
        guard !isSubscribing else { return }
        refreshGate.invalidate()
        isSubscribing = true
        let binding = MusicProviderContext.shared.authenticationKey
        let target = !isSubscribed
        Task {
            defer { isSubscribing = false }
            do {
                try await MusicProviderContext.scope(provider) {
                    try await NeteaseAPI.subscribeAlbum(id: albumID, subscribe: target)
                }
                guard binding == MusicProviderContext.shared.authenticationKey else { return }
                isSubscribed = target
                ToastCenter.shared.show(isSubscribed ? String(localized: "已收藏专辑") : String(localized: "已取消收藏"))
                if provider == .qishui || provider == .qq { await refreshCollection(force: true) }
            } catch {
                guard binding == MusicProviderContext.shared.authenticationKey else { return }
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    private var loadingHeader: some View {
        MusicLibraryHeaderSkeleton()
    }
}
