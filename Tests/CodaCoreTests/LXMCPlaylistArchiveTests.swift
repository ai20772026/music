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

    @Test func ignoresLuoXueProviderIDsAndSkipsIncompleteRows() throws {
        let sourceBacked = LXMCTrackReference(
            name: "Netease Song",
            singer: "Artist",
            id: "12345",
            source: "wy",
            meta: LXMCTrackMetadata(songID: "12345")
        )
        let incomplete = LXMCTrackReference(name: "Title only", singer: "")

        let track = try #require(sourceBacked.localFavoriteTrack)
        #expect(track.isLocalOnly)
        #expect(track.platformSong == nil)
        #expect(incomplete.localFavoriteTrack == nil)
    }

    @Test func ignoresQQIdentifiersUntilTheTrackIsMatched() throws {
        let reference = LXMCTrackReference(
            name: "QQ Song",
            singer: "Artist",
            id: "77",
            source: "tx",
            meta: LXMCTrackMetadata(strMediaMid: "song-mid")
        )

        let track = try #require(reference.localFavoriteTrack)

        #expect(track.isLocalOnly)
        #expect(track.platformSong == nil)
    }
}

@Suite("LXMC local favorites import")
@MainActor
struct LXMCFavoritesImportTests {
    @Test func importsAllCompleteRowsAndReportsIncompleteRows() async throws {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("coda-lxmc-import-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: storageURL) }
        let store = LocalFavoritesStore(storageURL: storageURL)
        let references = [
            LXMCTrackReference(name: "Unmatched", singer: "Artist", source: "kw"),
            LXMCTrackReference(name: "Recognized", singer: "Artist", id: "100", source: "wy"),
            LXMCTrackReference(name: "Incomplete", singer: ""),
        ]

        let summary = try await LXMCPlaylistImporter.addToLocalFavorites(
            references, store: store, providers: []
        ) { _, _ in }

        #expect(summary.imported == 2)
        #expect(summary.localOnly == 2)
        #expect(summary.skippedIncomplete == 1)
        #expect(store.tracks.count == 2)
        #expect(store.tracks.contains(where: \.isLocalOnly))
        #expect(summary.failedProviders.isEmpty)
    }

    @Test func matchesByTitleAndArtistInsteadOfLuoXueSource() async throws {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("coda-lxmc-match-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: storageURL) }
        let store = LocalFavoritesStore(storageURL: storageURL)
        let candidateSong = ProviderSong(
            id: 21,
            name: "Matched Song",
            artists: "Artist A",
            album: "Album",
            coverURL: nil,
            duration: 180,
            source: .qq,
            qqMid: "qq-song-mid"
        )
        let candidate = Track(
            id: 21,
            song: candidateSong,
            artists: [ArtistRef(id: 1, name: "Artist A")],
            album: AlbumRef(id: 2, name: "Album", picUrl: nil)
        )
        let reference = LXMCTrackReference(name: "Matched Song", singer: "Artist A", id: "123", source: "wy")

        let summary = try await LXMCPlaylistImporter.addToLocalFavorites(
            [reference],
            store: store,
            providers: [.qq, .netease],
            search: { provider, _, _, _, _ in
                .init(songs: provider == .qq ? [candidate] : [], albums: nil, artists: nil, playlists: nil,
                      songCount: nil, albumCount: nil, artistCount: nil, playlistCount: nil)
            }
        ) { _, _ in }

        store.reload()
        let imported = try #require(store.tracks.first)
        #expect(summary.localOnly == 0)
        #expect(imported.platformSong?.source == .qq)
        #expect(imported.localID != nil)
        #expect(imported.localSourceMatches?.map(\.source) == [.qq])
    }

    @Test func fixedSourcePolicySurvivesReloadForImportedTracks() throws {
        let suiteName = "coda-lxmc-source-policy-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let key = "test.track.source.fixedPolicies"
        let neteaseSong = ProviderSong(
            id: 31, name: "Song", artists: "Artist", album: "Album",
            coverURL: nil, duration: 180, source: .netease
        )
        let qqSong = ProviderSong(
            id: 32, name: "Song", artists: "Artist", album: "Album",
            coverURL: nil, duration: 180, source: .qq, qqMid: "qq-mid"
        )
        let localID = "song:artist:album"
        let imported = Track(
            id: 31,
            song: neteaseSong,
            artists: [ArtistRef(id: 1, name: "Artist")],
            album: AlbumRef(id: 2, name: "Album", picUrl: nil),
            localID: localID,
            localSourceMatches: [neteaseSong, qqSong]
        )
        let selected = Track(
            id: 32,
            song: qqSong,
            artists: imported.artists,
            album: imported.album,
            localID: localID,
            localSourceMatches: [neteaseSong, qqSong]
        )

        try TrackSourcePolicyStore(defaults: defaults, storageKey: key)
            .setFixed(.qq, for: imported, to: selected)
        let reloaded = TrackSourcePolicyStore(defaults: defaults, storageKey: key)

        #expect(reloaded.fixedProvider(for: imported) == .qq)
        #expect(reloaded.preferredTrack(for: imported)?.platformSong?.source == .qq)
        #expect(reloaded.preferredTrack(for: imported)?.identityKey == imported.identityKey)
        #expect(reloaded.preferredTrack(for: imported)?.localSourceMatches?.count == 2)
    }
}
