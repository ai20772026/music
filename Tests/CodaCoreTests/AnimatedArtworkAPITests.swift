import Foundation
import Testing
@testable import CodaCore

@Suite("Animated Artwork API Tests")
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
}
