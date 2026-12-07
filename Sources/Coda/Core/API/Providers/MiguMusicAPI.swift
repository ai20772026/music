import Foundation

// Migu request signing and response fields are protocol references from LX-Y-Music-IOS.
@MainActor
final class MiguMusicAPI {
    static let shared = MiguMusicAPI()

    private let session: URLSession
    private let searchEndpoint = URL(string: "https://jadeite.migu.cn/music_search/v3/search/searchAll")!
    private let playbackEndpoint = URL(string: "https://app.c.nf.migu.cn/MIGUM2.0/v2.0/content/listen-url")!
    private let deviceID = "963B7AA0D21511ED807EE5846EC87D20"
    private let signatureKey = "6cdc72a439cef99a3418d2a78aa28c73"
    private let signatureSuffix = "yyapp2d16148780a1dcc7408e06336b98cfd50"

    init(configuration: URLSessionConfiguration? = nil) {
        let config = configuration ?? .ephemeral
        config.timeoutIntervalForRequest = 18
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        session = URLSession(configuration: config)
    }

    struct SearchPage {
        let songs: [ProviderSong]
        let total: Int
    }

    struct PlaybackResource {
        let url: String
        let quality: AudioQuality
        let bitrate: Int
        let size: Int
        let format: String
    }

    enum Failure: LocalizedError {
        case invalidResponse
        case request(String)
        case notPlayable

        var errorDescription: String? {
            switch self {
            case .invalidResponse: return "蘑菇返回了无法识别的数据，请稍后重试"
            case .request(let message): return message
            case .notPlayable: return "蘑菇暂时无法播放这首歌"
            }
        }
    }

    func searchSongs(keyword: String, limit: Int, offset: Int) async throws -> SearchPage {
        let pageSize = min(max(limit, 1), 50)
        let page = max(1, max(offset, 0) / pageSize + 1)
        var components = URLComponents(url: searchEndpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "isCorrect", value: "0"),
            URLQueryItem(name: "isCopyright", value: "1"),
            URLQueryItem(name: "searchSwitch", value: #"{"song":1,"album":0,"singer":0,"tagSong":1,"mvSong":0,"bestShow":1,"songlist":0,"lyricSong":0}"#),
            URLQueryItem(name: "pageSize", value: String(pageSize)),
            URLQueryItem(name: "text", value: keyword),
            URLQueryItem(name: "pageNo", value: String(page)),
            URLQueryItem(name: "sort", value: "0"),
            URLQueryItem(name: "sid", value: "USS"),
        ]
        guard let url = components.url else { throw Failure.invalidResponse }
        let timestamp = String(Int(Date().timeIntervalSince1970 * 1000))
        let sign = Data("\(keyword)\(signatureKey)\(signatureSuffix)\(deviceID)\(timestamp)".utf8).md5Hex()
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("A_music_3.6.1", forHTTPHeaderField: "uiVersion")
        request.setValue(deviceID, forHTTPHeaderField: "deviceId")
        request.setValue(timestamp, forHTTPHeaderField: "timestamp")
        request.setValue(sign, forHTTPHeaderField: "sign")
        request.setValue("0146921", forHTTPHeaderField: "channel")
        request.setValue("Mozilla/5.0 (Linux; Android 11; Mobile) AppleWebKit/537.36 Chrome/91.0 Mobile Safari/537.36",
                         forHTTPHeaderField: "User-Agent")
        let json = try await requestJSON(request)
        guard (json["code"] as? String) == "000000" else {
            let message = (json["info"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? "蘑菇搜索失败，请稍后重试"
            throw Failure.request(message)
        }
        let result = json["songResultData"] as? [String: Any] ?? [:]
        let groups = result["resultList"] as? [Any] ?? []
        var songs: [ProviderSong] = []
        var seen = Set<String>()
        for group in groups {
            guard let items = group as? [[String: Any]] else { continue }
            for item in items {
                guard let song = Self.song(from: item),
                      let reference = song.migu,
                      seen.insert(reference.copyrightID).inserted else { continue }
                songs.append(song)
            }
        }
        let total = Self.integer(result["totalCount"]) ?? songs.count
        return SearchPage(songs: songs, total: total)
    }

    func qualityOptions(for song: ProviderSong) -> [AudioQuality] {
        guard let formats = song.migu?.formatSizes else { return [] }
        var seen = Set<AudioQuality>()
        return Self.qualityOrder.compactMap {
            formats[$0.formatFlag] != nil && seen.insert($0.quality).inserted ? $0.quality : nil
        }
    }

    func playback(for song: ProviderSong, quality: AudioQuality) async throws -> PlaybackResource {
        guard let reference = song.migu else { throw MusicProviderError.missingTrack }
        let start = Self.qualityOrder.firstIndex { $0.quality == quality }
            ?? (quality == .higher ? Self.qualityOrder.count - 1 : 0)
        for candidate in Self.qualityOrder.dropFirst(start) {
            do {
                return try await playback(reference: reference, candidate: candidate)
            } catch Failure.notPlayable {
                continue
            }
        }
        throw Failure.notPlayable
    }

    private func playback(reference: MiguTrackReference,
                          candidate: (quality: AudioQuality, formatFlag: String)) async throws -> PlaybackResource {
        var components = URLComponents(url: playbackEndpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "netType", value: "00"),
            URLQueryItem(name: "resourceType", value: "2"),
            URLQueryItem(name: "songId", value: reference.copyrightID),
            URLQueryItem(name: "toneFlag", value: candidate.formatFlag),
        ]
        guard let url = components.url else { throw Failure.invalidResponse }
        var request = URLRequest(url: url)
        request.setValue("0146921", forHTTPHeaderField: "channel")
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/69.0.3497.100 Safari/537.36",
                         forHTTPHeaderField: "User-Agent")
        let json = try await requestJSON(request)
        guard json["code"] as? String == "000000",
              let data = json["data"] as? [String: Any] else { throw Failure.notPlayable }
        let address = ["url", "listenUrl", "audioUrl", "playUrl"].compactMap { data[$0] as? String }
            .first { value in
                guard let url = URL(string: value), let scheme = url.scheme?.lowercased() else { return false }
                return ["https", "http"].contains(scheme) && url.host != nil
            }
        guard let address else { throw Failure.notPlayable }
        let actualFlag = data["formatType"] as? String ?? data["toneFlag"] as? String ?? candidate.formatFlag
        let actualQuality = Self.quality(for: actualFlag) ?? candidate.quality
        let size = reference.formatSizes[actualFlag]
            ?? (actualQuality == .hires ? reference.formatSizes["ZQ24"] ?? reference.formatSizes["ZQ"] : nil) ?? 0
        let format = [.standard, .higher, .exhigh].contains(actualQuality) ? "mp3" : "flac"
        return PlaybackResource(url: address, quality: actualQuality, bitrate: 0, size: size, format: format)
    }

