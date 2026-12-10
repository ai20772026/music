#if os(iOS)
import Testing
@testable import CodaCore

@Suite("Bilibili favorite response")
@MainActor
struct BilibiliFavoriteParsingTests {
    @Test func emptyFolderMapMeansNotFavorited() throws {
        #expect(try BilibiliIOSAPI.favoriteState(from: [String: Int](), folderID: 42) == false)
        #expect(try BilibiliIOSAPI.favoriteState(from: ["7": 1], folderID: 42) == false)
    }

    @Test func parsesFolderStateMapAndRecordList() throws {
        #expect(try BilibiliIOSAPI.favoriteState(from: ["42": 1], folderID: 42))
        #expect(try BilibiliIOSAPI.favoriteState(from: ["42": 0], folderID: 42) == false)

        let response: [String: Any] = [
            "list": [["fid": 42, "fav_state": 1]],
        ]
        #expect(try BilibiliIOSAPI.favoriteState(from: response, folderID: 42))
    }

    @Test func parsesEmptyAndIdentifierListFavoriteResponses() throws {
        #expect(try BilibiliIOSAPI.favoriteState(from: ["count": 0], folderID: 42) == false)
        #expect(try BilibiliIOSAPI.favoriteState(from: NSNull(), folderID: 42) == false)
        #expect(try BilibiliIOSAPI.favoriteState(from: ["data": ["list": [42, 84]]], folderID: 42))
        #expect(try BilibiliIOSAPI.favoriteState(
            from: ["list": [["media_id": 42, "fav_state": 1]]],
            folderID: 42
        ))
        #expect(try BilibiliIOSAPI.favoriteState(from: ["42": ["fav_state": "true"]], folderID: 42))
    }

    @Test func searchUsesWbiEndpointAndSignsPagingParameters() throws {
        let url = try BilibiliIOSAPI.makeSearchURL(keyword: "歌曲 搜索", page: 2, pageSize: 99, salt: "test-salt")
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(
            uniqueKeysWithValues: try #require(components.queryItems).map { ($0.name, $0.value ?? "") }
        )

        #expect(components.path == "/x/web-interface/wbi/search/type")
        #expect(query["search_type"] == "video")
        #expect(query["keyword"] == "歌曲 搜索")
        #expect(query["page"] == "2")
        #expect(query["pagesize"] == "50")
        #expect(query["wts"] != nil)
        #expect(query["w_rid"]?.count == 32)
    }

    @Test func downloadedBilibiliAudioUsesDeviceScopedOfflineIdentity() throws {
        let identity = OfflineAudioIdentity(
            accountScope: DownloadManager.scope,
            trackID: 42,
            source: BilibiliDownload.source,
            quality: AudioQuality.exhigh.rawValue,
            format: .m4a,
            contentMD5: ""
        )
        let descriptor = OfflineAudioDescriptor(identity: identity, byteCount: 4096, duration: 30)

        try descriptor.validate()
        #expect(OfflineAudioIdentity.downloadSources.contains(BilibiliDownload.source))
    }

    @Test func bilibiliTrackUsesAResolvablePlatformFallback() {
        let song = ProviderSong(
            id: 42, name: "Track", artists: "Artist", album: "Album", coverURL: nil,
            duration: 30, source: .bilibili,
            bilibili: BilibiliTrackReference(bvid: "BV1234567890", aid: 42, cid: 7, page: 1, partTitle: "Track")
        )
        let track = Track(
            id: 42, song: song, artists: [ArtistRef(id: 1, name: "Artist")],
            album: AlbumRef(id: 1, name: "Album", picUrl: nil)
        )

        #expect(track.isBilibili)
        let query = UnblockQuery(track: track)
        #expect(query.origin == .bodian)
        #expect(query.preferredPlatform == nil)
        #expect(CustomUnblockSource.platforms(for: query, declared: ["kw": [], "wy": []]) == ["wy", "kw"])
    }
}
#endif
