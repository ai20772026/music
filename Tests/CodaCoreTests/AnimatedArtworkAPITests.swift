import Foundation
import Testing
@testable import CodaCore

private final class AnimatedArtworkCacheProtocol: URLProtocol, @unchecked Sendable {
    final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var requests = 0
        private var urls: [URL] = []

        func recordRequest(_ url: URL?) {
            lock.lock()
            requests += 1
            if let url {
                urls.append(url)
            }
            lock.unlock()
        }

        func reset() {
            lock.lock()
            requests = 0
            urls.removeAll()
            lock.unlock()
        }

        func requestCount() -> Int {
            lock.lock()
            defer { lock.unlock() }
            return requests
        }

        func requestedURLs() -> [URL] {
            lock.lock()
            defer { lock.unlock() }
            return urls
        }
    }

    static let state = State()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.state.recordRequest(request.url)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        let responseData: Data
        if request.url?.host == "itunes.apple.com" {
            responseData = Data(
                #"{"resultCount":3,"results":[{"artistName":"其他歌手","trackName":"歌曲","collectionName":"专辑","collectionViewUrl":"https://music.apple.com/us/album/wrong-artist/111"},{"artistName":"歌手","trackName":"其他歌曲","collectionName":"专辑","collectionViewUrl":"https://music.apple.com/us/album/wrong-title/222"},{"artistName":"歌手","trackName":"歌曲","collectionName":"专辑","collectionViewUrl":"https://music.apple.com/us/album/album/12345","trackViewUrl":"https://music.apple.com/us/album/album/12345?i=67890"}]}"#.utf8
            )
        } else {
            responseData = Data(#"{"url":"https://cdn.example/animated.m3u8"}"#.utf8)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: responseData)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("Animated Artwork API Tests", .serialized)
@MainActor
struct AnimatedArtworkAPITests {
    @Test func searchURLContainsEncodedMetadata() throws {
        let url = try AnimatedArtworkAPI.makeSearchURL(
            artist: "歌手 & 合作",
            album: "专辑 名",
            title: "歌曲?"
        )
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(
            uniqueKeysWithValues: try #require(components.queryItems).map { ($0.name, $0.value ?? "") }
        )

        #expect(components.path == "/api/v1/artwork/search")
        #expect(query["artist"] == "歌手 & 合作")
        #expect(query["album"] == "专辑 名")
        #expect(query["title"] == "歌曲?")
    }

    @Test func decodesSquareAndTallArtworkVariants() throws {
        let data = Data(#"{"url":"https://cdn.example/square.m3u8","url_tall":"https://cdn.example/tall.m3u8"}"#.utf8)
        let result = try JSONDecoder().decode(AnimatedArtworkResult.self, from: data)

        #expect(result.url?.absoluteString == "https://cdn.example/square.m3u8")
        #expect(result.urlTall?.absoluteString == "https://cdn.example/tall.m3u8")
        #expect(result.squareURL == result.url)
        #expect(result.tallURL == result.urlTall)
        #expect(result.preferredURL == result.urlTall)
    }

    @Test func fallsBackToTallVariantWhenSquareIsMissing() throws {
        let data = Data(#"{"url_tall":"https://cdn.example/tall.m3u8"}"#.utf8)
        let result = try JSONDecoder().decode(AnimatedArtworkResult.self, from: data)

        #expect(result.url == nil)
        #expect(result.preferredURL?.absoluteString == "https://cdn.example/tall.m3u8")
    }

    @Test func usesDefaultArtworkWhenTallVariantIsMissing() throws {
        let data = Data(#"{"url":"https://cdn.example/default.m3u8"}"#.utf8)
        let result = try JSONDecoder().decode(AnimatedArtworkResult.self, from: data)

        #expect(result.urlTall == nil)
        #expect(result.preferredURL?.absoluteString == "https://cdn.example/default.m3u8")
    }

    @Test func prefersHighestPortraitHLSVariantWithinTallArtworkResolution() throws {
        let manifest = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1080x1440
        1080/playlist.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=2048x2732
        2048/playlist.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=9000000,RESOLUTION=2560x1440
        2560/playlist.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=7000000,RESOLUTION=2160x2880
        2160/playlist.m3u8
        """
        let baseURL = try #require(URL(string: "https://cdn.example/tall/master.m3u8"))

        let variant = AnimatedArtworkAPI.preferredPortraitVariantURL(in: manifest, baseURL: baseURL)

        #expect(variant?.absoluteString == "https://cdn.example/tall/2048/playlist.m3u8")
    }

    @Test func leavesMediaPlaylistUnchangedWhenItHasNoVariants() throws {
        let manifest = """
        #EXTM3U
        #EXTINF:5.0,
        segment.ts
        #EXT-X-ENDLIST
        """
        let baseURL = try #require(URL(string: "https://cdn.example/tall/media.m3u8"))

        #expect(AnimatedArtworkAPI.preferredPortraitVariantURL(in: manifest, baseURL: baseURL) == nil)
    }

    @Test func rejectsSearchesWithoutArtistOrAlbum() {
        #expect(throws: URLError.self) {
            try AnimatedArtworkAPI.makeSearchURL(artist: " ", album: "专辑")
        }
    }

    @Test func buildsAppleSongSearchURLFromTitleAndArtist() throws {
        let url = try AnimatedArtworkAPI.makeSongSearchURL(artist: "歌手", title: "歌曲")
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(
            uniqueKeysWithValues: try #require(components.queryItems).map { ($0.name, $0.value ?? "") }
        )

        #expect(components.host == "itunes.apple.com")
        #expect(components.path == "/search")
        #expect(query["term"] == "歌曲 歌手")
        #expect(query["entity"] == "song")
    }

    @Test func includesAlbumAlongsideTitleAndArtistInAppleSearch() throws {
        let url = try AnimatedArtworkAPI.makeSongSearchURL(artist: "歌手", title: "歌曲", album: "专辑")
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(
            uniqueKeysWithValues: try #require(components.queryItems).map { ($0.name, $0.value ?? "") }
        )

        #expect(query["term"] == "歌曲 专辑 歌手")
    }

    @Test func resolvesAppleMusicURLThenFetchesArtworkAndCachesResult() async throws {
        let suite = "animated-artwork-song-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        AnimatedArtworkCacheProtocol.state.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnimatedArtworkCacheProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let api = AnimatedArtworkAPI(session: session, defaults: defaults)

        let result = try await api.searchBySong(artist: "歌手", title: "歌曲", album: "专辑")
        let cachedResult = try await api.searchBySong(artist: "歌手", title: "歌曲", album: "专辑")
        let urls = AnimatedArtworkCacheProtocol.state.requestedURLs()
        let appleSearchURL = try #require(urls.first)
        let artworkURL = try #require(urls.dropFirst().first)
        let artworkComponents = try #require(URLComponents(url: artworkURL, resolvingAgainstBaseURL: false))
        let artworkQuery = try #require(artworkComponents.queryItems?.first(where: { $0.name == "url" })?.value)

        #expect(result?.preferredURL?.absoluteString == "https://cdn.example/animated.m3u8")
        #expect(cachedResult == result)
        #expect(AnimatedArtworkCacheProtocol.state.requestCount() == 2)
        #expect(appleSearchURL.host == "itunes.apple.com")
        let appleComponents = try #require(URLComponents(url: appleSearchURL, resolvingAgainstBaseURL: false))
        let appleQuery = try #require(appleComponents.queryItems?.first(where: { $0.name == "term" })?.value)
        #expect(appleQuery == "歌曲 专辑 歌手")
        #expect(artworkURL.path == "/api/v1/artwork/url")
        #expect(artworkQuery == "https://music.apple.com/us/album/album/12345?i=67890")
    }

    @Test func fallsBackToDirectArtworkSearchWhenAppleHasNoSongMatch() async throws {
        let suite = "animated-artwork-fallback-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        AnimatedArtworkCacheProtocol.state.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnimatedArtworkCacheProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let api = AnimatedArtworkAPI(session: session, defaults: defaults)

        let result = try await api.searchMotionArtwork(artist: "Missing Artist", title: "Missing Track", album: "Missing Album")
        let urls = AnimatedArtworkCacheProtocol.state.requestedURLs()
        let fallbackURL = try #require(urls.dropFirst().first)
        let components = try #require(URLComponents(url: fallbackURL, resolvingAgainstBaseURL: false))
        let query = Dictionary(
            uniqueKeysWithValues: try #require(components.queryItems).map { ($0.name, $0.value ?? "") }
        )

        #expect(result?.preferredURL?.absoluteString == "https://cdn.example/animated.m3u8")
        #expect(fallbackURL.host == "artwork.m8tec.top")
        #expect(query["artist"] == "Missing Artist")
        #expect(query["album"] == "Missing Album")
        #expect(query["title"] == "Missing Track")
    }

    @Test func skipsArtworkLookupWhenAppleSearchHasNoMatchingSong() async throws {
        let suite = "animated-artwork-song-miss-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        AnimatedArtworkCacheProtocol.state.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnimatedArtworkCacheProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let api = AnimatedArtworkAPI(session: session, defaults: defaults)

        let result = try await api.searchBySong(artist: "Missing Artist", title: "Missing Track")
        let cachedResult = try await api.searchBySong(artist: "Missing Artist", title: "Missing Track")

        #expect(result == nil)
        #expect(cachedResult == nil)
        #expect(AnimatedArtworkCacheProtocol.state.requestCount() == 1)
    }

    @Test func restoresSuccessfulSearchAfterRestart() async throws {
        let suite = "animated-artwork-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        AnimatedArtworkCacheProtocol.state.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnimatedArtworkCacheProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let result = try await AnimatedArtworkAPI(session: session, defaults: defaults)
            .search(artist: "歌手", album: "专辑", title: "歌曲")
        let restartedResult = try await AnimatedArtworkAPI(session: session, defaults: defaults)
            .search(artist: "歌手", album: "专辑", title: "歌曲")

        #expect(result?.preferredURL?.absoluteString == "https://cdn.example/animated.m3u8")
        #expect(restartedResult == result)
        #expect(AnimatedArtworkCacheProtocol.state.requestCount() == 1)
    }

    @Test func forceRefreshBypassesCachedArtwork() async throws {
        let suite = "animated-artwork-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        AnimatedArtworkCacheProtocol.state.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnimatedArtworkCacheProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let api = AnimatedArtworkAPI(session: session, defaults: defaults)

        let cached = try await api.search(artist: "歌手", album: "专辑", title: "歌曲")
        let refreshed = try await api.search(
            artist: "歌手", album: "专辑", title: "歌曲", forceRefresh: true
        )

        #expect(refreshed == cached)
        #expect(AnimatedArtworkCacheProtocol.state.requestCount() == 2)
    }
}
