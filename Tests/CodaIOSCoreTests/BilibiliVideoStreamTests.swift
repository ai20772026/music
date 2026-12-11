#if os(iOS)
import Foundation
import Testing
@testable import CodaCore

@Suite("Bilibili video stream selection")
@MainActor
struct BilibiliVideoStreamTests {
    @Test func importsTimestampedCommentChapters() {
        let comments = [
            BilibiliComment(id: 1, rootID: 1, parentID: 0, author: "A", message: "01:23 前奏",
                            likes: 0, isLiked: false, replyCount: 0),
            BilibiliComment(id: 2, rootID: 2, parentID: 0, author: "B", message: "1:02:03 第二章",
                            likes: 0, isLiked: false, replyCount: 0),
        ]

        let chapters = BilibiliIOSAPI.commentChapters(from: comments)

        #expect(chapters.count == 2)
        #expect(chapters[0].start == 83)
        #expect(chapters[0].title == "前奏")
        #expect(chapters[1].start == 3723)
        #expect(chapters[1].title == "第二章")
    }

    @Test func importsMultipleAndFractionalCommentTimestamps() {
        let comments = [
            BilibiliComment(id: 1, rootID: 1, parentID: 0, author: "A",
                            message: "[00:12.5]开场 01:02:03.250 - 高潮",
                            likes: 0, isLiked: false, replyCount: 0),
        ]

        let chapters = BilibiliIOSAPI.commentChapters(from: comments)

        #expect(chapters.map(\.title) == ["开场", "高潮"])
        #expect(chapters[0].start == 12.5)
        #expect(chapters[0].end == 3723.25)
        #expect(chapters[1].start == 3723.25)
    }

