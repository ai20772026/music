import Foundation
import Testing
@testable import CodaCore

private final class TidalFallbackURLProtocol: URLProtocol, @unchecked Sendable {
    final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var hosts: [String] = []

        func record(_ host: String) {
            lock.lock()
            hosts.append(host)
            lock.unlock()
        }

        func reset() {
            lock.lock()
            hosts.removeAll()
            lock.unlock()
        }

        func setTidalStatusCode(_ statusCode: Int) {
            lock.lock()
            tidalStatusCode = statusCode
            lock.unlock()
        }

        func statusCode(for host: String) -> Int {
            lock.lock()
            defer { lock.unlock() }
            return host == "api.tidal.com" ? tidalStatusCode : (host == "artwork.m8tec.top" ? 404 : 200)
        }

        func requestCount() -> Int {
            lock.lock()
            defer { lock.unlock() }
            return hosts.count
        }

        private var tidalStatusCode = 200
    }

    static let state = State()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.state.record(host)
        let status = Self.state.statusCode(for: host)
        let body: Data
        if host == "itunes.apple.com" {
            body = Data(#"{"results":[]}"#.utf8)
        } else if host == "api.tidal.com" {
            body = Data(
                #"{"tracks":{"items":[{"title":"Crazy in Love","artists":[{"name":"Beyoncé"}],"album":{"title":"Dangerously in Love","videoCover":"01234567-89ab-cdef-0123-456789abcdef"}}]}}"#.utf8
            )
        } else {
            body = Data()
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("Tidal Motion Artwork Provider Tests", .serialized)
@MainActor
struct TidalMotionArtworkProviderTests {
    @Test func buildsEncodedTrackSearchURL() throws {
        let url = try TidalMotionArtworkProvider.makeSearchURL(
            artist: "Beyoncé & Jay-Z",
            title: "Crazy in Love",
            album: "Dangerously in Love"
        )
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(
            uniqueKeysWithValues: try #require(components.queryItems).map { ($0.name, $0.value ?? "") }
        )

        #expect(components.host == "api.tidal.com")
        #expect(components.path == "/v1/search")
        #expect(query["query"] == "Dangerously in Love Beyoncé & Jay-Z Crazy in Love")
        #expect(query["types"] == "TRACKS")
    }

    @Test func resolvesOnlyTheRequestedTrackAndArtist() throws {
        let response = Data(
            #"{"tracks":{"items":[{"title":"Crazy in Love","artists":[{"name":"Other Artist"}],"album":{"title":"Dangerously in Love","videoCover":"a-b-c-d-e"}},{"title":"Crazy in Love","artists":[{"name":"Beyoncé"},{"name":"Jay-Z"}],"album":{"title":"Dangerously in Love","videoCover":"01234567-89ab-cdef-0123-456789abcdef"}}]}}"#.utf8
        )

        let result = TidalMotionArtworkProvider.result(
            from: response,
            artist: "Beyonce feat. Jay-Z",
            title: "Crazy in Love",
            album: "Dangerously in Love"
        )

        #expect(result?.preferredURL?.absoluteString ==
            "https://resources.tidal.com/videos/01234567/89ab/cdef/0123/456789abcdef/1280x1280.mp4")
    }

    @Test func resolvesTrackWhenAlbumMetadataIsUnavailable() throws {
        let response = Data(
            #"{"tracks":{"items":[{"title":"Crazy in Love","artists":[{"name":"Beyoncé"}],"album":{"title":"Dangerously in Love","videoCover":"01234567-89ab-cdef-0123-456789abcdef"}}]}}"#.utf8
        )

        #expect(TidalMotionArtworkProvider.result(
            from: response,
            artist: "Beyoncé",
            title: "Crazy in Love",
            album: nil
        )?.preferredURL?.host == "resources.tidal.com")
    }

    @Test func rejectsMismatchedAlbumAndMalformedCoverID() {
        let wrongAlbum = Data(
            #"{"tracks":{"items":[{"title":"Crazy in Love","artists":[{"name":"Beyoncé"}],"album":{"title":"Other Album","videoCover":"a-b-c-d-e"}}]}}"#.utf8
        )
        let malformedID = Data(
            #"{"tracks":{"items":[{"title":"Crazy in Love","artists":[{"name":"Beyoncé"}],"album":{"title":"Dangerously in Love","videoCover":"../../evil"}}]}}"#.utf8
        )
        let incompleteAlbum = Data(
            #"{"tracks":{"items":[{"title":"Crazy in Love","artists":[{"name":"Beyoncé"}],"album":{"videoCover":"01234567-89ab-cdef-0123-456789abcdef"}}]}}"#.utf8
        )

        for response in [wrongAlbum, malformedID, incompleteAlbum] {
            #expect(TidalMotionArtworkProvider.result(
                from: response,
                artist: "Beyoncé",
                title: "Crazy in Love",
                album: "Dangerously in Love"
            ) == nil)
        }
    }

    @Test func rejectsIncompleteSearches() {
        #expect(throws: URLError.self) {
            try TidalMotionArtworkProvider.makeSearchURL(artist: " ", title: "Track", album: nil)
        }
        #expect(throws: URLError.self) {
            try TidalMotionArtworkProvider.makeSearchURL(artist: "Artist", title: " ", album: nil)
        }
    }

    @Test func fallsBackToTidalAfterAppleMissAndCachesTheResolvedClip() async throws {
        let suite = "tidal-motion-fallback-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        TidalFallbackURLProtocol.state.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TidalFallbackURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let api = AnimatedArtworkAPI(session: session, defaults: defaults)

        let result = try await api.searchMotionArtwork(
            artist: "Beyoncé",
            title: "Crazy in Love",
            album: "Dangerously in Love"
        )
        let cached = try await api.searchMotionArtwork(
            artist: "Beyoncé",
            title: "Crazy in Love",
            album: "Dangerously in Love"
        )

        #expect(result?.preferredURL?.host == "resources.tidal.com")
        #expect(cached == result)
        #expect(TidalFallbackURLProtocol.state.requestCount() == 3)
    }

    @Test func retriesAfterAllProvidersFail() async throws {
        let suite = "tidal-motion-error-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        TidalFallbackURLProtocol.state.reset()
        TidalFallbackURLProtocol.state.setTidalStatusCode(500)
        defer { TidalFallbackURLProtocol.state.setTidalStatusCode(200) }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TidalFallbackURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let api = AnimatedArtworkAPI(session: session, defaults: defaults)

        for _ in 0..<2 {
            #expect(try await api.searchMotionArtwork(
                artist: "Beyoncé",
                title: "Crazy in Love",
                album: "Dangerously in Love"
            ) == nil)
        }

        #expect(TidalFallbackURLProtocol.state.requestCount() == 4)
    }
}
