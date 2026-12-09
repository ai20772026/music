import Foundation
import Testing
@testable import CodaCore

@Suite("Music provider isolation")
struct MusicProviderTests {
    @Test func platformDisplayNamesAreSeparateFromStableIdentifiers() {
        let aliases = ["云村", "鹅语", "犬秀", "蒸汽", "冰点", "迷谷", "扣我"]
        #expect(MusicProvider.allCases.map(\.rawValue) == ["netease", "qq", "kugou", "qishui", "bodian", "migu", "kuwo"])
        #expect(MusicProvider.allCases.map(\.name) == aliases)
        #expect(MusicProvider.allCases.map(\.shortName) == aliases)
        let songSources: [ProviderSongSource] = [.netease, .qq, .kugou, .qishui, .bodian, .migu, .kuwo, .bilibili]
        #expect(songSources.map(\.displayName) == aliases + ["比站"])
    }

    @Test func accountSwitchInvalidatesInFlightResponsesEvenWhenReturningToSameProvider() throws {
        let name = "MusicProviderTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let context = MusicProviderContext(provider: .netease, defaults: defaults)
        let initial = context.ticket
        context.activate(.qq)
        #expect(throws: CancellationError.self) { try context.check(initial) }
        #expect(throws: MusicProviderError.self) { try context.requireNetease() }
        let qq = context.ticket
        context.activate(.netease)
        #expect(throws: CancellationError.self) { try context.check(qq) }
        #expect(throws: CancellationError.self) { try context.check(initial) }
        try context.requireNetease()
        #expect(defaults.string(forKey: "music.provider") == "netease")
    }

    @MainActor @Test func platformIdentifiersSeparateServicesAndEntityKinds() {
        let qq = PlatformMusicAPI.identifier(provider: .qq, kind: "song", value: "123")
        let kugou = PlatformMusicAPI.identifier(provider: .kugou, kind: "song", value: "123")
        let playlist = PlatformMusicAPI.identifier(provider: .qq, kind: "playlist", value: "123")
        #expect(qq < 0 && kugou < 0 && playlist < 0)
        #expect(Set([qq, kugou, playlist, 123]).count == 4)
        #expect(qq == PlatformMusicAPI.identifier(provider: .qq, kind: "song", value: "123"))
    }

