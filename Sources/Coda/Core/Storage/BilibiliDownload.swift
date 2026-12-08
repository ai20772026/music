import Foundation

enum BilibiliDownload {
    static let source = "bilibili"
    private static let headers = [
        "Referer": "https://www.bilibili.com/",
        "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148",
    ]

    static func resource(track: Track, level: String, accountScope: String) async throws -> OfflineAudioResource {
        #if os(iOS)
        guard let reference = track.platformSong?.bilibili,
              track.id != 0, track.duration > 0 else {
            throw OfflineAudioError.unavailable
        }
        let requested = AudioQuality(rawValue: level) ?? .exhigh
        let url = try await BilibiliIOSAPI.shared.audioURL(
            bvid: reference.bvid,
            cid: reference.cid,
            duration: track.duration,
            quality: requested
        )
        let probe = try await CustomUnblockSource.downloadProbe(url, headers: headers)
        guard let format = CustomSourceDownload.format(header: probe.header) else {
            throw CustomSourceDownload.Failure.unsupportedFormat
        }
        let served = CustomSourceDownload.servedQuality(
            header: probe.header, format: format, byteCount: probe.byteCount, duration: track.duration
        ) ?? requested
        let identity = OfflineAudioIdentity(
            accountScope: accountScope,
            trackID: track.id,
            source: source,
            quality: served.rawValue,
            format: format,
            contentMD5: ""
        )
        let descriptor = OfflineAudioDescriptor(
            identity: identity,
            byteCount: probe.byteCount,
            duration: track.duration
        )
        try descriptor.validate()
        return OfflineAudioResource(descriptor: descriptor, url: url, headers: headers)
        #else
        throw OfflineAudioError.unavailable
        #endif
    }
}