    @Test func commentChaptersPersistPerVideoPart() throws {
        let suiteName = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let chapters = [
            BilibiliChapter(start: 10, end: 20, title: "开场"),
            BilibiliChapter(start: 20, end: 30, title: "副歌"),
        ]

        try BilibiliIOSAPI.saveCommentChapters(
            chapters, bvid: "BV1234567890", cid: 123, defaults: defaults
        )

        #expect(BilibiliIOSAPI.savedCommentChapters(
            bvid: "BV1234567890", cid: 123, defaults: defaults
        ) == chapters)
        #expect(BilibiliIOSAPI.savedCommentChapters(
            bvid: "BV1234567890", cid: 124, defaults: defaults
        ).isEmpty)
    }

    @Test func missingMultiPageDurationIsNotGuessedFromVideoTotal() {
        let unknownPart = BilibiliVideo.Part(cid: 1, page: 1, title: "未知时长", duration: 0)
        let otherPart = BilibiliVideo.Part(cid: 2, page: 2, title: "第二P", duration: 120)
        let video = BilibiliVideo(
            bvid: "BV1234567890",
            aid: 1,
            title: "合集",
            description: "",
            uploader: "UP",
            uploaderID: 1,
            coverURL: nil,
            duration: 240,
            playCount: 0,
            parts: [unknownPart, otherPart]
        )

        #expect(video.playbackDuration(for: unknownPart) == 0)
    }

    @Test func matchedBilibiliMetadataSurvivesVideoTrackRestoration() {
        let reference = BilibiliTrackReference(
            bvid: "BV1234567890", aid: 1, cid: 123, page: 1, partTitle: "歌曲"
        )
        let matched = ProviderSong(
            id: 1, name: "歌曲", artists: "歌手", album: "专辑",
            coverURL: URL(string: "https://cover.example/song.jpg"), duration: 180,
            source: .bilibili, bilibili: reference
        )
        let incoming = ProviderSong(
            id: 1, name: "原视频标题", artists: "UP 主", album: "原视频标题",
            coverURL: nil, duration: 180, source: .bilibili, bilibili: reference
        )

        #expect(PlatformMusicAPI.preferredPlaybackMetadata(cached: matched, incoming: incoming) == matched)
    }

    @Test func prefersAVCAndUsesSecureBackupURLs() throws {
        let expected = try #require(URL(string: "https://avc.example/video?token=sample"))
        let response: [String: Any] = [
            "dash": [
                "video": [
                    ["codecs": "hev1.1.6.L150.90", "bandwidth": 9_000_000,
                     "baseUrl": "https://hevc.example/video"],
                    ["codecs": "avc1.640028", "bandwidth": 1_000_000,
                     "baseUrl": "http://avc.example/video",
                     "backupUrl": [expected.absoluteString]],
                ],
            ],
        ]

        #expect(try BilibiliIOSAPI.videoStreamURL(from: response) == expected)
    }

    @Test func acceptsSingleProgressiveVideoStream() throws {
        let expected = try #require(URL(string: "https://video.example/progressive.mp4"))
        let response: [String: Any] = ["durl": [["url": expected.absoluteString]]]

        #expect(try BilibiliIOSAPI.videoStreamURL(from: response) == expected)
    }

    @Test func playerStreamRequestsUseBiliMusicMediaHeaders() {
        let headers = BilibiliIOSAPI.shared.playerHeaders()

        #expect(headers["User-Agent"]?.contains("Chrome/140.0.0.0") == true)
        #expect(headers["Referer"] == "https://www.bilibili.com/")
        #expect(headers["Accept-Encoding"] == "identity")
        #expect(headers["Origin"] == nil)
    }

    @Test func audioPlaybackUsesBiliMusicPlayURLParameters() {
        let query = Dictionary(
            uniqueKeysWithValues: BilibiliIOSAPI.audioPlayURLQuery(bvid: "BV1234567890", cid: 123)
        )

        #expect(query == [
            "bvid": "BV1234567890",
            "cid": "123",
            "qn": "80",
            "voice_balance": "1",
            "fnver": "0",
            "fnval": "1040",
            "fourk": "0",
        ])
    }

    @Test func highQualityAudioStartsOnCompatibleAACAndRetainsUpgradeTarget() throws {
        let startup = try #require(URL(string: "https://cdn.example/audio-64.m4s"))
        let target = try #require(URL(string: "https://cdn.example/audio-flac.m4s"))
        let response: [String: Any] = [
            "dash": [
                "audio": [
                    ["id": 30216, "codecs": "mp4a.40.2", "bandwidth": 64_000,
                     "baseUrl": startup.absoluteString],
                    ["id": 30280, "codecs": "mp4a.40.2", "bandwidth": 320_000,
                     "baseUrl": "https://cdn.example/audio-high.m4s"],
                ],
                "flac": [
                    "audio": ["id": 30251, "codecs": "fLaC", "bandwidth": 1_500_000,
                              "baseUrl": target.absoluteString],
                ],
            ],
        ]

        let plan = try BilibiliIOSAPI.audioPlaybackPlan(
            from: response,
            duration: 180,
            quality: .lossless
        )

        #expect(plan.startupURL == startup)
        #expect(plan.startupQuality == .standard)
        #expect(plan.targetURL == target)
        #expect(plan.targetQuality == .lossless)
        #expect(plan.needsUpgrade)
    }

    @Test func audioStartupWaitsForLargeTargetsAndAvoidsOverflow() {
        #expect(BilibiliIOSAPI.prefersFastAudioStartup(
            targetCodec: "mp4a.40.2", targetBandwidth: 512_000, startupBandwidth: 64_000
        ))
        #expect(!BilibiliIOSAPI.prefersFastAudioStartup(
            targetCodec: "mp4a.40.2", targetBandwidth: 192_000, startupBandwidth: 64_000
        ))
        #expect(BilibiliIOSAPI.prefersFastAudioStartup(
            targetCodec: "fLaC", targetBandwidth: Int64.max, startupBandwidth: 64_000
        ))
    }

    @Test func bilibiliSubtitlesBecomeTimedLyricsInPlaybackOrder() {
        let parsed = BilibiliIOSAPI.parsedSubtitleLyrics(
            from: [
                BilibiliSubtitleLine(start: 3, end: 4, text: " 第二句 "),
                BilibiliSubtitleLine(start: -1, end: 0, text: "忽略"),
                BilibiliSubtitleLine(start: 1, end: 2, text: "第一句"),
                BilibiliSubtitleLine(start: 5, end: 6, text: "   "),
            ],
            language: "中文"
        )

        #expect(parsed.lines.map(\.time) == [1, 3])
        #expect(parsed.lines.map(\.text) == ["第一句", "第二句"])
        #expect(parsed.contributor == "中文")
    }

    @Test func videoPlaybackUsesBiliMusicCompatiblePlayURLParameters() {
        let query = Dictionary(
            uniqueKeysWithValues: BilibiliIOSAPI.videoPlayURLQuery(bvid: "BV1234567890", cid: 123)
        )

        #expect(query == [
            "bvid": "BV1234567890",
            "cid": "123",
            "qn": "80",
            "voice_balance": "1",
            "fnver": "0",
            "fnval": "1040",
            "fourk": "0",
        ])
    }

    @Test func audioAndVideoPlaybackCanShareTheSamePlayURLResponse() {
        #expect(
            BilibiliIOSAPI.audioPlayURLQuery(bvid: "BV1234567890", cid: 123)
                .map { "\($0.0)=\($0.1)" }
                == BilibiliIOSAPI.videoPlayURLQuery(bvid: "BV1234567890", cid: 123)
                    .map { "\($0.0)=\($0.1)" }
        )
    }

    @Test func progressiveVideoFallbackRequestsSingleFileDelivery() {
        let query = Dictionary(
            uniqueKeysWithValues: BilibiliIOSAPI.progressiveVideoPlayURLQuery(
                bvid: "BV1234567890", cid: 123
            )
        )

        #expect(query["bvid"] == "BV1234567890")
        #expect(query["cid"] == "123")
        #expect(query["fnval"] == "0")
    }

    @Test func videoStreamSelectionKeepsBackupCDNs() throws {
        let primary = try #require(URL(string: "https://cdn.example/video.m4s?token=primary"))
        let backup = try #require(URL(string: "https://backup.example/video.m4s?token=backup"))
        let response: [String: Any] = [
            "dash": [
                "video": [[
                    "codecs": "avc1.640028",
                    "baseUrl": primary.absoluteString,
                    "backupUrl": [backup.absoluteString],
                ]],
            ],
        ]

        #expect(try BilibiliIOSAPI.videoStreamURLs(from: response) == [primary, backup])
    }

    @Test func videoStreamSelectionPrefersBiliMusicCompatibleIOSRendition() throws {
        let lowHevc = try #require(URL(string: "https://cdn.example/480-hevc.m4s"))
        let lowAvc = try #require(URL(string: "https://cdn.example/360-avc.m4s"))
        let highAvc = try #require(URL(string: "https://cdn.example/1080-avc.m4s"))
        let response: [String: Any] = [
            "dash": [
                "video": [
                    ["codecs": "avc1.640028", "height": 1080, "bandwidth": 4_000_000,
                     "baseUrl": highAvc.absoluteString],
                    ["codecs": "avc1.64001e", "height": 360, "bandwidth": 300_000,
                     "baseUrl": lowAvc.absoluteString],
                    ["codecs": "hvc1.1.6.L93.90", "height": 480, "bandwidth": 500_000,
                     "baseUrl": lowHevc.absoluteString],
                ],
            ],
        ]

        #expect(try BilibiliIOSAPI.videoStreamURLs(from: response) == [lowHevc, lowAvc, highAvc])
    }

    @Test func progressiveVideoFallbackAcceptsSingleMP4Segment() throws {
        let expected = try #require(URL(string: "https://video.example/full.mp4"))
        let response: [String: Any] = [
            "format": "mp4",
            "durl": [["url": expected.absoluteString]],
        ]

        #expect(try BilibiliIOSAPI.progressiveVideoURL(from: response) == expected)
    }

    @Test func progressiveVideoFallbackKeepsMultipleSegmentsInOrder() throws {
        let first = try #require(URL(string: "https://video.example/part-1.mp4"))
        let second = try #require(URL(string: "https://video.example/part-2.mp4"))
        let response: [String: Any] = [
            "format": "mp4",
            "durl": [
                ["url": first.absoluteString],
                ["url": second.absoluteString],
            ],
        ]

        #expect(try BilibiliIOSAPI.progressiveVideoSegments(from: response) == [[first], [second]])
    }

    @Test func creatorVideoRequestsUseSignedBilibiliPagingParameters() throws {
        let url = try BilibiliIOSAPI.makeCreatorVideosURL(mid: 42, page: 2, pageSize: 99, salt: "test-salt")
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(
            uniqueKeysWithValues: try #require(components.queryItems).map { ($0.name, $0.value ?? "") }
        )

        #expect(components.path == "/x/space/wbi/arc/search")
        #expect(query["mid"] == "42")
        #expect(query["order"] == "pubdate")
        #expect(query["pn"] == "2")
        #expect(query["ps"] == "50")
        #expect(query["wts"] != nil)
        #expect(query["w_rid"]?.count == 32)
    }

    @Test func creatorAndVideoSearchResultsKeepBilibiliProfileMetadata() throws {
        let creator = try #require(BilibiliIOSAPI.creatorFromSearch([
            "mid": 42, "uname": "UP 主", "upic": "https://i.example/avatar.jpg",
            "usign": "简介", "fans": 1234, "videos": 56,
        ]))
        #expect(creator.mid == 42)
        #expect(creator.name == "UP 主")
        #expect(creator.avatarURL?.absoluteString == "https://i.example/avatar.jpg")
        #expect(creator.followerCount == 1234)
        #expect(creator.videoCount == 56)

        let video = try #require(BilibiliIOSAPI.videoFromSearch([
            "bvid": "BV1234567890", "aid": 7, "mid": 42, "author": "UP 主",
            "face": "https://i.example/avatar.jpg", "pic": "https://i.example/cover.jpg",
            "duration": "1:05", "play": 900, "pubdate": 1_700_000_000, "videos": 3,
        ]))
        #expect(video.uploaderAvatarURL?.absoluteString == "https://i.example/avatar.jpg")
        #expect(video.playCount == 900)
        #expect(video.partCount == 3)
        #expect(video.pageCount == 3)
        #expect(video.selectionCount == 3)
        #expect(video.publishedAt == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(video.totalDuration == 65)

        let pagedVideo = try #require(BilibiliIOSAPI.videoFromSearch([
            "bvid": "BV1234567890", "videos": 1,
            "pages": Array(repeating: [String: Any](), count: 3),
        ]))
        #expect(pagedVideo.partCount == 3)
        #expect(pagedVideo.pageCount == 3)
        #expect(pagedVideo.selectionCount == 3)

        let seasonVideo = try #require(BilibiliIOSAPI.videoFromSearch([
            "bvid": "BV1234567890", "videos": 1,
            "ugc_season": [
                "sections": [
                    ["episodes": Array(repeating: [String: Any](), count: 2)],
                ],
            ],
        ]))
        #expect(seasonVideo.partCount == 1)
        #expect(seasonVideo.pageCount == 1)
        #expect(seasonVideo.selectionCount == 1)

        let creatorVideo = try #require(BilibiliIOSAPI.videoFromSearch([
            "bvid": "BV1234567890", "aid": 7, "mid": 42, "author": "UP 主",
            "length": "3:27",
        ]))
        #expect(creatorVideo.duration == 207)
        #expect(creatorVideo.selectionParts.isEmpty)
        #expect(creatorVideo.selectionCount == 0)
    }

    @Test func parsesAndSortsPagesWithoutMixingSeasonEpisodes() throws {
        let video = try BilibiliIOSAPI.videoFromDetail([
            "bvid": "BV1234567890",
            "aid": 7,
            "owner": ["mid": 42, "name": "UP 主"],
            "duration": 180,
            "pages": [
                ["cid": 3, "page": 3, "part": "第三 P", "duration": 60],
                ["cid": 1, "page": 1, "part": "第一 P", "duration": 60],
                ["cid": 2, "page": 2, "part": "第二 P", "duration": 60],
            ],
            "ugc_season": [
                "sections": [
                    ["episodes": [
                        ["cid": 4, "page": 1, "title": "第一集", "duration": 90],
                        ["cid": 5, "page": 1, "title": "第二集", "duration": 90],
                    ]],
                ],
            ],
        ])

        #expect(video.pages.map(\.page) == [1, 2, 3])
        #expect(video.pages.map(\.title) == ["第一 P", "第二 P", "第三 P"])
        #expect(video.pages.map(\.duration) == [60, 60, 60])
        #expect(video.pageCount == 3)
        #expect(video.selectionParts.map(\.title) == ["第一集", "第二集"])
        #expect(video.selectionCount == 2)
    }

    @Test func seasonEpisodesTakePrecedenceOverVideoPages() {
        let page = BilibiliVideo.Part(cid: 1, page: 1, title: "分 P", duration: 60)
        let firstEpisode = BilibiliVideo.Part(
            cid: 2, page: 1, title: "第一集", duration: 120,
            videoBVID: "BV1234567890", videoAID: 7
        )
        let secondEpisode = BilibiliVideo.Part(
            cid: 3, page: 1, title: "第二集", duration: 130,
            videoBVID: "BV1234567891", videoAID: 8
        )
        let video = BilibiliVideo(
            bvid: "BV1234567890", aid: 7, title: "视频", description: "",
            uploader: "UP 主", uploaderID: 42, coverURL: nil, duration: 60, playCount: 0,
            parts: [page], partCount: 1, season: [firstEpisode, secondEpisode]
        )

        #expect(video.selectionParts == [firstEpisode, secondEpisode])
        #expect(video.selectionCount == 2)
    }

    @Test func singlePartUsesVideoDurationWhenSearchPartDurationIsTruncated() {
        let part = BilibiliVideo.Part(cid: 1, page: 1, title: "长视频", duration: 0.4)
        let video = BilibiliVideo(
            bvid: "BV1234567890", aid: 7, title: "长视频", description: "",
            uploader: "UP 主", uploaderID: 42, coverURL: nil, duration: 7_200, playCount: 0,
            parts: [part]
        )

        #expect(video.playbackDuration(for: part) == 7_200)
        #expect(video.totalDuration == 7_200)
    }

    @Test func parsesOrderedBilibiliTimeSlicesWithValidRanges() {
        #expect(BilibiliIOSAPI.videoChapters(from: []).isEmpty)

        let chapters = BilibiliIOSAPI.videoChapters(from: [
            ["from": 60.25, "to": 120.5, "content": "第二段"],
            ["from": 0, "to": 60.25, "content": " 第一段 "],
            ["from": 0, "to": 30, "content": "重复起点"],
            ["from": 120, "to": 120, "content": "空区间"],
            ["from": 130, "to": 160, "content": "  "],
        ])

        #expect(chapters.map(\.title) == ["第一段", "第二段"])
        #expect(chapters.map(\.start) == [0, 60.25])
        #expect(chapters.map(\.end) == [60.25, 120.5])
    }

    @Test func rejectsMultipleUnsegmentedProgressiveStreams() {
        let response: [String: Any] = [
            "durl": [
                ["url": "https://video.example/part-1.mp4"],
                ["url": "https://video.example/part-2.mp4"],
            ],
        ]
        var rejected = false
        do {
            _ = try BilibiliIOSAPI.videoStreamURL(from: response)
        } catch BilibiliAPIError.noVideo {
            rejected = true
        } catch {}

        #expect(rejected)
    }
}
#endif