    private func requestJSON(_ request: URLRequest) async throws -> [String: Any] {
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.invalidResponse
        }
        return json
    }

    private static let qualityOrder: [(quality: AudioQuality, formatFlag: String)] = [
        (.hires, "ZQ24"),
        (.hires, "ZQ"),
        (.lossless, "SQ"),
        (.exhigh, "HQ"),
        (.standard, "PQ"),
    ]

    private static func song(from item: [String: Any]) -> ProviderSong? {
        guard let songID = string(item["songId"]), !songID.isEmpty,
              let copyrightID = string(item["copyrightId"]), !copyrightID.isEmpty,
              let numericID = Int(songID), numericID > 0 else { return nil }
        let singers = item["singerList"] as? [[String: Any]] ?? []
        let artists = singers.compactMap { $0["name"] as? String }.joined(separator: " / ")
        let album = item["album"] as? String ?? ""
        let duration = Double(string(item["duration"]) ?? "") ?? 0
        let image = ["img3", "img2", "img1"].compactMap { item[$0] as? String }
            .first { !$0.isEmpty }
        let cover = image.flatMap { value -> URL? in
            let absolute: String
            if value.hasPrefix("//") { absolute = "https:" + value }
            else if value.hasPrefix("http") { absolute = value }
            else { absolute = "https://d.musicapp.migu.cn/" + value.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
            return URL(string: absolute)
        }
        var formats: [String: Int] = [:]
        for format in item["audioFormats"] as? [[String: Any]] ?? [] {
            guard let flag = format["formatType"] as? String,
                  let size = integer(format["asize"] ?? format["isize"]) else { continue }
            formats[flag] = size
            if flag == "ZQ" || flag == "ZQ24" {
                formats[flag == "ZQ" ? "ZQ24" : "ZQ"] = size
            }
        }
        return ProviderSong(
            id: numericID, name: item["name"] as? String ?? item["songName"] as? String ?? "",
            artists: artists, album: album, coverURL: cover, duration: duration, source: .migu,
            migu: MiguTrackReference(songID: songID, copyrightID: copyrightID, formatSizes: formats)
        )
    }

    private static func string(_ value: Any?) -> String? {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return nil
    }

    private static func integer(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) }
        return nil
    }

    private static func quality(for formatFlag: String) -> AudioQuality? {
        switch formatFlag {
        case "PQ": return .standard
        case "HQ": return .exhigh
        case "SQ": return .lossless
        case "ZQ", "ZQ24": return .hires
        default: return nil
        }
    }
}