    @MainActor @Test func cachedTracksPreservePlatformHandlesAndShareLinks() throws {
        let song = ProviderSong(id: 123, name: "Fixture", artists: "Artist", album: "Album", coverURL: nil,
                             duration: 123, source: .qq, qqMid: "fixture-mid", qqMediaMid: "fixture-media", fee: 1)
        let bytes = try JSONEncoder().encode(song)
        let object: [String: Any] = ["id": -123, "name": "Fixture", "dt": 123000,
                                   "platformSong": try JSONSerialization.jsonObject(with: bytes)]
        let track = try PlatformMusicAPI.decode(Track.self, object)
        let restored = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(track))
        #expect(restored.platformSong == song)
        #expect(restored.id == -123)
        #expect(restored.musicShareURL?.absoluteString == "https://y.qq.com/n/ryqq/songDetail/fixture-mid")
        #expect(restored.playability(privilege: nil, isLoggedIn: true, vipType: 0) == .playable)
    }

    @Test func miguAndKuwoReferencesRoundTripWithTracks() throws {
        let migu = ProviderSong(
            id: 21, name: "Migu fixture", artists: "Singer", album: "Album",
            coverURL: URL(string: "https://example.com/migu.jpg"), duration: 180,
            source: .migu, migu: MiguTrackReference(songID: "migu-21", copyrightID: "copyright-21")
        )
        let kuwo = ProviderSong(
            id: 22, name: "Kuwo fixture", artists: "Singer", album: "Album",
            coverURL: URL(string: "https://example.com/kuwo.jpg"), duration: 181,
            source: .kuwo, kuwo: KuwoTrackReference(songID: "kuwo-22")
        )
        for song in [migu, kuwo] {
            let restored = try JSONDecoder().decode(ProviderSong.self, from: JSONEncoder().encode(song))
            #expect(restored == song)
        }
        #expect(migu.identityKey == "migu-copyright-21")
        #expect(kuwo.identityKey == "kuwo-kuwo-22")
    }

    @Test func miguAndKuwoReferencesDecodeLegacyMetadata() throws {
        let miguJSON = #"{"id":21,"name":"Migu","artists":"Singer","album":"Album","duration":180,"source":"migu","migu":{"songID":"migu-21","copyrightID":"copyright-21"}}"#
        let kuwoJSON = #"{"id":22,"name":"Kuwo","artists":"Singer","album":"Album","duration":181,"source":"kuwo","kuwo":{"songID":"kuwo-22"}}"#

        let migu = try JSONDecoder().decode(ProviderSong.self, from: Data(miguJSON.utf8))
        let kuwo = try JSONDecoder().decode(ProviderSong.self, from: Data(kuwoJSON.utf8))

        #expect(migu.migu?.albumID == "")
        #expect(migu.migu?.formats.isEmpty == true)
        #expect(kuwo.kuwo?.coverURL == "")
        #expect(kuwo.kuwo?.formats.isEmpty == true)
    }

    @MainActor @Test func legacyNetEaseTrackRemainsCompatible() throws {
        let track = try PlatformMusicAPI.decode(Track.self, ["id": 123, "name": "Legacy", "fee": 1])
        #expect(track.platformSong == nil)
        #expect(track.musicShareURL?.absoluteString == "https://music.163.com/#/song?id=123")
        #expect(track.playability(privilege: nil, isLoggedIn: false, vipType: 0) == .vipOnly)
    }

    @Test func capabilitiesPreventUnsupportedMutations() {
        #expect(MusicProvider.qq.supportsFavoriteChanges)
        #expect(MusicProvider.kugou.supportsFavoriteChanges)
        for provider: MusicProvider in [.migu, .kuwo] {
            #expect(provider.supports(.searchSongs))
            #expect(provider.supports(.playback))
            #expect(provider.supports(.audioQualities))
            #expect(!provider.supports(.login))
            #expect(!provider.supports(.lyrics))
            #expect(provider.homeDiscoverySlots.isEmpty)
        }
    }

    @Test func qqCredentialValidationRequiresIdentityAndMusicSession() {
        #expect(QQMusicAuth.loginValidationMessage(["uin": "1234"]) != nil)
        #expect(QQMusicAuth.loginValidationMessage(["qqmusic_key": "fixture"]) != nil)
        #expect(QQMusicAuth.loginValidationMessage(["uin": "1234", "qqmusic_key": "fixture"]) == nil)
        let parsed = QQMusicAuth.parseCookieHeader("uin=1234; qqmusic_key=fixture=a=b")
        #expect(parsed["qqmusic_key"] == "fixture=a=b")
    }
}

