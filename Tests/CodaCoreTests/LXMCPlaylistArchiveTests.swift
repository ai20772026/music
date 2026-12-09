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
        #expect(references.first?.meta.albumName == "Fixture Album")
        #expect(references.first?.durationMS == 123_000)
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

    @Test func preservesCompleteUnmatchedTrackMetadataAsLocalOnly() throws {
        let data = Data(
            #"{"type":"playlist","data":{"name":"Import","list":[{"name":"Unmatched Song","singer":"Artist A / Artist B","source":"kw","id":"kw-123","interval":"03:21","meta":{"albumName":"Album A","picUrl":"https://example.com/cover.jpg"}}]}}"#.utf8
        )
        let reference = try LXMCPlaylistArchive.decode(data)[0]
        let track = try #require(reference.localFavoriteTrack)

        #expect(track.isLocalOnly)
        #expect(track.name == "Unmatched Song")
        #expect(track.artistNames == "Artist A / Artist B")
        #expect(track.album.name == "Album A")
        #expect(track.album.picUrl == "https://example.com/cover.jpg")
        #expect(track.durationMS == 201_000)
        #expect(track.identityKey == reference.localFavoriteTrack?.identityKey)
    }

    @Test func keepsRecognizedProviderIDsAndSkipsIncompleteRows() throws {
        let sourceBacked = LXMCTrackReference(
            name: "Netease Song",
            singer: "Artist",
            id: "12345",
            source: "wy",
            meta: LXMCTrackMetadata(songID: "12345")
        )
        let incomplete = LXMCTrackReference(name: "Title only", singer: "")

        let track = try #require(sourceBacked.localFavoriteTrack)
        #expect(!track.isLocalOnly)
        #expect(track.platformSong?.source == .netease)
        #expect(track.id == 12345)
        #expect(incomplete.localFavoriteTrack == nil)
    }

    @Test func preservesQQIdentifiersForDirectPlayback() throws {
        let reference = LXMCTrackReference(
            name: "QQ Song",
            singer: "Artist",
            id: "77",
            source: "tx",
            meta: LXMCTrackMetadata(strMediaMid: "song-mid")
        )

        let track = try #require(reference.localFavoriteTrack)

        #expect(!track.isLocalOnly)
        #expect(track.platformSong?.source == .qq)
        #expect(track.platformSong?.qqMid == "song-mid")
    }

    @Test func preservesMiguAndKuwoReferencesForDirectPlayback() throws {
        let migu = LXMCTrackReference(
            name: "Migu Song",
            singer: "Artist",
            id: "migu-song",
            source: "mg",
            meta: LXMCTrackMetadata(songID: "migu-song", copyrightID: "copyright-1")
        )
        let kuwo = LXMCTrackReference(
            name: "Kuwo Song",
            singer: "Artist",
            id: "kuwo-song",
            source: "kw",
            meta: LXMCTrackMetadata(songID: "kuwo-song")
        )

        let miguTrack = try #require(migu.localFavoriteTrack)
        let kuwoTrack = try #require(kuwo.localFavoriteTrack)

        #expect(miguTrack.platformSong?.source == .migu)
        #expect(miguTrack.platformSong?.migu?.copyrightID == "copyright-1")
        #expect(kuwoTrack.platformSong?.source == .kuwo)
        #expect(kuwoTrack.platformSong?.kuwo?.songID == "kuwo-song")
    }
}

@Suite("LXMC local favorites import")
@MainActor
struct LXMCFavoritesImportTests {
    @Test func importsAllCompleteRowsAndReportsIncompleteRows() throws {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("coda-lxmc-import-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: storageURL) }
        let store = LocalFavoritesStore(storageURL: storageURL)
        let references = [
            LXMCTrackReference(name: "Unmatched", singer: "Artist", source: "kw"),
            LXMCTrackReference(name: "Recognized", singer: "Artist", id: "100", source: "wy"),
            LXMCTrackReference(name: "Incomplete", singer: ""),
        ]

        let summary = try LXMCPlaylistImporter.addToLocalFavorites(references, store: store) { _, _ in }

        #expect(summary.imported == 2)
        #expect(summary.localOnly == 1)
        #expect(summary.skippedIncomplete == 1)
        #expect(store.tracks.count == 2)
        #expect(store.tracks.contains(where: \.isLocalOnly))
        #expect(store.tracks.contains(where: { $0.id == 100 }))
    }
}
