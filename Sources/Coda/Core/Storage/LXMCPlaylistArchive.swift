import CodaGzip
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct LXMCTrackReference: Equatable, Sendable {
    let name: String
    let singer: String
    let id: String?
    let source: String?
    let durationMS: Int?
    let meta: LXMCTrackMetadata

    init(
        name: String,
        singer: String,
        id: String? = nil,
        source: String? = nil,
        durationMS: Int? = nil,
        meta: LXMCTrackMetadata = LXMCTrackMetadata()
    ) {
        self.name = name
        self.singer = singer
        self.id = id
        self.source = source
        self.durationMS = durationMS
        self.meta = meta
    }

    func matches(_ track: Track) -> Bool {
        let wantedName = Self.normalized(name)
        guard !wantedName.isEmpty else { return false }
        let candidateNames = [track.name] + track.alias + track.transNames
        guard candidateNames.contains(where: { Self.normalized($0) == wantedName }) else { return false }

        let wantedArtists = singer
            .components(separatedBy: CharacterSet(charactersIn: "/、,，;；&|"))
            .map(Self.normalized)
            .filter { !$0.isEmpty }
        guard !wantedArtists.isEmpty else { return false }
        return track.artists.contains { artist in
            let candidate = Self.normalized(artist.name)
            return wantedArtists.contains { $0 == candidate || $0.contains(candidate) || candidate.contains($0) }
        }
    }

    var localFavoriteTrack: Track? {
        localFavoriteTrack(matchedSongs: [])
    }

    func localFavoriteTrack(matchedSongs: [ProviderSong]) -> Track? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, hasCompleteInformation else { return nil }
        let artists = singer
            .components(separatedBy: CharacterSet(charactersIn: "/、,，;；&|"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { ArtistRef(id: 0, name: $0) }
        let album = AlbumRef(id: 0, name: meta.albumName ?? "", picUrl: meta.picURL)
        let matches = matchedSongs.reduce(into: [ProviderSong]()) { result, song in
            guard !result.contains(where: { $0.source == song.source }) else { return }
            result.append(song)
        }
        if let song = matches.first(where: { $0.fee == 0 }) ?? matches.first {
            let orderedMatches = [song] + matches.filter { $0.source != song.source }
            return Track(
                id: song.id,
                song: song,
                artists: artists,
                album: album,
                localID: localIdentity,
                localSourceMatches: orderedMatches
            )
        }
        return Track(
            localID: localIdentity,
            name: title,
            artists: artists,
            album: album,
            durationMS: durationMS ?? 0
        )
    }

    private var hasCompleteInformation: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!singer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || sourceIdentifier != nil)
    }

    private var sourceIdentifier: String? {
        [id, meta.songID, meta.id, meta.hash, meta.strMediaMid]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && $0.lowercased() != "local:" }
    }

    private var localIdentity: String {
        let source = source?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "unknown"
        let sourceID = sourceIdentifier
        if source == "local", let sourceID {
            let localID = sourceID.lowercased().hasPrefix("local:")
                ? String(sourceID.dropFirst("local:".count))
                : sourceID
            if !localID.isEmpty { return localID }
        }
        let artist = Self.normalized(singer)
        if artist.isEmpty, let sourceID { return "\(source):\(sourceID)" }
        return [
            Self.normalized(name),
            artist,
            Self.normalized(meta.albumName ?? "")
        ].joined(separator: ":")
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }

}

struct LXMCTrackMetadata: Equatable, Sendable {
    let id: String?
    let songID: String?
    let hash: String?
    let strMediaMid: String?
    let picURL: String?
    let albumName: String?

    init(
        id: String? = nil,
        songID: String? = nil,
        hash: String? = nil,
        strMediaMid: String? = nil,
        picURL: String? = nil,
        albumName: String? = nil
    ) {
        self.id = id
        self.songID = songID
        self.hash = hash
        self.strMediaMid = strMediaMid
        self.picURL = picURL
        self.albumName = albumName
    }
}

struct LXMCPlaylistContents: Equatable, Sendable {
    let name: String?
    let tracks: [LXMCTrackReference]
}

enum LXMCPlaylistArchiveError: LocalizedError {
    case invalidFile
    case unsupportedFormat(String)
    case emptyPlaylist
    case tooManyTracks
    case fileTooLarge
    case compressionFailed

    var errorDescription: String? {
        switch self {
        case .invalidFile: return "LXMC 文件无效或已损坏"
        case .unsupportedFormat(let type): return "不支持的洛雪歌单格式：\(type)"
        case .emptyPlaylist: return "洛雪歌单中没有可导入的歌曲"
        case .tooManyTracks: return "歌单歌曲数量超出导入上限"
        case .fileTooLarge: return "LXMC 文件过大"
        case .compressionFailed: return "无法生成 LXMC 文件"
        }
    }
}