private final class PlatformSearchFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let qq = request.url?.host == "c.y.qq.com"
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        let body: String
        if qq {
            #expect(request.value(forHTTPHeaderField: "Referer") == "https://y.qq.com/portal/player.html")
            body = #"callback({"code":0,"data":{"song":{"list":[{"songid":77,"songmid":"qq-mid","songname":"QQ fixture","singer":[{"name":"Singer"}],"albumname":"Album","albummid":"album-mid","interval":200,"file":{"media_mid":"media-mid"}}]}}});"#
        } else {
            #expect(request.url?.host == "gateway.kugou.com")
            #expect(request.value(forHTTPHeaderField: "x-router") == "complexsearch.kugou.com")
            #expect(request.url?.path == "/v2/search/song")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(query.contains { $0.name == "signature" && $0.value?.count == 32 })
            body = #"{"status":1,"data":{"lists":[{"Hash":"00112233445566778899AABBCCDDEEFF","SongName":"Kugou fixture","SingerName":"Singer","AlbumName":"Album","Duration":200,"AlbumAudioID":1234,"AlbumID":5678}]}}"#
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

extension MusicProviderTests {
    @Test func miguAndKuwoSearchParsersRetainStreamIdentifiers() throws {
        let miguJSON = #"{"code":"000000","songResultData":{"resultList":[[{"songId":"migu-1","copyrightId":"copyright-1","songName":"Migu fixture","singerList":[{"name":"Singer"}],"album":"Album","duration":180,"audioFormats":[{"formatType":"HQ"}]}]]}}"#
        let migu = try #require(MiguSongLookup.parseSongs(Data(miguJSON.utf8)).first)
        #expect(migu.songID == "migu-1")
        #expect(migu.copyrightID == "copyright-1")
        #expect(migu.formats.map(\.token) == ["320k"])

        let kuwoJSON = #"{"abslist":[{"MUSICRID":"MUSIC_kuwo-1","SONGNAME":"Kuwo%20fixture","ARTIST":"Singer","ALBUM":"Album","DURATION":"181","ALBUMID":"album-1","N_MINFO":"bitrate:320,size:5MB"}]}"#
        let kuwo = try #require(KuwoSongLookup.parseSongs(Data(kuwoJSON.utf8)).first)
        #expect(kuwo.songID == "kuwo-1")
        #expect(kuwo.title == "Kuwo fixture")
        #expect(kuwo.formats.map(\.token) == ["320k"])
    }

    @Test func kuwoSearchParsersAcceptSingleQuotedResponses() throws {
        let songsJSON = #"{'abslist':[{'MUSICRID':'MUSIC_90','SONGNAME':'周杰伦\'s歌曲','ARTIST':'周杰伦','ALBUM':'专辑','DURATION':'180','ALBUMID':'123'}]}"#
        let song = try #require(KuwoSongLookup.parseSongs(Data(songsJSON.utf8)).first)
        #expect(song.songID == "90")
        #expect(song.title == "周杰伦's歌曲")

        let playlistsJSON = #"{'abslist':[{'playlistid':'2867496601','name':'周杰伦\'s歌单','songnum':'177','pic':'http://img.example/cover.jpg'}]}"#
        let playlist = try #require(KuwoSongLookup.parsePlaylists(Data(playlistsJSON.utf8)).first)
        #expect(playlist.kuwoPlaylistID == "2867496601")
        #expect(playlist.name == "周杰伦's歌单")
    }

    @Test func miguAndKuwoEntitySearchParsersKeepPlatformIdentifiers() throws {
        let miguAlbums = #"{"code":"000000","albumResultData":{"resultList":[[{"albumId":"album-1","name":"Migu Album","singer":"Singer","img1":"https://img.example/album.jpg","songNum":"12"}]]}}"#
        let album = try #require(MiguSongLookup.parseAlbums(Data(miguAlbums.utf8)).first)
        #expect(album.id == "album-1")
        #expect(album.artistName == "Singer")
        #expect(album.trackCount == 12)

        let miguArtists = #"{"code":"000000","singerResultData":{"resultList":[[{"singerId":"singer-1","singerName":"Singer","img1":"https://img.example/singer.jpg"}]]}}"#
        let artist = try #require(MiguSongLookup.parseArtists(Data(miguArtists.utf8)).first)
        #expect(artist.id == "singer-1")
        #expect(artist.name == "Singer")

        let miguPlaylists = #"{"code":"000000","songListResultData":{"result":[{"id":"1234","name":"Migu Mix","musicNum":"8","musicListPicUrl":"https://img.example/list.jpg"}]}}"#
        let miguPlaylist = try #require(MiguSongLookup.parsePlaylists(Data(miguPlaylists.utf8)).first)
        #expect(miguPlaylist.miguPlaylistID == "1234")
        #expect(miguPlaylist.trackCount == 8)

        let kuwoPlaylists = #"{"abslist":[{"playlistid":"5678","name":"Kuwo%20Mix","songnum":"9","pic":"https://img.example/kw.jpg"}]}"#
        let kuwoPlaylist = try #require(KuwoSongLookup.parsePlaylists(Data(kuwoPlaylists.utf8)).first)
        #expect(kuwoPlaylist.kuwoPlaylistID == "5678")
        #expect(kuwoPlaylist.name == "Kuwo Mix")

        let kuwoAlbum = #"{"musiclist":[{"musicrid":"MUSIC_90","name":"Track","artist":"Singer","album":"Kuwo Album","duration":"180","albumid":"album-kw"}]}"#
        let kuwoSong = try #require(KuwoSongLookup.parseSongs(Data(kuwoAlbum.utf8)).first)
        #expect(kuwoSong.songID == "90")
        #expect(kuwoSong.albumID == "album-kw")

        let kuwoAlbums = #"{"albumlist":[{"albumid":"album-kw","name":"Kuwo Album","artist":"Singer","hts_img":"https://img.example/cover.jpg","musiccnt":"10"}]}"#
        let kuwoAlbumResult = try #require(KuwoSongLookup.parseAlbums(Data(kuwoAlbums.utf8)).first)
        #expect(kuwoAlbumResult.id == "album-kw")
        #expect(kuwoAlbumResult.name == "Kuwo Album")
        #expect(kuwoAlbumResult.artistName == "Singer")
        #expect(kuwoAlbumResult.trackCount == 10)

        let kuwoArtists = #"{"BASEPICPATH":"http://img1.kuwo.cn/star/starheads/","abslist":[{"ARTISTID":"artist-kw","ARTIST":"Kuwo Artist","PICPATH":"240/artist.jpg"}]}"#
        let kuwoArtistResult = try #require(KuwoSongLookup.parseArtists(Data(kuwoArtists.utf8)).first)
        #expect(kuwoArtistResult.id == "artist-kw")
        #expect(kuwoArtistResult.name == "Kuwo Artist")
        #expect(kuwoArtistResult.coverURL?.absoluteString == "https://img1.kuwo.cn/star/starheads/240/artist.jpg")

        let wrappedMiguArtists = #"{"code":"000000","data":{"singerResultData":{"result":{"items":[{"artistId":"singer-2","artistName":"Wrapped Singer","picUrl":"https://img.example/singer.jpg"}]}}}}"#
        let wrappedArtist = try #require(MiguSongLookup.parseArtists(Data(wrappedMiguArtists.utf8)).first)
        #expect(wrappedArtist.id == "singer-2")
        #expect(wrappedArtist.name == "Wrapped Singer")

        let miguSearchAlbums = #"{"code":"000000","albumResultData":{"result":[{"id":"album-2","name":"Search Album","singer":"Singer","imgItems":[{"img":"https://img.example/album.jpg"}],"songCount":7}]}}"#
        let searchedAlbum = try #require(MiguSongLookup.parseAlbums(Data(miguSearchAlbums.utf8)).first)
        #expect(searchedAlbum.id == "album-2")
        #expect(searchedAlbum.trackCount == 7)

        let miguSearchArtists = #"{"code":"000000","singerResultData":{"result":[{"id":"singer-3","name":"Search Artist","singerPicUrl":[{"img":"https://img.example/artist.jpg"}]}]}}"#
        let searchedArtist = try #require(MiguSongLookup.parseArtists(Data(miguSearchArtists.utf8)).first)
        #expect(searchedArtist.id == "singer-3")
        #expect(searchedArtist.coverURL?.absoluteString == "https://img.example/artist.jpg")
    }

    @Test func customSourcePlaybackReceivesNativeMiguAndKuwoIDs() async throws {
        var miguQuery = UnblockQuery(origin: .migu, title: "Migu", artists: ["Singer"], album: "Album", durationMS: 180_000)
        miguQuery.miguID = "migu-1"
        miguQuery.miguCopyrightID = "copyright-1"
        let miguInfo = try #require(await CustomUnblockSource.musicInfo(platform: "mg", query: miguQuery))
        #expect(miguInfo["songmid"] as? String == "migu-1")
        #expect(miguInfo["copyrightId"] as? String == "copyright-1")

        var kuwoQuery = UnblockQuery(origin: .kuwo, title: "Kuwo", artists: ["Singer"], album: "Album", durationMS: 181_000)
        kuwoQuery.kuwoID = "kuwo-1"
        let kuwoInfo = try #require(await CustomUnblockSource.musicInfo(platform: "kw", query: kuwoQuery))
        #expect(kuwoInfo["songmid"] as? String == "kuwo-1")
    }

    @Test func qqSearchMapsJSONPAndMediaHandle() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PlatformSearchFixture.self]
        let songs = try await QQMusicAPI(configuration: configuration).searchSongs(keyword: "Fixture", limit: 1)
        let song = try #require(songs.first)
        #expect(song.id == 77 && song.source == .qq)
        #expect(song.qqMid == "qq-mid" && song.qqMediaMid == "media-mid")
        #expect(song.artists == "Singer" && song.duration == 200)
    }

    @Test func kugouSearchUsesSignedGatewayAndKeepsPlaybackHandles() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PlatformSearchFixture.self]
        let songs = try await KugouMusicAPI(configuration: configuration).searchSongs(keyword: "Fixture", limit: 1)
        let song = try #require(songs.first)
        #expect(song.source == .kugou)
        #expect(song.kugouHash?.lowercased() == "00112233445566778899aabbccddeeff")
        #expect(song.kugouAlbumAudioId == "1234")
    }
}
