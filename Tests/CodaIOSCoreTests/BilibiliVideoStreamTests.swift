#if os(iOS)
import Foundation
import Testing
@testable import CodaCore

@Suite("Bilibili video stream selection")
@MainActor
struct BilibiliVideoStreamTests {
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
            "duration": "1:05", "play": 900, "pubdate": 1_700_000_000,
        ]))
        #expect(video.uploaderAvatarURL?.absoluteString == "https://i.example/avatar.jpg")
        #expect(video.playCount == 900)
        #expect(video.publishedAt == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(video.totalDuration == 65)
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
