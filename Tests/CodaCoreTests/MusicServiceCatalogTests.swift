import Foundation
import Testing
@testable import CodaCore

@Suite("Shared music interface contract")
@MainActor
struct MusicServiceCatalogTests {
    @Test func everyOperationHasAnExplicitMapping() {
        #expect(Set(MusicServiceCatalog.mappings.keys) == Set(MusicServiceFeature.allCases))
        for feature in MusicServiceFeature.allCases {
            #expect(MusicProvider.netease.supports(feature))
        }
    }

    @Test func qqDoesNotAdvertiseNetEaseOnlyFeatures() {
        #expect(MusicProvider.qq.supports(.recommendedPlaylists))
        #expect(MusicProvider.qq.supports(.dailySongs))
        #expect(MusicProvider.qq.supports(.toplists))
        for feature: MusicServiceFeature in [.personalizedSuggestions, .personalFM, .cloud, .playlistChanges] {
            #expect(MusicProvider.qq.supports(feature))
        }
        for feature: MusicServiceFeature in [.radarPlaylists, .regionalSongs, .highQualityPlaylists,
                                             .intelligenceList, .profileStatistics, .cloudChanges, .accountSync] {
            #expect(!MusicProvider.qq.supports(feature))
        }
        #expect(MusicProvider.qq.dailySongsTitle == "每日 30 首")
        #expect(MusicProvider.kugou.dailySongsTitle == "每日 30 首")
        #expect(QishuiListeningScene.defaultRecommendation.title == "默认模式")
        #expect(ExploreCategory.all(of: [.qq]).map(\.title) == ["推荐歌单"])
        #expect(ExploreCategory.all(of: [.kugou]).map(\.title) == ["推荐歌单", "热门歌单", "最新", "热藏", "飙升"])
    }

    @Test func externalHomeShelvesDoNotRequestUnavailableRegionalAPIs() async throws {
        var requestedAreas: [Int] = []
        let track = try PlatformMusicAPI.decode(Track.self, ["id": -123, "name": "External fixture"])
        let model = HomeDiscoveryModel(fetchHome: { _ in [.playlists: .playlists([])] },
                                       fetchPlaylists: { _ in Issue.record("Existing playlist shelf should be reused"); return [] },
                                       fetchSongs: { area in requestedAreas.append(area); return [track] },
                                       availableSlots: { [.playlists, .trending] })
        await model.load(loggedIn: false, force: true)
        #expect(requestedAreas == [0])
        #expect(model.failedSlots.isEmpty)
        #expect(model.contents[.regional] == nil)
        guard case .songs(let tracks) = model.contents[.trending] else {
            Issue.record("External songs did not populate the existing song shelf"); return
        }
        #expect(tracks.map(\.id) == [-123])
    }

    @Test func kugouRetainsItsSupportedRadioAndWritableFavorites() {
        #expect(MusicProvider.kugou.supports(.personalFM))
        #expect(MusicProvider.kugou.supports(.likedSongs))
        #expect(MusicProvider.kugou.supports(.favoriteChanges))
        #expect(MusicProvider.kugou.homeDiscoverySlots == [.playlists, .trending, .forYou, .newSongs, .hiddenGems])
    }

    @Test func miguAndKuwoExposeEntitySearchAndDetailRoutes() {
        for provider: MusicProvider in [.migu, .kuwo] {
            #expect(provider.supports(.searchSongs))
            #expect(provider.supports(.searchArtists))
            #expect(provider.supports(.searchAlbums))
            #expect(provider.supports(.searchPlaylists))
            #expect(provider.supports(.artistDetail))
            #expect(provider.supports(.artistAlbums))
            #expect(provider.supports(.albumDetail))
            #expect(provider.supports(.playlistDetail))
            #expect(provider.supports(.playback))
            #expect(provider.supports(.audioQualities))
            #expect(!provider.supports(.login))
            #expect(!provider.supports(.lyrics))
        }
    }

    @Test func accountListsIncludeOnlyLoginCapableProviders() {
        #expect(AccountCardEntry.accountProviders(in: MusicProvider.allCases) == [
            .netease, .qq, .kugou, .qishui, .bodian
        ])
    }

    @Test func accountReorderingPreservesSearchOnlyProviderPositions() {
        let currentOrder: [MusicProvider] = [.netease, .migu, .qq, .kuwo, .kugou, .qishui, .bodian]
        let entries: [AccountCardEntry] = [
            .guest(.kugou), .guest(.netease), .guest(.qq), .guest(.qishui), .guest(.bodian)
        ]

        #expect(MusicAccountsSection.platformOrder(of: entries, preserving: currentOrder) == [
            .kugou, .migu, .netease, .kuwo, .qq, .qishui, .bodian
        ])
    }
}
