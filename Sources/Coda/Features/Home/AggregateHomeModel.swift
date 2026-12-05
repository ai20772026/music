import Combine
import Foundation

/// One enabled platform's recommendations on the aggregated home page.
@MainActor
final class AggregateProviderHome: ObservableObject, Identifiable {
    /// The user ID of a platform browsed without an account.
    nonisolated static let guestID = "guest"
    let provider: MusicProvider
    let userID: String
    /// Personal modules (daily songs, radars) need an account.
    var isSignedIn: Bool { userID != Self.guestID }
    nonisolated let id: String
    let discovery = HomeDiscoveryModel()
    let suggestions = HomeSongSuggestionsModel()
    @Published private(set) var daily: [Track] = []
    @Published private(set) var radars: [NeteaseAPI.RadarPlaylist] = []
    @Published private(set) var isLoadingDaily = false
    @Published private(set) var isLoadingRadars = false
    @Published private(set) var dailyError: String?
    @Published private(set) var radarError: String?
    private let dailyGate = PanelRefreshGate()
    private let radarGate = PanelRefreshGate()
    @Published private(set) var scenes: [QishuiListeningScene] = []
    /// Until the first answer, successful or not. The last known modes show meanwhile.
    @Published private(set) var isLoadingScenes: Bool
    private let scenesGate = PanelRefreshGate()

    init(provider: MusicProvider, userID: String) {
        self.provider = provider
        self.userID = userID
        id = "\(provider.rawValue):\(userID)"
        let saved = provider == .qishui ? QishuiSceneCache.load(userID: userID) : []
        scenes = saved
        isLoadingScenes = saved.isEmpty
    }

    var dailyTitle: String { Self.dailyTitle(of: provider) }

    /// Bodian calls its daily songs 「潮趣日推」.
    nonisolated static func dailyTitle(of provider: MusicProvider) -> String {
        provider == .bodian ? String(localized: "潮趣日推") : provider.dailySongsTitle
    }

    /// A module's playlists, without the one the daily card already plays.
    func playlists(in slot: HomeDiscoverySlot) -> [PlaylistSummary] {
        guard case .playlists(let items) = discovery.contents[slot] else { return [] }
        guard provider == .bodian else { return items }
        return items.filter { !PlatformMusicAPI.shared.isBodianDaily($0.id) }
    }

    /// Not cancelled by the page that asked for it: a page that restarts its load
    /// while the accounts settle would otherwise drop requests already under way,
    /// and the gates would turn the second attempt away.
    func load(force: Bool) async {
        // Every request below reads this platform as the current one.
        await MusicProviderContext.scope(provider) {
            await Task {
                async let songs: Void = loadDaily(force: force)
                async let shelves: Void = loadDiscovery(force: force)
                async let similar: Void = loadSuggestions(force: force)
                async let radar: Void = loadRadars(force: force)
                async let modes: Void = loadScenes(force: force)
                _ = await (songs, shelves, similar, radar, modes)
            }.value
        }
    }

    private func loadDiscovery(force: Bool) async {
        guard provider == .kugou || provider == .bodian else { return }
        await discovery.load(loggedIn: isSignedIn, force: force)
    }

    private func loadDaily(force: Bool) async {
        guard provider != .bodian, isSignedIn, provider.supports(.dailySongs) else { return }
        let key = "\(MusicProviderContext.shared.authenticationKey ?? ""):\(SidebarResources.dailyPeriod())"
        guard let ticket = dailyGate.begin(key: key, lifetime: 1800, force: force) else { return }
        isLoadingDaily = true
        var success = false
        defer {
            if dailyGate.isCurrent(ticket) { isLoadingDaily = false }
            dailyGate.finish(ticket, success: success)
        }
        do {
            let tracks = try await NeteaseAPI.dailyRecommendSongs()
            guard dailyGate.accepts(ticket) else { return }
            daily = tracks
            dailyError = nil
            success = true
        } catch {
            guard dailyGate.accepts(ticket) else { return }
            dailyError = error.localizedDescription
        }
    }

    private func loadScenes(force: Bool) async {
        guard provider == .qishui,
              let ticket = scenesGate.begin(key: MusicProviderContext.shared.authenticationKey ?? "", lifetime: 900, force: force) else { return }
        isLoadingScenes = scenes.isEmpty
        var success = false
        defer {
            if scenesGate.isCurrent(ticket) { isLoadingScenes = false }
            scenesGate.finish(ticket, success: success)
        }
        guard let fresh = try? await QishuiMusicAPI.shared.listeningScenes(), scenesGate.accepts(ticket) else { return }
        if fresh != scenes {
            scenes = fresh
            QishuiSceneCache.save(fresh, userID: userID)
        }
        success = true
    }

    func replaceDaily(_ rejected: Track, with replacement: Track) {
        daily.replaceRecommendation(rejected, with: replacement)
    }

    private func loadRadars(force: Bool) async {
        guard isSignedIn, provider.supports(.radarPlaylists),
              let ticket = radarGate.begin(key: MusicProviderContext.shared.authenticationKey ?? "", lifetime: 900, force: force) else { return }
        isLoadingRadars = true
        var success = false
        defer {
            if radarGate.isCurrent(ticket) { isLoadingRadars = false }
            radarGate.finish(ticket, success: success)
        }
        do {
            let fresh = try await NeteaseAPI.radarPlaylists()
            guard radarGate.accepts(ticket) else { return }
            radars = fresh
            radarError = nil
            success = true
        } catch {
            guard radarGate.accepts(ticket) else { return }
            radarError = error.localizedDescription
        }
    }

