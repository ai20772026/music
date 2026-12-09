import CryptoKit
import Foundation

struct LXSourceAudioFormat: Sendable {
    let token: String
    let size: String?
}

struct MiguSongReference: Sendable {
    let songID: String
    let copyrightID: String
    let title: String
    let artists: String
    let album: String
    let albumID: String
    let durationMS: Int
    let coverURL: String
    let formats: [LXSourceAudioFormat]
}

actor MiguSongLookup {
    static let shared = MiguSongLookup()
    nonisolated private static let lifetime: TimeInterval = 10 * 60
    nonisolated private static let deviceID = "963B7AA0D21511ED807EE5846EC87D20"
    nonisolated private static let signatureSalt = "6cdc72a439cef99a3418d2a78aa28c73"
    nonisolated private static let signatureSuffix = "yyapp2d16148780a1dcc7408e06336b98cfd50"

    private var entries: [UnblockQuery: (expiry: Date, song: MiguSongReference?)] = [:]

    func searchSongs(keyword: String, page: Int, limit: Int) async throws -> [MiguSongReference] {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return [] }
        let data = try await Self.search(keyword, page: page, limit: limit)
        return try Self.parseSongs(data)
    }

    func song(for query: UnblockQuery) async throws -> MiguSongReference? {
        if let songID = query.miguID, let copyrightID = query.miguCopyrightID {
            return MiguSongReference(
                songID: songID,
                copyrightID: copyrightID,
                title: query.title,
                artists: query.artists.joined(separator: "、"),
                album: query.album,
                albumID: query.miguAlbumID ?? "",
                durationMS: query.durationMS,
                coverURL: query.imageURL ?? "",
                formats: (query.miguFormats ?? []).map {
                    LXSourceAudioFormat(token: $0.token, size: $0.size)
                }
            )
        }
        let now = Date()
        entries = entries.filter { $0.value.expiry > now }
        if let entry = entries[query] { return entry.song }
        let data = try await Self.search(query.keyword, page: 1, limit: 10)
        let result = try Self.parse(data, query: query)
        entries[query] = (now.addingTimeInterval(Self.lifetime), result)
        return result
    }

    nonisolated static func parse(_ data: Data, query: UnblockQuery) throws -> MiguSongReference? {
        let songs = try parseSongs(data)
        let candidates = songs.map {
            UnblockCandidate(title: $0.title, artist: $0.artists, album: $0.album,
                             durationMS: $0.durationMS, payload: $0)
        }
        return AudioSourceTrackMatcher.best(query, in: candidates)
    }

    nonisolated static func parseSongs(_ data: Data) throws -> [MiguSongReference] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        guard String(describing: root["code"] ?? "") == "000000" else {
            throw UnblockMiss.noMatch
        }
        let rows = (root["songResultData"] as? [String: Any])?["resultList"] as? [[Any]] ?? []
        let songs = rows.flatMap { $0.compactMap { $0 as? [String: Any] } }
        return songs.compactMap { item -> MiguSongReference? in
            guard let songID = string(item["songId"]),
                  let copyrightID = string(item["copyrightId"]),
                  let title = string(item["name"]) ?? string(item["songName"]) else { return nil }
            let artists = (item["singerList"] as? [[String: Any]] ?? [])
                .compactMap { string($0["name"]) }
                .joined(separator: "、")
            let duration = number(item["duration"])
            let durationMS = duration.isFinite && duration > 0 && duration < Double(Int.max / 1000)
                ? Int((duration * 1000).rounded()) : 0
            let albumID = string(item["albumId"]) ?? ""
            let formats = (item["audioFormats"] as? [[String: Any]] ?? [])
                .compactMap(format)
                .reduce(into: [LXSourceAudioFormat]()) { result, format in
                    if !result.contains(where: { $0.token == format.token }) { result.append(format) }
                }
            let image = string(item["img3"]) ?? string(item["img2"]) ?? string(item["img1"]) ?? ""
            let cover = image.isEmpty || image.hasPrefix("http") ? image : "https://d.musicapp.migu.cn\(image)"
            let song = MiguSongReference(
                songID: songID,
                copyrightID: copyrightID,
                title: title,
                artists: artists,
                album: string(item["album"]) ?? "",
                albumID: albumID,
                durationMS: durationMS,
                coverURL: cover,
                formats: formats
            )
            return song
        }
    }

    nonisolated static func signature(text: String, timestamp: String) -> String {
        let value = "\(text)\(signatureSalt)\(signatureSuffix)\(deviceID)\(timestamp)"
        return Insecure.MD5.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static func search(_ keyword: String, page: Int, limit: Int) async throws -> Data {
        let timestamp = String(Int(Date().timeIntervalSince1970 * 1000))
        var components = URLComponents(string: "https://jadeite.migu.cn/music_search/v3/search/searchAll")
        let pageSize = min(max(limit, 1), 50)
        components?.queryItems = [
            URLQueryItem(name: "isCorrect", value: "0"),
            URLQueryItem(name: "isCopyright", value: "1"),
            URLQueryItem(name: "searchSwitch", value: #"{"song":1,"album":0,"singer":0,"tagSong":1,"mvSong":0,"bestShow":1,"songlist":0,"lyricSong":0}"#),
            URLQueryItem(name: "pageSize", value: String(pageSize)),
            URLQueryItem(name: "text", value: keyword),
            URLQueryItem(name: "pageNo", value: String(max(page, 1))),
            URLQueryItem(name: "sort", value: "0"),
            URLQueryItem(name: "sid", value: "USS"),
        ]
        guard let url = components?.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue("A_music_3.6.1", forHTTPHeaderField: "uiVersion")
        request.setValue(deviceID, forHTTPHeaderField: "deviceId")
        request.setValue(timestamp, forHTTPHeaderField: "timestamp")
        request.setValue(signature(text: keyword, timestamp: timestamp), forHTTPHeaderField: "sign")
        request.setValue("0146921", forHTTPHeaderField: "channel")
        request.setValue("Mozilla/5.0 (Linux; Android 11; MI 11) AppleWebKit/534.30 Version/4.0 Mobile Safari/534.30",
                         forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    nonisolated private static func string(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    nonisolated private static func number(_ value: Any?) -> Double {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) ?? 0 }
        return 0
    }

    nonisolated private static func format(_ item: [String: Any]) -> LXSourceAudioFormat? {
        let token: String
        switch string(item["formatType"]) {
        case "PQ": token = "128k"
        case "HQ": token = "320k"
        case "SQ": token = "flac"
        case "ZQ", "ZQ24": token = "hires"
        default: return nil
        }
        let rawSize = ["asize", "isize", "size", "androidSize"]
            .compactMap { item[$0].flatMap(string) }
            .first
        let size: String? = rawSize.flatMap { value -> String? in
            guard let bytes = Double(value) else { return nil }
            return formattedSize(bytes)
        }
        return LXSourceAudioFormat(token: token, size: size)
    }

    nonisolated private static func formattedSize(_ bytes: Double) -> String? {
        guard bytes.isFinite, bytes >= 0 else { return nil }
        if bytes < 1 { return String(format: "%.2f B", bytes) }
        let units = ["B", "KB", "MB", "GB", "TB"]
        let exponent = log(bytes) / log(1024)
        let index = exponent >= 4 ? 4 : max(0, Int(exponent))
        return String(format: "%.2f %@", bytes / pow(1024, Double(index)), units[index])
    }
}
