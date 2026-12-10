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