    func loadSuggestions(force: Bool) async {
        guard isSignedIn, provider.supports(.personalizedSuggestions) else { return }
        let liked = AggregateMode.shared.likedIDs(of: provider)
        guard !liked.isEmpty else { return }
        let context = HomeSongSuggestionsModel.Context(accountKey: id, uid: Int(userID), likedIDs: liked.sorted())
        let current = PlayerService.shared.currentTrack.flatMap { $0.provider == provider ? $0 : nil }
        await MusicProviderContext.scope(provider) {
            if force { await suggestions.load(context: context, currentTrack: current) }
            else { await suggestions.loadIfNeeded(context: context, currentTrack: current) }
        }
    }
}

/// What a featured card opens.
enum AggregateFeatureAction: Hashable {
    case open(Destination)
    case fm(MusicProvider)
    case qqScene
    case qishuiScene(QishuiListeningScene)
    case heartbeat
    case similarArtists
}

struct AggregateFeature: Identifiable {
    let id: String
    let provider: MusicProvider
    let artwork: FeaturedCard.Artwork
    let headline: String
    let caption: String
    let detail: String
    let action: AggregateFeatureAction
    /// Songs behind the card, when they are already loaded.
    var tracks: [Track] = []

    var playlistID: Int? {
        switch action {
        case .open(.playlist(let id)), .open(.radarPlaylist(let id)): return id
        default: return nil
        }
    }
}

@MainActor
final class AggregateHomeModel: ObservableObject {
    static let shared = AggregateHomeModel()
    @Published private(set) var homes: [AggregateProviderHome] = []
    private var observations: [String: AnyCancellable] = [:]

    /// Keeps each platform's loaded page; a changed account starts over.
    func sync() {
        let mode = AggregateMode.shared
        let providers = AppPlatformRegistry.musicProviders(intersecting: mode.browsingProviders)
        let next = providers.map { provider -> AggregateProviderHome in
            let userID = mode.userID(of: provider) ?? AggregateProviderHome.guestID
            return homes.first { $0.provider == provider && $0.userID == userID }
                ?? AggregateProviderHome(provider: provider, userID: userID)
        }
        guard next.map(\.id) != homes.map(\.id) else { return }
        homes = next
        let ids = Set(next.map(\.id))
        observations = observations.filter { ids.contains($0.key) }
        for home in next where observations[home.id] == nil {
            // Several slots finish together; redraw the page once for each burst.
            observations[home.id] = Publishers.Merge3(home.objectWillChange, home.discovery.objectWillChange,
                                                      home.suggestions.objectWillChange)
                .throttle(for: .milliseconds(120), scheduler: DispatchQueue.main, latest: true)
                .sink { [weak self] _ in self?.objectWillChange.send() }
        }
    }

    func home(of provider: MusicProvider) -> AggregateProviderHome? { homes.first { $0.provider == provider } }

    func load(force: Bool) async {
        sync()
        await withTaskGroup(of: Void.self) { group in
            for home in homes { group.addTask { await home.load(force: force) } }
        }
    }

    /// Interleave dynamic cards so each platform appears near the start of the row.
    var featureCards: [AggregateFeature] {
        let groups = homes.map(features)
        return (0..<(groups.map(\.count).max() ?? 0)).flatMap { index in
            groups.compactMap { $0.indices.contains(index) ? $0[index] : nil }
        }
    }

    private func features(of home: AggregateProviderHome) -> [AggregateFeature] {
        let provider = home.provider
        var mixes: [AggregateFeature] = []
        if provider != .bodian, !home.daily.isEmpty {
            mixes.append(.init(id: "daily:\(home.id)", provider: provider, artwork: .mix(variant: 0),
                               headline: home.dailyTitle, caption: String(localized: "专属推荐"),
                               detail: Self.artists(in: home.daily),
                               action: .open(.aggregate(.daily(provider))), tracks: home.daily))
        }
        // Continuous recommendations follow the account's taste.
        switch (provider == .qishui || home.isSignedIn) ? provider : nil {
        case .qishui:
            break
        case .qq:
            mixes.append(.init(id: "fm:\(home.id)", provider: provider, artwork: .mix(variant: 1),
                               headline: String(localized: "猜你喜欢"), caption: String(localized: "连续推荐"),
                               detail: String(localized: "根据你的口味，一首接一首"), action: .qqScene))
        case nil: break
        default:
            if provider.supports(.personalFM) {
                mixes.append(.init(id: "fm:\(home.id)", provider: provider, artwork: .mix(variant: 1),
                                   headline: provider == .kugou ? String(localized: "私人漫游")
                                       : provider == .bodian ? String(localized: "AI DJ")
                                       : String(localized: "漫游"),
                                   caption: String(localized: "连续推荐"),
                                   detail: String(localized: "根据你的口味，一首接一首"), action: .fm(provider)))
            }
        }
        return mixes
    }

    static func artists(in tracks: [Track], limit: Int = 6) -> String {
        var seen = Set<String>()
        let names = tracks.flatMap { $0.artists.map(\.name) }
            .flatMap { $0.components(separatedBy: " / ") }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard names.count > limit else { return names.joined(separator: "、") }
        return String(localized: "\(names.prefix(limit).joined(separator: "、"))以及其他")
    }
}
