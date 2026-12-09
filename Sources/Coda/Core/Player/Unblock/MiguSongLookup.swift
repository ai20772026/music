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

    func searchAlbums(keyword: String, page: Int, limit: Int) async throws -> [ProviderAlbum] {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return [] }
        return try Self.parseAlbums(await Self.search(keyword, page: page, limit: limit, category: .albums))
    }

    func searchArtists(keyword: String, page: Int, limit: Int) async throws -> [ProviderArtist] {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return [] }
        return try Self.parseArtists(await Self.search(keyword, page: page, limit: limit, category: .artists))
    }

    func searchPlaylists(keyword: String, page: Int, limit: Int) async throws -> [ProviderPlaylist] {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return [] }
        return try Self.parsePlaylists(await Self.search(keyword, page: page, limit: limit, category: .playlists))
    }

    func albumSongs(id: String, page: Int = 1, limit: Int = 100) async throws -> [MiguSongReference] {
        try Self.parseSongRows(await Self.albumData(id: id, page: page, limit: limit), path: ["songList"])
    }

    func playlistSongs(id: String, page: Int = 1, limit: Int = 100) async throws -> [MiguSongReference] {
        try Self.parseSongRows(await Self.playlistData(id: id, page: page, limit: limit), path: ["data", "songList"])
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
        return parseSongRows(songs)
    }

    nonisolated private static func parseSongRows(_ data: Data, path: [String]) throws -> [MiguSongReference] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        var value: Any = root
        for key in path {
            guard let object = value as? [String: Any], let next = object[key] else {
                throw URLError(.cannotParseResponse)
            }
            value = next
        }
        guard let rows = value as? [[String: Any]] else { throw URLError(.cannotParseResponse) }
        return parseSongRows(rows)
    }

    nonisolated static func parseAlbums(_ data: Data) throws -> [ProviderAlbum] {
        let rows = try resultRows(data, section: "albumResultData")
        return rows.compactMap { item in
            guard let id = string(item["albumId"]) ?? string(item["albumID"]) ?? string(item["albumCode"]) ?? string(item["id"]),
                  let name = string(item["name"]) ?? string(item["albumName"]) ?? string(item["album"]) ?? string(item["title"]) else { return nil }
            let artist = string(item["singer"]) ?? string(item["artist"]) ?? string(item["singerName"]) ?? singerNames(item)
            let image = string(item["img3"]) ?? string(item["img2"]) ?? string(item["img1"])
                ?? string(item["picUrl"]) ?? string(item["albumPicUrl"])
                ?? string((item["imgItems"] as? [[String: Any]])?.first?["img"])
            return ProviderAlbum(id: id, name: name, artistName: artist, coverURL: image.flatMap(imageURL), source: .migu,
                                 trackCount: integer(item["songNum"]) ?? integer(item["musicNum"]) ?? integer(item["songCount"]))
        }
    }

    nonisolated static func parseArtists(_ data: Data) throws -> [ProviderArtist] {
        let rows = try resultRows(data, section: "singerResultData")
        return rows.compactMap { item in
            guard let id = string(item["singerId"]) ?? string(item["singerID"]) ?? string(item["artistId"]) ?? string(item["id"]),
                  let name = string(item["singerName"]) ?? string(item["artistName"]) ?? string(item["singer"]) ?? string(item["name"]) else { return nil }
            let image = string(item["img3"]) ?? string(item["img2"]) ?? string(item["img1"])
                ?? string(item["pic"]) ?? string(item["avatar"]) ?? string(item["picUrl"])
                ?? string((item["singerPicUrl"] as? [[String: Any]])?.first?["img"])
            return ProviderArtist(id: id, name: name, coverURL: image.flatMap(imageURL), source: .migu)
        }
    }

    nonisolated static func parsePlaylists(_ data: Data) throws -> [ProviderPlaylist] {
        let rows = try resultRows(data, section: "songListResultData", listKey: "result")
        return rows.compactMap { item in
            guard let id = string(item["id"]) ?? string(item["musicListId"]) ?? string(item["playlistId"]),
                  let numericID = Int(id),
                  let name = string(item["name"]) ?? string(item["musicListName"]) else { return nil }
            let image = string(item["musicListPicUrl"]) ?? string(item["picUrl"]) ?? string(item["img"])
            var playlist = ProviderPlaylist(id: numericID, name: name, coverURL: image.flatMap(imageURL),
                                            trackCount: integer(item["musicNum"]) ?? 0, source: .migu)
            playlist.miguPlaylistID = id
            return playlist
        }
    }

    nonisolated private static func resultRows(_ data: Data, section: String, listKey: String = "resultList") throws -> [[String: Any]] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        guard String(describing: root["code"] ?? "") == "000000" else { return [] }
        let payload = root["data"] as? [String: Any] ?? root
        guard let result = payload[section] as? [String: Any] else { return [] }
        let value = result[listKey] ?? result["result"] ?? result["list"] ?? result["items"]
        if let rows = value as? [[Any]] {
            return rows.flatMap { $0.compactMap { $0 as? [String: Any] } }
        }
        if let rows = value as? [[String: Any]] { return rows }
        if let nested = value as? [String: Any] {
            return (nested["resultList"] as? [[String: Any]])
                ?? (nested["list"] as? [[String: Any]])
                ?? (nested["items"] as? [[String: Any]])
                ?? []
        }
        return []
    }

    nonisolated private static func parseSongRows(_ items: [[String: Any]]) -> [MiguSongReference] {
        items.compactMap { item -> MiguSongReference? in
            guard let songID = string(item["songId"]) ?? string(item["contentId"]),
                  let title = string(item["name"]) ?? string(item["songName"]) else { return nil }
            let copyrightID = string(item["copyrightId"]) ?? songID
            let singerList = (item["singerList"] as? [[String: Any]] ?? [])
                .compactMap { string($0["name"]) }
                .joined(separator: "、")
            let artists = singerList.isEmpty ? (string(item["singer"]) ?? string(item["artist"]) ?? "") : singerList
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

    private enum SearchCategory {
        case songs, albums, artists, playlists

        var switchValue: String {
            switch self {
            case .songs: return #"{"song":1,"album":0,"singer":0,"tagSong":1,"mvSong":0,"bestShow":1,"songlist":0,"lyricSong":0}"#
            case .albums: return #"{"song":0,"album":1,"singer":0,"tagSong":0,"mvSong":0,"bestShow":0,"songlist":0,"lyricSong":0}"#
            case .artists: return #"{"song":0,"album":0,"singer":1,"tagSong":0,"mvSong":0,"bestShow":0,"songlist":0,"lyricSong":0}"#
            case .playlists: return #"{"song":0,"album":0,"singer":0,"tagSong":0,"mvSong":0,"bestShow":0,"songlist":1,"lyricSong":0}"#
            }
        }
    }

    private static func search(_ keyword: String, page: Int, limit: Int, category: SearchCategory = .songs) async throws -> Data {
        let timestamp = String(Int(Date().timeIntervalSince1970 * 1000))
        var components = URLComponents(string: "https://jadeite.migu.cn/music_search/v3/search/searchAll")
        let pageSize = min(max(limit, 1), 50)
        components?.queryItems = [
            URLQueryItem(name: "isCorrect", value: "0"),
            URLQueryItem(name: "isCopyright", value: "1"),
            URLQueryItem(name: "searchSwitch", value: category.switchValue),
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

    private static func fetch(_ endpoint: String, query: [URLQueryItem]) async throws -> Data {
        guard var components = URLComponents(string: endpoint) else { throw URLError(.badURL) }
        components.queryItems = query
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 13_2_3 like Mac OS X) AppleWebKit/605.1.15 Version/13.0.3 Mobile/15E148 Safari/604.1",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("https://m.music.migu.cn/", forHTTPHeaderField: "Referer")
        request.timeoutInterval = 12
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private static func albumData(id: String, page: Int, limit: Int) async throws -> Data {
        try await fetch("https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/queryAlbumSong", query: [
            URLQueryItem(name: "albumId", value: id), URLQueryItem(name: "pageNo", value: String(max(page, 1))),
            URLQueryItem(name: "pageSize", value: String(min(max(limit, 1), 100))),
        ])
    }

    private static func playlistData(id: String, page: Int, limit: Int) async throws -> Data {
        try await fetch("https://app.c.nf.migu.cn/MIGUM3.0/resource/playlist/song/v2.0", query: [
            URLQueryItem(name: "playlistId", value: id), URLQueryItem(name: "pageNo", value: String(max(page, 1))),
            URLQueryItem(name: "pageSize", value: String(min(max(limit, 1), 100))),
        ])
    }

    nonisolated private static func singerNames(_ item: [String: Any]) -> String {
        (item["singerList"] as? [[String: Any]] ?? []).compactMap { string($0["name"]) }.joined(separator: "、")
    }

    nonisolated private static func imageURL(_ value: String) -> URL? {
        URL(string: value.hasPrefix("http") ? value : "https://d.musicapp.migu.cn\(value)")
    }

    nonisolated private static func integer(_ value: Any?) -> Int? {
        guard let raw = string(value) else { return nil }
        return Int(raw)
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
