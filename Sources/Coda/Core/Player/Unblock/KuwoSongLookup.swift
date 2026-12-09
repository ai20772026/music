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

    func searchPlaylists(keyword: String, page: Int, limit: Int) async throws -> [ProviderPlaylist] {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return [] }
        let data = try await Self.search(keyword, page: page, limit: limit, kind: .playlists)
        return try Self.parsePlaylists(data)
    }

    func searchAlbums(keyword: String, page: Int, limit: Int) async throws -> [ProviderAlbum] {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return [] }
        return try Self.parseAlbums(await Self.search(keyword, page: page, limit: limit, kind: .albums))
    }

    func searchArtists(keyword: String, page: Int, limit: Int) async throws -> [ProviderArtist] {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return [] }
        return try Self.parseArtists(await Self.search(keyword, page: page, limit: limit, kind: .artists))
    }

    func albumSongs(id: String, page: Int = 1, limit: Int = 100) async throws -> [KuwoSongReference] {
        try Self.parseSongs(await Self.albumData(id: id, page: page, limit: limit))
    }

    func playlistSongs(id: String, page: Int = 1, limit: Int = 100) async throws -> [KuwoSongReference] {
        try Self.parseSongs(await Self.playlistData(id: id, page: page, limit: limit))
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
        let root = try rootObject(data)
        let rows = root["abslist"] as? [[String: Any]] ?? root["musiclist"] as? [[String: Any]] ?? []
        return rows.compactMap { item -> KuwoSongReference? in
            guard let rawID = string(item["MUSICRID"]) ?? string(item["musicrid"]) ?? string(item["rid"]) ?? string(item["id"]),
                  let title = string(item["SONGNAME"]) ?? string(item["name"]) ?? string(item["NAME"]) else { return nil }
            let songID = rawID.hasPrefix("MUSIC_") ? String(rawID.dropFirst(6)) : rawID
            let artists = decode(string(item["ARTIST"]) ?? string(item["artist"]) ?? string(item["artistName"]) ?? "").replacingOccurrences(of: "&", with: "、")
            let album = decode(string(item["ALBUM"]) ?? string(item["album"]) ?? string(item["albumName"]) ?? "")
            let duration = number(item["DURATION"] ?? item["duration"])
            let durationMS = duration.isFinite && duration > 0 && duration < Double(Int.max / 1000)
                ? Int(duration * 1000) : 0
            let image = string(item["web_albumpic_short"]) ?? string(item["pic"]) ?? string(item["cover"]) ?? ""
            let cover: String
            if image.hasPrefix("http://") {
                cover = "https://" + String(image.dropFirst("http://".count))
            } else if image.hasPrefix("https://") {
                cover = image
            } else {
                cover = image.isEmpty ? "" : "https://img1.kuwo.cn/star/albumcover/\(image.replacingOccurrences(of: "120/", with: "500/"))"
            }
            let song = KuwoSongReference(
                songID: songID,
                title: decode(title),
                artists: artists,
                album: album,
                albumID: decode(string(item["ALBUMID"]) ?? string(item["albumid"]) ?? string(item["albumId"]) ?? ""),
                durationMS: durationMS,
                coverURL: cover,
                formats: formats(string(item["N_MINFO"]) ?? "")
            )
            return song
        }
    }

    nonisolated static func parsePlaylists(_ data: Data) throws -> [ProviderPlaylist] {
        let root = try rootObject(data)
        let rows = root["abslist"] as? [[String: Any]] ?? []
        return rows.compactMap { item in
            guard let rawID = string(item["playlistid"]) ?? string(item["id"]),
                  let id = Int(rawID),
                  let name = string(item["name"]) else { return nil }
            let image = string(item["pic"]) ?? string(item["img"])
            var playlist = ProviderPlaylist(id: id, name: decode(name), coverURL: image.flatMap { URL(string: $0) },
                                            trackCount: integer(item["songnum"]) ?? 0, source: .kuwo)
            playlist.kuwoPlaylistID = rawID
            return playlist
        }
    }

    nonisolated static func parseAlbums(_ data: Data) throws -> [ProviderAlbum] {
        try entityRows(data).compactMap { item in
            guard let id = string(item["ALBUMID"]) ?? string(item["albumid"]) ?? string(item["albumId"]) ?? string(item["id"]),
                  let name = string(item["ALBUM"]) ?? string(item["album"]) ?? string(item["albumName"]) ?? string(item["name"]) else {
                return nil
            }
            let artist = decode(string(item["ARTIST"]) ?? string(item["artist"]) ?? string(item["artistName"]) ?? "")
            let image = string(item["hts_img"]) ?? string(item["img"]) ?? string(item["web_albumpic_short"])
                ?? string(item["pic"]) ?? string(item["cover"])
            return ProviderAlbum(id: id, name: decode(name), artistName: artist,
                                 coverURL: image.flatMap(imageURL), source: .kuwo,
                                 trackCount: integer(item["SONGNUM"]) ?? integer(item["songnum"]) ?? integer(item["musiccnt"]))
        }
    }

    nonisolated static func parseArtists(_ data: Data) throws -> [ProviderArtist] {
        try entityRows(data).compactMap { item in
            guard let id = string(item["ARTISTID"]) ?? string(item["artistid"]) ?? string(item["artistId"]) ?? string(item["id"]),
                  let name = string(item["ARTIST"]) ?? string(item["artist"]) ?? string(item["artistName"]) ?? string(item["name"]) else {
                return nil
            }
            let image = string(item["hts_PICPATH"]) ?? string(item["PICPATH"])
                ?? string(item["pic"]) ?? string(item["img"]) ?? string(item["avatar"])
            let url = image.flatMap { value -> URL? in
                if value.hasPrefix("http") { return imageURL(value) }
                let base = string(item["BASEPICPATH"]) ?? "https://img1.kuwo.cn/star/starheads/"
                return imageURL(base + value)
            }
            return ProviderArtist(id: id, name: decode(name), coverURL: url, source: .kuwo)
        }
    }

    nonisolated private static func entityRows(_ data: Data) throws -> [[String: Any]] {
        let root = try rootObject(data)
        return root["albumlist"] as? [[String: Any]]
            ?? root["abslist"] as? [[String: Any]]
            ?? root["musiclist"] as? [[String: Any]]
            ?? []
    }

    nonisolated private static func rootObject(_ data: Data) throws -> [String: Any] {
        if let value = try? JSONSerialization.jsonObject(with: data),
           let root = value as? [String: Any] {
            return root
        }
        guard let source = String(data: data, encoding: .utf8) else {
            throw URLError(.cannotParseResponse)
        }
        let normalized = normalizeSingleQuotedStrings(source)
        guard let value = try? JSONSerialization.jsonObject(with: Data(normalized.utf8)),
              let root = value as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return root
    }

    nonisolated private static func normalizeSingleQuotedStrings(_ source: String) -> String {
        var result = ""
        var quote: Character?
        var escaped = false
        for character in source {
            if let activeQuote = quote {
                if escaped {
                    if activeQuote == "'" && character == "'" {
                        result.append(character)
                    } else {
                        result.append("\\")
                        result.append(character)
                    }
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == activeQuote {
                    result.append("\"")
                    quote = nil
                } else if activeQuote == "'" && character == "\"" {
                    result.append("\\")
                    result.append(character)
                } else {
                    result.append(character)
                }
            } else if character == "'" {
                result.append("\"")
                quote = character
            } else if character == "\"" {
                result.append(character)
                quote = character
            } else {
                result.append(character)
            }
        }
        if escaped { result.append("\\") }
        return result
    }

    private enum SearchKind: Equatable { case songs, albums, artists, playlists }

    private static func search(_ keyword: String, page: Int, limit: Int, kind: SearchKind = .songs) async throws -> Data {
        var components = URLComponents(string: "https://search.kuwo.cn/r.s")
        let pageSize = min(max(limit, 1), 50)
        if kind == .playlists {
            components?.queryItems = [
                URLQueryItem(name: "all", value: keyword),
                URLQueryItem(name: "pn", value: String(max(page - 1, 0))),
                URLQueryItem(name: "rn", value: String(pageSize)),
                URLQueryItem(name: "rformat", value: "json"),
                URLQueryItem(name: "encoding", value: "utf8"),
                URLQueryItem(name: "ver", value: "mbox"),
                URLQueryItem(name: "vipver", value: "MUSIC_8.7.7.0_BCS37"),
                URLQueryItem(name: "plat", value: "pc"),
                URLQueryItem(name: "devid", value: "28156413"),
                URLQueryItem(name: "ft", value: "playlist"),
                URLQueryItem(name: "pay", value: "0"),
                URLQueryItem(name: "needliveshow", value: "0"),
            ]
            guard let url = components?.url else { throw URLError(.badURL) }
            return try await fetch(url)
        }
        var queryItems = [
            URLQueryItem(name: "client", value: "kt"),
            URLQueryItem(name: "all", value: keyword),
            URLQueryItem(name: "pn", value: String(max(page - 1, 0))),
            URLQueryItem(name: "rn", value: String(pageSize)),
            URLQueryItem(name: "uid", value: "794762570"),
            URLQueryItem(name: "ver", value: "kwplayer_ar_9.2.2.1"),
            URLQueryItem(name: "vipver", value: "1"),
            URLQueryItem(name: "show_copyright_off", value: "1"),
            URLQueryItem(name: "newver", value: "1"),
            URLQueryItem(name: "cluster", value: "0"),
            URLQueryItem(name: "strategy", value: "2012"),
            URLQueryItem(name: "encoding", value: "utf8"),
            URLQueryItem(name: "rformat", value: "json"),
            URLQueryItem(name: "vermerge", value: "1"),
            URLQueryItem(name: "mobi", value: "1"),
            URLQueryItem(name: "issubtitle", value: "1"),
        ]
        let feature: String
        switch kind {
        case .songs: feature = "music"
        case .albums: feature = "album"
        case .artists: feature = "artist"
        case .playlists: feature = "playlist"
        }
        queryItems.append(URLQueryItem(name: "ft", value: feature))
        if kind == .albums || kind == .artists {
            queryItems.append(URLQueryItem(name: "keyset", value: feature))
            queryItems.append(URLQueryItem(name: "plat", value: "pc"))
        }
        components?.queryItems = queryItems
        guard let url = components?.url else { throw URLError(.badURL) }
        return try await fetch(url)
    }

    private static func albumData(id: String, page: Int, limit: Int) async throws -> Data {
        var components = URLComponents(string: "https://search.kuwo.cn/r.s")
        components?.queryItems = [
            URLQueryItem(name: "stype", value: "albuminfo"),
            URLQueryItem(name: "albumid", value: id),
            URLQueryItem(name: "pn", value: String(max(page - 1, 0))),
            URLQueryItem(name: "rn", value: String(min(max(limit, 1), 100))),
            URLQueryItem(name: "show_copyright_off", value: "0"),
            URLQueryItem(name: "encoding", value: "utf"),
            URLQueryItem(name: "vipver", value: "MUSIC_9.1.0"),
        ]
        guard let url = components?.url else { throw URLError(.badURL) }
        return try await fetch(url)
    }

    private static func playlistData(id: String, page: Int, limit: Int) async throws -> Data {
        var components = URLComponents(string: "https://nplserver.kuwo.cn/pl.svc")
        components?.queryItems = [
            URLQueryItem(name: "op", value: "getlistinfo"),
            URLQueryItem(name: "pid", value: id),
            URLQueryItem(name: "pn", value: String(max(page - 1, 0))),
            URLQueryItem(name: "rn", value: String(min(max(limit, 1), 100))),
            URLQueryItem(name: "encode", value: "utf8"),
            URLQueryItem(name: "keyset", value: "pl2012"),
            URLQueryItem(name: "identity", value: "kuwo"),
            URLQueryItem(name: "pcmp4", value: "1"),
            URLQueryItem(name: "newver", value: "1"),
        ]
        guard let url = components?.url else { throw URLError(.badURL) }
        return try await fetch(url)
    }

    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    nonisolated private static func integer(_ value: Any?) -> Int? {
        guard let raw = string(value) else { return nil }
        return Int(raw)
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

    nonisolated private static func imageURL(_ value: String) -> URL? {
        if value.hasPrefix("http://") {
            return URL(string: "https://" + String(value.dropFirst("http://".count)))
        }
        if value.hasPrefix("https://") { return URL(string: value) }
        guard !value.isEmpty else { return nil }
        return URL(string: "https://img1.kuwo.cn/star/albumcover/\(value.replacingOccurrences(of: "120/", with: "500/"))")
    }

    nonisolated private static func decode(_ value: String) -> String {
        let percentDecoded = value.removingPercentEncoding ?? value
        return percentDecoded
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }
}
