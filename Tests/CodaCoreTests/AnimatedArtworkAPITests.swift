import Foundation
import Testing
@testable import CodaCore

private final class AnimatedArtworkCacheProtocol: URLProtocol, @unchecked Sendable {
    final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var requests = 0

        func recordRequest() {
            lock.lock()
            requests += 1
            lock.unlock()
        }

        func reset() {
            lock.lock()
            requests = 0
            lock.unlock()
        }

        func requestCount() -> Int {
            lock.lock()
            defer { lock.unlock() }
            return requests
        }
    }

    static let state = State()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.state.recordRequest()
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(
            self,
            didLoad: Data(#"{"url":"https://cdn.example/animated.m3u8"}"#.utf8)
        )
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
        #expect(result.preferredURL == result.url)
    }

    @Test func fallsBackToTallVariantWhenSquareIsMissing() throws {
        let data = Data(#"{"url_tall":"https://cdn.example/tall.m3u8"}"#.utf8)
        let result = try JSONDecoder().decode(AnimatedArtworkResult.self, from: data)

        #expect(result.url == nil)
        #expect(result.preferredURL?.absoluteString == "https://cdn.example/tall.m3u8")
    }

    @Test func rejectsSearchesWithoutArtistOrAlbum() {
        #expect(throws: URLError.self) {
            try AnimatedArtworkAPI.makeSearchURL(artist: " ", album: "专辑")
        }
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
