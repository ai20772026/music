import Foundation
import Testing
@testable import CodaCore

@Suite("Download source picker", .timeLimit(.minutes(1)))
@MainActor
struct DownloadSourceSearchTests {
    private static func script(_ name: String, tokens: [String], address: String?) -> String {
        let answer = address.map { "resolve('\($0)?q=' + info.type)" } ?? "reject(new Error('\(name) 没有这首歌'))"
        let list = tokens.map { "'\($0)'" }.joined(separator: ", ")
        return """
        /** @name \(name) */
        const { EVENT_NAMES, on, send } = globalThis.lx
        on(EVENT_NAMES.request, ({ info }) => new Promise((resolve, reject) => setTimeout(() => \(answer), 5)))
        send(EVENT_NAMES.inited, { sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: [\(list)] } } })
        """
    }

    @Test func listsEveryTierOfEverySourceWithWhatItServes() async throws {
        let fixture = try OfflineAudioFixture()
        let server = try await AudioFixtureServer(fixture: fixture)
        defer { server.stop() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("picker-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = CustomSourceStore(fileURL: file)
        try await store.importScript(Data(Self.script("甲", tokens: ["128k", "flac"], address: server.url.absoluteString).utf8),
                                     fileName: "a.js")
        try await store.importScript(Data(Self.script("乙", tokens: [], address: nil).utf8), fileName: "b.js")
        let track = try JSONDecoder().decode(Track.self, from: Data(#"{"id":7,"name":"歌","dt":3000,"ar":[{"id":1,"name":"人"}]}"#.utf8))
        let search = DownloadSourceSearch(track: track, store: store)
        search.start()
        for _ in 0..<1000 where search.isSearching { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!search.isSearching)
        let first = try #require(search.sources.first { $0.name == "甲" })
        #expect(first.platforms.map(\.code) == ["wy"])
        let rows = try #require(first.platforms.first).rows
        #expect(rows.map(\.pin.token) == ["flac", "128k"])
        for row in rows {
            guard case .found(let found)? = row.result else { Issue.record("expected a result for \(row.pin.token)"); continue }
            #expect(found.format == .mp3 && found.byteCount == Int64(fixture.data.count))
        }
        #expect(search.bestPin?.sourceName == "甲")
        let second = try #require(search.sources.first { $0.name == "乙" })
        // A script that lists no tiers is asked for all four.
        #expect(second.platforms.first?.rows.map(\.pin.token) == ["flac24bit", "flac", "320k", "128k"])
        #expect(second.platforms.first?.rows.allSatisfy {
            if case .failed(let reason)? = $0.result { return reason.contains("没有这首歌") }
            return false
        } == true)
    }

    @Test func autoPreferenceAsksOnlyUntilEachPlatformAnswers() async throws {
        let fixture = try OfflineAudioFixture()
        let server = try await AudioFixtureServer(fixture: fixture)
        defer { server.stop() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("picker-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = CustomSourceStore(fileURL: file)
        try await store.importScript(Data(Self.script("甲", tokens: ["128k", "320k", "flac"], address: server.url.absoluteString).utf8),
                                     fileName: "a.js")
        let track = try JSONDecoder().decode(Track.self, from: Data(#"{"id":7,"name":"歌","dt":3000,"ar":[{"id":1,"name":"人"}]}"#.utf8))
        let search = DownloadSourceSearch(track: track, store: store, firstFoundOnly: true)
        await search.run()
        let rows = try #require(search.sources.first?.platforms.first?.rows)
        #expect(rows.map(\.pin.token) == ["flac", "320k", "128k"])
        guard case .found? = rows[0].result else { Issue.record("the highest tier should be checked"); return }
        #expect(rows.dropFirst().allSatisfy { if case .failed? = $0.result { return true }; return false })
        #expect(server.ranges.count <= 2)
        #expect(search.best?.pin.token == "flac")
    }

    @Test func officialStreamsRankAgainstCustomOnesByTier() {
        #expect(AutoSourcePreference.officialRank(served: "exhigh", trial: false) == DownloadSourceSearch.rank(.higher))
        #expect(AutoSourcePreference.officialRank(served: "lossless", trial: true) == -1)
        #expect(AutoSourcePreference.officialRank(served: nil, trial: false) == -1)
        #expect(DownloadSourceSearch.rank(.hires) > DownloadSourceSearch.rank(.lossless))
    }

    @Test func matchesTiersAndPlatformsTheWayTheScriptDeclaresThem() {
        #expect(DownloadSourceSearch.tokens(declared: ["320k", "128k", "flac24bit"]) == ["flac24bit", "320k", "128k"])
        #expect(CustomSourcePin.quality(token: "128k") == .standard)
        #expect(CustomSourcePin.quality(token: "flac24bit") == .hires)
        #expect(CustomUnblockSource.token(for: .hires, declared: []) == "flac24bit")
        #expect(CustomUnblockSource.token(for: .hires, declared: ["128k", "320k", "flac", "master"]) == "master")
        #expect(CustomUnblockSource.tokens(for: .hires, declared: ["128k", "320k", "flac", "master"]) == ["master", "flac", "320k", "128k"])
        var query = UnblockQuery(origin: .qq, title: "歌", artists: [], album: "", durationMS: 1000, neteaseID: 1)
        #expect(DownloadSourceSearch.platforms(for: query, declared: ["wy": [], "tx": [], "kw": []]) == ["tx", "wy", "kw"])
        #expect(DownloadSourceSearch.platforms(for: query, declared: ["wy": [], "tx": [], "kw": [], "mg": []]) == ["tx", "wy", "kw", "mg"])
        query.kuwoID = "9"
        #expect(DownloadSourceSearch.platforms(for: query, declared: ["wy": [], "tx": [], "kw": []]) == ["tx", "wy", "kw"])
    }

    @Test func miguAndKuwoUseTheRequestedSourceNames() {
        #expect(CustomSourcePin.platformName("mg") == "迷谷")
        #expect(CustomSourcePin.platformName("kw") == "扣我")
    }

    @Test func miguSearchResultsAreMatchedAndExposeAudioTiers() throws {
        let query = UnblockQuery(origin: .netease, title: "歌曲", artists: ["歌手"],
                                 album: "专辑", durationMS: 180_000, neteaseID: 1)
        let data = Data(#"{"code":"000000","songResultData":{"resultList":[[{"songId":"m1","copyrightId":"c1","name":"歌曲","singerList":[{"name":"歌手"}],"album":"专辑","albumId":"a1","duration":180,"img2":"/cover.jpg","audioFormats":[{"formatType":"PQ","asize":1234},{"formatType":"SQ","asize":5678}]}]]}}"#.utf8)
        let song = try #require(MiguSongLookup.parse(data, query: query))
        #expect(song.songID == "m1")
        #expect(song.copyrightID == "c1")
        #expect(song.coverURL == "https://d.musicapp.migu.cn/cover.jpg")
        #expect(song.formats.map(\.token) == ["128k", "flac"])
        #expect(song.formats.first?.size == "1.21 KB")
    }

    @Test func kuwoSearchResultsAreMatchedAndExposeAudioTiers() throws {
        let query = UnblockQuery(origin: .netease, title: "歌曲", artists: ["歌手"],
                                 album: "专辑", durationMS: 180_000, neteaseID: 1)
        let data = Data(#"{"abslist":[{"MUSICRID":"MUSIC_123","SONGNAME":"歌曲","ARTIST":"歌手","ALBUM":"专辑","ALBUMID":"a1","DURATION":"180","N_MINFO":"level:master,bitrate:20900,format:flac,size:30;level:128k,bitrate:128,format:mp3,size:3.2;level:flac,bitrate:2000,format:flac,size:20","web_albumpic_short":"120/a.jpg"}]}"#.utf8)
        let song = try #require(KuwoSongLookup.parse(data, query: query))
        #expect(song.songID == "123")
        #expect(song.coverURL == "https://img1.kuwo.cn/star/albumcover/500/a.jpg")
        #expect(song.formats.map(\.token) == ["master", "128k", "flac"])
        #expect(song.formats.first?.size == "30")
    }
}
