import Foundation
import Testing
@testable import CodaCore

@Suite("LXMC playlist archive")
struct LXMCPlaylistArchiveTests {
    @Test func exportsGzipLXMCAndReadsItsSongReferences() throws {
        let song = ProviderSong(
            id: 77,
            name: "Fixture Song",
            artists: "Fixture Artist",
            album: "Fixture Album",
            coverURL: URL(string: "https://example.com/cover.jpg"),
            duration: 123,
            source: .qq,
            qqMid: "fixture-mid",
            qqAlbumMID: "fixture-album",
            fee: 0
        )
        let track = Track(
            id: -77,
            song: song,
            artists: [ArtistRef(id: 1, name: "Fixture Artist")],
            album: AlbumRef(id: 2, name: "Fixture Album", picUrl: nil)
        )

        let archive = try LXMCPlaylistArchive.encode(playlistID: 10, name: "Fixture", tracks: [track])
        #expect(archive.prefix(2).elementsEqual([0x1f, 0x8b]))
        #expect(try LXMCPlaylistArchive.decodeContents(archive).name == "Fixture")
        #expect(try LXMCPlaylistArchive.decode(archive) == [
            LXMCTrackReference(name: "Fixture Song", singer: "Fixture Artist"),
        ])
    }

    @Test func readsFullAndLegacyPlaylistJSON() throws {
        let full = Data(#"{"type":"playList_v2","data":[{"name":"one","list":[{"name":"Song A","singer":"Artist A"}]},{"name":"two","list":[{"name":"Song B","singer":"Artist B"}]}]}"#.utf8)
        let legacyPart = Data(#"{"type":"playListPart","data":{"name":"legacy","list":[{"name":"Old Song","singer":"Old Artist"}]}}"#.utf8)

        #expect(try LXMCPlaylistArchive.decode(full).map(\.name) == ["Song A", "Song B"])
        #expect(try LXMCPlaylistArchive.decodeContents(full).name == "one")
        #expect(try LXMCPlaylistArchive.decode(legacyPart) == [
            LXMCTrackReference(name: "Old Song", singer: "Old Artist"),
        ])
    }

    @Test func rejectsUnknownAndMalformedArchives() throws {
        let unsupported = Data(#"{"type":"settings_v2","data":{}}"#.utf8)
        #expect(throws: LXMCPlaylistArchiveError.self) {
            try LXMCPlaylistArchive.decode(unsupported)
        }
        #expect(throws: LXMCPlaylistArchiveError.self) {
            try LXMCPlaylistArchive.decode(Data([0x1f, 0x8b, 0x00]))
        }
    }

    @Test func matchesByTitleAndArtistWithoutAcceptingDifferentArtists() {
        let song = ProviderSong(id: 1, name: "Fixture Song", artists: "Fixture Artist", album: "", coverURL: nil,
                                duration: 0, source: .netease)
        let track = Track(id: 1, song: song,
                          artists: [ArtistRef(id: 1, name: "Fixture Artist")],
                          album: AlbumRef(id: 0, name: "", picUrl: nil))
        #expect(LXMCTrackReference(name: "fixture-song", singer: "Fixture Artist").matches(track))
        #expect(!LXMCTrackReference(name: "Fixture Song", singer: "Other Artist").matches(track))
    }
}
