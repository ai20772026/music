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
        let references = try LXMCPlaylistArchive.decode(archive)
        #expect(archive.prefix(2).elementsEqual([0x1f, 0x8b]))
        #expect(try LXMCPlaylistArchive.decodeContents(archive).name == "Fixture")
        #expect(references.map(\.name) == ["Fixture Song"])
        #expect(references.first?.singer == "Fixture Artist")
        #expect(references.first?.id == "77")
        #expect(references.first?.source == "tx")
        #expect(references.first?.meta.id == "77")
        #expect(references.first?.meta.songID == "77")
        #expect(references.first?.meta.strMediaMid == "fixture-mid")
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

    @Test func parsesLXMCIdentifiersAndUsesOnlyNeteaseIDsDirectly() throws {
        let data = Data(
            #"{"type":"playListPart_v2","data":{"name":"IDs","list":[{"id":"12345","source":"wy","name":"Song","singer":"Artist","meta":{"id":12345,"songId":12345,"picUrl":"https://example.com/cover.jpg"}},{"id":"local:abc123","source":"local","name":"abc123","singer":"未知歌手","meta":{"hash":"abc123"}},{"id":"kugou-hash","source":"kg","name":"Song","singer":"Artist","meta":{"hash":"kugou-hash"}}]}}"#.utf8
        )
        let references = try LXMCPlaylistArchive.decode(data)

        #expect(references[0].id == "12345")
        #expect(references[0].source == "wy")
        #expect(references[0].meta.id == "12345")
        #expect(references[0].meta.songID == "12345")
        #expect(references[0].meta.picURL == "https://example.com/cover.jpg")
        #expect(LXMCPlaylistArchive.neteaseTrackID(for: references[0]) == 12345)
        #expect(references[1].meta.hash == "abc123")
        #expect(LXMCPlaylistArchive.neteaseTrackID(for: references[1]) == nil)
        #expect(LXMCPlaylistArchive.isLocalTrack(references[1]))
        #expect(LXMCPlaylistArchive.neteaseTrackID(for: references[2]) == nil)
        #expect(!LXMCPlaylistArchive.isLocalTrack(references[2]))
    }

    @Test func readsLuoXuePlaylistTypeWithMixedLocalAndProviderTracks() throws {
        let data = Data(
            #"{"type":"playlist","data":{"id":"playlist-id","name":"DJ","list":[{"singer":"未知歌手","id":"local:abc123","meta":{"id":"local:abc123","hash":"local:abc123","songId":"local:abc123","strMediaMid":"local:abc123"},"source":"local","name":"abc123"},{"singer":"Dr.Phonk","id":"464525381","meta":{"id":"464525381","songId":"464525381","picUrl":"https://example.com/cover.jpg"},"source":"kw","name":"瞌睡 (DJ版)"},{"singer":"Artist","id":"2737538354","meta":{"id":"2737538354","songId":"2737538354"},"source":"wy","name":"Song"}]}}"#.utf8
        )
        let contents = try LXMCPlaylistArchive.decodeContents(data)

        #expect(contents.name == "DJ")
        #expect(contents.tracks.count == 3)
        #expect(LXMCPlaylistArchive.isLocalTrack(contents.tracks[0]))
        #expect(contents.tracks[1].source == "kw")
        #expect(contents.tracks[1].meta.picURL == "https://example.com/cover.jpg")
        #expect(LXMCPlaylistArchive.neteaseTrackID(for: contents.tracks[2]) == 2737538354)
    }
}