enum LXMCPlaylistArchive {
    private static let maximumArchiveSize = 32 * 1024 * 1024
    private static let maximumJSONSize = 64 * 1024 * 1024
    private static let maximumTrackCount = 5_000

    static func decode(fileAt url: URL) throws -> [LXMCTrackReference] {
        try decodeContents(fileAt: url).tracks
    }

    static func decodeContents(fileAt url: URL) throws -> LXMCPlaylistContents {
        let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        if let fileSize, fileSize > maximumArchiveSize {
            throw LXMCPlaylistArchiveError.fileTooLarge
        }
        return try decodeContents(Data(contentsOf: url, options: .mappedIfSafe))
    }

    static func decode(_ fileData: Data) throws -> [LXMCTrackReference] {
        try decodeContents(fileData).tracks
    }

    static func decodeContents(_ fileData: Data) throws -> LXMCPlaylistContents {
        guard !fileData.isEmpty, fileData.count <= maximumArchiveSize else {
            throw fileData.isEmpty ? LXMCPlaylistArchiveError.invalidFile : .fileTooLarge
        }
        let jsonData = try unpack(fileData)
        guard let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let type = root["type"] as? String else {
            throw LXMCPlaylistArchiveError.invalidFile
        }

        let playlists: [[String: Any]]
        switch type {
        case "playListPart_v2", "playListPart":
            guard let playlist = root["data"] as? [String: Any] else {
                throw LXMCPlaylistArchiveError.invalidFile
            }
            playlists = [playlist]
        case "playList_v2", "playList":
            guard let values = root["data"] as? [[String: Any]] else {
                throw LXMCPlaylistArchiveError.invalidFile
            }
            playlists = values
        case "playlist":
            guard let playlist = root["data"] as? [String: Any] else {
                throw LXMCPlaylistArchiveError.invalidFile
            }
            playlists = [playlist]
        default:
            throw LXMCPlaylistArchiveError.unsupportedFormat(type)
        }

        var tracks: [LXMCTrackReference] = []
        var playlistName: String?
        for playlist in playlists {
            if playlistName == nil, let name = playlist["name"] as? String {
                let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedName.isEmpty { playlistName = trimmedName }
            }
            guard let entries = playlist["list"] as? [[String: Any]] else {
                throw LXMCPlaylistArchiveError.invalidFile
            }
            guard entries.count <= maximumTrackCount - tracks.count else {
                throw LXMCPlaylistArchiveError.tooManyTracks
            }
            tracks.append(contentsOf: entries.compactMap { entry in
                guard let name = entry["name"] as? String,
                      !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                let metadata = entry["meta"] as? [String: Any] ?? [:]
                let album = entry["album"] as? [String: Any]
                let artists = (entry["artists"] as? [[String: Any]])?
                    .compactMap { stringValue($0["name"]) }
                    .joined(separator: " / ")
                let singer = stringValue(entry["singer"]) ?? stringValue(entry["artist"]) ?? artists ?? ""
                return LXMCTrackReference(
                    name: name,
                    singer: singer,
                    id: stringValue(entry["id"]),
                    source: entry["source"] as? String,
                    durationMS: durationMilliseconds(entry["interval"]) ?? durationMilliseconds(entry["duration"]),
                    meta: LXMCTrackMetadata(
                        id: stringValue(metadata["id"]),
                        songID: stringValue(metadata["songId"]),
                        hash: stringValue(metadata["hash"]),
                        strMediaMid: stringValue(metadata["strMediaMid"]),
                        picURL: stringValue(metadata["picUrl"]) ?? stringValue(entry["picUrl"])
                            ?? stringValue(album?["picUrl"]),
                        albumName: stringValue(metadata["albumName"]) ?? stringValue(album?["name"])
                            ?? stringValue(entry["album"])
                    )
                )
            })
        }
        guard !tracks.isEmpty else { throw LXMCPlaylistArchiveError.emptyPlaylist }
        return LXMCPlaylistContents(name: playlistName, tracks: tracks)
    }

