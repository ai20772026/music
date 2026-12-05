import Testing
@testable import CodaCore

@MainActor @Suite struct NowPlayingLyricsTests {
    @Test func currentLyricReplacesTheArtistInSystemMediaText() {
        #expect(NowPlayingManager.mediaArtistText(artist: "Artist", lyric: "Current line") == "Current line")
    }

    @Test func missingOrBlankLyricFallsBackToTheArtist() {
        #expect(NowPlayingManager.mediaArtistText(artist: "Artist", lyric: nil) == "Artist")
        #expect(NowPlayingManager.mediaArtistText(artist: "Artist", lyric: " \n ") == "Artist")
    }
}
