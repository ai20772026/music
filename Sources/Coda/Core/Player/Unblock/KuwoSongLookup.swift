import Foundation

struct KuwoSongReference: Sendable {
    let songID: String
    let title: String
    let artists: String
    let album: String
    let albumID: String
    let durationMS: Int
    let coverURL: String
    let formats: [LXSourceAudioFormat]
}

actor KuwoSongLookup {
    static let shared = KuwoSongLookup()
    private static let lifetime: TimeInterval = 10 * 60

    private var entries: [UnblockQuery: (expiry: Date, song: KuwoSongReference?)] = [:]

    func song(for query: UnblockQuery) async throws -> KuwoSongReference? {
        if let id = query.kuwoID {
            return KuwoSongReference(songID: id, title: query.title, artists: query.artists.joined(separator: "、"),
                                     album: query.album, albumID: query.kuwoAlbumID ?? "", durationMS: query.durationMS,
                                     coverURL: query.imageURL ?? "",
                                     formats: (query.kuwoFormats ?? []).map {
                                         LXSourceAudioFormat(token: $0.token, size: $0.size)
                                     })
        }
        let now = Date()
        entries = entries.filter { $0.value.expiry > now }
        if let entry = entries[query] { return entry.song }
        let data = try await Self.search(query.keyword, page: 1, limit: 10)
        let result = try Self.parse(data, query: query)
        entries[query] = (now.addingTimeInterval(Self.lifetime), result)
        return result
    }

    func searchSongs(keyword: String, page: Int, limit: Int) async throws -> [KuwoSongReference] {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return [] }
        let data = try await Self.search(keyword, page: page, limit: limit)
        return try Self.parseSongs(data)
    }

    nonisolated static func parse(_ data: Data, query: UnblockQuery) throws -> KuwoSongReference? {
        let songs = try parseSongs(data)
        let candidates = songs.map {
            UnblockCandidate(title: $0.title, artist: $0.artists, album: $0.album,
                             durationMS: $0.durationMS, payload: $0)
        }
        return AudioSourceTrackMatcher.best(query, in: candidates)
    }

    nonisolated static func parseSongs(_ data: Data) throws -> [KuwoSongReference] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        let rows = root["abslist"] as? [[String: Any]] ?? []
        return rows.compactMap { item -> KuwoSongReference? in
            guard let rawID = string(item["MUSICRID"]), let title = string(item["SONGNAME"]) else { return nil }
            let songID = rawID.hasPrefix("MUSIC_") ? String(rawID.dropFirst(6)) : rawID
            let artists = decode(string(item["ARTIST"]) ?? "").replacingOccurrences(of: "&", with: "、")
            let album = decode(string(item["ALBUM"]) ?? "")
            let duration = number(item["DURATION"])
            let durationMS = duration.isFinite && duration > 0 && duration < Double(Int.max / 1000)
                ? Int(duration * 1000) : 0
            let image = string(item["web_albumpic_short"]) ?? ""
            let cover = image.isEmpty ? "" : "https://img1.kuwo.cn/star/albumcover/\(image.replacingOccurrences(of: "120/", with: "500/"))"
            let song = KuwoSongReference(
                songID: songID,
                title: decode(title),
                artists: artists,
                album: album,
                albumID: decode(string(item["ALBUMID"]) ?? ""),
                durationMS: durationMS,
                coverURL: cover,
                formats: formats(string(item["N_MINFO"]) ?? "")
            )
            return song
        }
    }

    private static func search(_ keyword: String, page: Int, limit: Int) async throws -> Data {
        var components = URLComponents(string: "https://search.kuwo.cn/r.s")
        let pageSize = min(max(limit, 1), 50)
        components?.queryItems = [
            URLQueryItem(name: "client", value: "kt"),
            URLQueryItem(name: "all", value: keyword),
            URLQueryItem(name: "pn", value: String(max(page - 1, 0))),
            URLQueryItem(name: "rn", value: String(pageSize)),
            URLQueryItem(name: "uid", value: "794762570"),
            URLQueryItem(name: "ver", value: "kwplayer_ar_9.2.2.1"),
            URLQueryItem(name: "vipver", value: "1"),
            URLQueryItem(name: "show_copyright_off", value: "1"),
            URLQueryItem(name: "newver", value: "1"),
            URLQueryItem(name: "ft", value: "music"),
            URLQueryItem(name: "cluster", value: "0"),
            URLQueryItem(name: "strategy", value: "2012"),
            URLQueryItem(name: "encoding", value: "utf8"),
            URLQueryItem(name: "rformat", value: "json"),
            URLQueryItem(name: "vermerge", value: "1"),
            URLQueryItem(name: "mobi", value: "1"),
            URLQueryItem(name: "issubtitle", value: "1"),
        ]
        guard let url = components?.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    nonisolated private static func formats(_ value: String) -> [LXSourceAudioFormat] {
        let supported: [String: String] = [
            "20900": "master", "20501": "atmos_plus", "20201": "atmos",
            "4000": "hires", "2000": "flac", "320": "320k", "128": "128k",
        ]
        var result: [LXSourceAudioFormat] = []
        for part in value.split(separator: ";") {
            let fields = part.split(separator: ",").reduce(into: [String: String]()) { values, field in
                let pair = field.split(separator: ":", maxSplits: 1).map(String.init)
                if pair.count == 2 { values[pair[0]] = pair[1] }
            }
            guard let token = fields["bitrate"].flatMap({ supported[$0] }),
                  !result.contains(where: { $0.token == token }) else { continue }
            let size = fields["size"]?.uppercased()
            result.append(LXSourceAudioFormat(token: token, size: size))
        }
        return result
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

    nonisolated private static func decode(_ value: String) -> String {
        let percentDecoded = value.removingPercentEncoding ?? value
        return percentDecoded
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }
}