    static func encode(playlistID: Int, name: String, tracks: [Track]) throws -> Data {
        guard tracks.count <= maximumTrackCount else { throw LXMCPlaylistArchiveError.tooManyTracks }
        let list = tracks.map(exportTrack)
        let payload: [String: Any] = [
            "type": "playListPart_v2",
            "data": [
                "id": String(playlistID),
                "name": name,
                "list": list,
            ],
        ]
        let jsonData: Data
        do {
            jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        } catch {
            throw LXMCPlaylistArchiveError.compressionFailed
        }
        guard jsonData.count <= maximumJSONSize else { throw LXMCPlaylistArchiveError.fileTooLarge }

        let capacity = min(jsonData.count + jsonData.count / 1_000 + 128, maximumArchiveSize)
        var archive = Data(count: capacity)
        var written = 0
        let status = jsonData.withUnsafeBytes { source in
            archive.withUnsafeMutableBytes { destination in
                coda_gzip_compress(
                    source.bindMemory(to: UInt8.self).baseAddress,
                    source.count,
                    destination.bindMemory(to: UInt8.self).baseAddress,
                    destination.count,
                    &written
                )
            }
        }
        guard status == 0, written > 0 else { throw LXMCPlaylistArchiveError.compressionFailed }
        archive.removeSubrange(written..<archive.count)
        return archive
    }

    static func filename(for playlistName: String) -> String {
        let safeName = playlistName
            .components(separatedBy: CharacterSet(charactersIn: "\\/:*?\"<>|"))
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "lx_list_part_\(safeName.isEmpty ? "playlist" : safeName)"
    }

    static func neteaseTrackID(for reference: LXMCTrackReference) -> Int? {
        guard let source = reference.source?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              source == "wy" || source == "netease" else { return nil }
        for value in [reference.id, reference.meta.songID, reference.meta.id].compactMap({ $0 }) {
            guard !value.lowercased().hasPrefix("local:"),
                  let id = Int(value), id > 0 else { continue }
            return id
        }
        return nil
    }

    static func isLocalTrack(_ reference: LXMCTrackReference) -> Bool {
        reference.source?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "local"
            || reference.id?.lowercased().hasPrefix("local:") == true
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let value = value as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let value = value as? NSNumber {
            return value.stringValue
        }
        return nil
    }

    private static func durationMilliseconds(_ value: Any?) -> Int? {
        if let number = value as? NSNumber {
            let value = number.doubleValue
            let milliseconds = value > 10_000 ? value : value * 1_000
            guard milliseconds.isFinite, milliseconds >= 0, milliseconds < Double(Int.max) else { return nil }
            return Int(milliseconds.rounded())
        }
        guard let raw = value as? String else { return nil }
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        if (2...3).contains(parts.count),
           let last = Double(String(parts.last ?? "")),
           last >= 0 {
            let leading = parts.dropLast().compactMap { Int($0) }
            guard leading.count == parts.count - 1, leading.allSatisfy({ $0 >= 0 }) else { return nil }
            let seconds = leading.reduce(0.0) { $0 * 60 + Double($1) } * 60 + last
            let milliseconds = seconds * 1_000
            guard milliseconds.isFinite, milliseconds < Double(Int.max) else { return nil }
            return Int(milliseconds.rounded())
        }
        guard let number = Double(raw), number.isFinite, number >= 0 else { return nil }
        let milliseconds = number > 10_000 ? number : number * 1_000
        guard milliseconds < Double(Int.max) else { return nil }
        return Int(milliseconds.rounded())
    }

    private static func unpack(_ data: Data) throws -> Data {
        guard data.count >= 2, data[data.startIndex] == 0x1f, data[data.startIndex + 1] == 0x8b else {
            guard data.count <= maximumJSONSize else { throw LXMCPlaylistArchiveError.fileTooLarge }
            return data
        }
        guard data.count >= 18 else { throw LXMCPlaylistArchiveError.invalidFile }
        let trailer = Array(data.suffix(4))
        let expectedSize = Int(
            UInt32(trailer[0])
                | UInt32(trailer[1]) << 8
                | UInt32(trailer[2]) << 16
                | UInt32(trailer[3]) << 24
        )
        guard expectedSize > 0 else { throw LXMCPlaylistArchiveError.invalidFile }
        guard expectedSize <= maximumJSONSize else { throw LXMCPlaylistArchiveError.fileTooLarge }

        var output = Data(count: expectedSize)
        var written = 0
        let status = data.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { destination in
                coda_gzip_decompress(
                    source.bindMemory(to: UInt8.self).baseAddress,
                    source.count,
                    destination.bindMemory(to: UInt8.self).baseAddress,
                    destination.count,
                    &written
                )
            }
        }
        guard status == 0, written == expectedSize else { throw LXMCPlaylistArchiveError.invalidFile }
        return output
    }

    private static func exportTrack(_ track: Track) -> [String: Any] {
        var source = "wy"
        var songID = String(track.id)
        var metadata: [String: Any] = [
            "songId": songID,
            "albumName": track.album.name,
            "qualitys": [String](),
            "_qualitys": [String: Any](),
        ]
        if let localID = track.localID {
            source = "local"
            songID = "local:\(localID)"
            metadata["id"] = songID
        }
        if let coverURL = track.platformSong?.coverURL {
            metadata["picUrl"] = coverURL.absoluteString
        } else if let coverURL = track.album.picUrl {
            metadata["picUrl"] = coverURL
        }

        if let song = track.platformSong {
            switch song.source {
            case .netease:
                source = "wy"
                songID = String(song.id)
            case .qq:
                if let mid = song.qqMid {
                    source = "tx"
                    songID = String(song.id)
                    metadata["strMediaMid"] = mid
                    metadata["id"] = song.id
                    if let albumMid = song.qqAlbumMID { metadata["albumMid"] = albumMid }
                }
            case .kugou:
                if let hash = song.kugouHash {
                    source = "kg"
                    songID = hash
                    metadata["hash"] = hash
                    if let albumAudioID = song.kugouAlbumAudioId { metadata["albumAudioId"] = albumAudioID }
                }
            case .migu:
                source = "mg"
                songID = song.migu?.songID ?? String(song.id)
                metadata["songmid"] = song.migu?.songID
                metadata["copyrightId"] = song.migu?.copyrightID
            case .qishui, .bodian, .bilibili:
                source = song.source.rawValue
                songID = String(song.id)
            }
        }
        metadata["songId"] = songID
        let seconds = max(0, Int(track.duration.rounded()))
        return [
            "id": songID,
            "name": track.name,
            "singer": track.artistNames,
            "source": source,
            "interval": String(format: "%02d:%02d", seconds / 60, seconds % 60),
            "meta": metadata,
        ]
    }
}

struct LXMCImportSummary: Sendable {
    let imported: Int
    let localOnly: Int
    let skippedIncomplete: Int
    let failedProviders: [MusicProvider]
}

enum LXMCPlaylistImportError: LocalizedError {
    case noCompleteTracks

    var errorDescription: String? {
        switch self {
        case .noCompleteTracks:
            return "清单中没有可识别的完整歌曲信息"
        }
    }
}

enum LXMCPlaylistImporter {
    private struct SearchResult: Sendable {
        let provider: MusicProvider
        let song: ProviderSong?
        let failed: Bool
    }

    @MainActor
    static func addToLocalFavorites(
        _ tracks: [LXMCTrackReference],
        store: LocalFavoritesStore,
        providers: [MusicProvider] = MusicProvider.allCases.filter { $0.supports(.searchSongs) },
        search: @escaping AggregateSearch.Fetch = AggregateSearch.request,
        progress: @escaping @MainActor (Int, Int) -> Void
    ) async throws -> LXMCImportSummary {
        var localTracks: [Track] = []
        var failedProviders = Set<MusicProvider>()
        for (index, reference) in tracks.enumerated() {
            if let baseTrack = reference.localFavoriteTrack {
                let keyword = [reference.name, reference.singer]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                let results: [SearchResult]
                if reference.singer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    results = []
                } else {
                    results = await withTaskGroup(of: SearchResult.self) { group in
                        for provider in providers {
                            group.addTask { @MainActor in
                                do {
                                    let result = try await search(provider, keyword, .songs, 30, 0)
                                    let song = (result.songs ?? []).first(where: reference.matches)?.platformSong
                                    return SearchResult(provider: provider, song: song, failed: false)
                                } catch is CancellationError {
                                    return SearchResult(provider: provider, song: nil, failed: false)
                                } catch {
                                    return SearchResult(provider: provider, song: nil, failed: true)
                                }
                            }
                        }

                        var completed: [SearchResult] = []
                        for await result in group { completed.append(result) }
                        return completed
                    }
                }
                failedProviders.formUnion(results.filter(\.failed).map(\.provider))
                let matchedSongs = results.sorted {
                    (providers.firstIndex(of: $0.provider) ?? providers.endIndex)
                        < (providers.firstIndex(of: $1.provider) ?? providers.endIndex)
                }.compactMap(\.song)
                if let track = reference.localFavoriteTrack(matchedSongs: matchedSongs) {
                    localTracks.append(track)
                } else {
                    localTracks.append(baseTrack)
                }
            }
            progress(index + 1, tracks.count)
        }
        guard !localTracks.isEmpty else { throw LXMCPlaylistImportError.noCompleteTracks }
        try store.add(contentsOf: localTracks)
        return LXMCImportSummary(
            imported: localTracks.count,
            localOnly: localTracks.filter(\.isLocalOnly).count,
            skippedIncomplete: tracks.count - localTracks.count,
            failedProviders: providers.filter { failedProviders.contains($0) }
        )
    }
}

extension UTType {
    static var lxmc: UTType { UTType(filenameExtension: "lxmc", conformingTo: .data) ?? .data }
}

struct LXMCFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.lxmc] }
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
