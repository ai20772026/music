import CodaGzip
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct LXMCTrackReference: Equatable, Sendable {
    let name: String
    let singer: String
    let id: String?
    let source: String?
    let meta: LXMCTrackMetadata

    init(
        name: String,
        singer: String,
        id: String? = nil,
        source: String? = nil,
        meta: LXMCTrackMetadata = LXMCTrackMetadata()
    ) {
        self.name = name
        self.singer = singer
        self.id = id
        self.source = source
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
        guard !wantedArtists.isEmpty else { return true }
        return track.artists.contains { artist in
            let candidate = Self.normalized(artist.name)
            return wantedArtists.contains { $0 == candidate || $0.contains(candidate) || candidate.contains($0) }
        }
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

    init(
        id: String? = nil,
        songID: String? = nil,
        hash: String? = nil,
        strMediaMid: String? = nil,
        picURL: String? = nil
    ) {
        self.id = id
        self.songID = songID
        self.hash = hash
        self.strMediaMid = strMediaMid
        self.picURL = picURL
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
                return LXMCTrackReference(
                    name: name,
                    singer: entry["singer"] as? String ?? "",
                    id: stringValue(entry["id"]),
                    source: entry["source"] as? String,
                    meta: LXMCTrackMetadata(
                        id: stringValue(metadata["id"]),
                        songID: stringValue(metadata["songId"]),
                        hash: stringValue(metadata["hash"]),
                        strMediaMid: stringValue(metadata["strMediaMid"]),
                        picURL: stringValue(metadata["picUrl"])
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
            case .qishui, .bodian, .bilibili:
                break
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
    let matched: Int
    let added: Int
    let unmatched: Int
    let searchFailures: Int
}

enum LXMCPlaylistImportError: LocalizedError {
    case unsupportedProvider
    case addFailed(added: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .unsupportedProvider:
            return "当前音乐平台不支持向此歌单添加歌曲"
        case .addFailed(let added, let message):
            return "添加歌曲时中断，已成功加入 \(added) 首：\(message)"
        }
    }
}

enum LXMCPlaylistImporter {
    private struct MatchResult: Sendable {
        let index: Int
        let trackID: Int?
        let searchFailed: Bool
    }

    @MainActor
    static func add(
        _ tracks: [LXMCTrackReference],
        playlistID: Int,
        provider: MusicProvider,
        existingTrackIDs: Set<Int>,
        progress: @escaping @MainActor (Int, Int) -> Void
    ) async throws -> LXMCImportSummary {
        guard provider.supports(.playlistTrackAddition) else {
            throw LXMCPlaylistImportError.unsupportedProvider
        }

        let results = try await MusicProviderContext.scope(provider) {
            try await resolve(tracks, progress: progress)
        }
        let ordered = results.sorted { $0.index < $1.index }
        let matchedIDs = ordered.compactMap(\.trackID)
        var seen = existingTrackIDs
        let idsToAdd = matchedIDs.filter { seen.insert($0).inserted }

        var added = 0
        for start in stride(from: 0, to: idsToAdd.count, by: 50) {
            let batch = Array(idsToAdd.dropFirst(start).prefix(50))
            do {
                try await MusicProviderContext.scope(provider) {
                    try await NeteaseAPI.playlistTracks(op: "add", playlistID: playlistID, trackIDs: batch)
                }
                added += batch.count
            } catch {
                throw LXMCPlaylistImportError.addFailed(added: added, message: error.localizedDescription)
            }
        }

        return LXMCImportSummary(
            matched: matchedIDs.count,
            added: added,
            unmatched: ordered.filter { $0.trackID == nil }.count,
            searchFailures: ordered.filter(\.searchFailed).count
        )
    }

    private static func resolve(
        _ tracks: [LXMCTrackReference],
        progress: @escaping @MainActor (Int, Int) -> Void
    ) async throws -> [MatchResult] {
        try await withThrowingTaskGroup(of: MatchResult.self) { group in
            var nextIndex = 0
            let initialCount = min(4, tracks.count)
            while nextIndex < initialCount {
                let index = nextIndex
                let reference = tracks[index]
                group.addTask { try await resolve(reference, index: index) }
                nextIndex += 1
            }

            var results: [MatchResult] = []
            while let result = try await group.next() {
                results.append(result)
                await progress(results.count, tracks.count)
                if nextIndex < tracks.count {
                    let index = nextIndex
                    let reference = tracks[index]
                    group.addTask { try await resolve(reference, index: index) }
                    nextIndex += 1
                }
            }
            return results
        }
    }

    private static func resolve(_ reference: LXMCTrackReference, index: Int) async throws -> MatchResult {
        try Task.checkCancellation()
        if LXMCPlaylistArchive.isLocalTrack(reference) {
            return MatchResult(index: index, trackID: nil, searchFailed: false)
        }
        if let trackID = LXMCPlaylistArchive.neteaseTrackID(for: reference) {
            return MatchResult(index: index, trackID: trackID, searchFailed: false)
        }
        let keyword = reference.singer.isEmpty ? reference.name : "\(reference.name) \(reference.singer)"
        do {
            let response = try await NeteaseAPI.search(keyword, type: .songs, limit: 10, offset: 0)
            let match = response.songs?.first(where: reference.matches)
            return MatchResult(index: index, trackID: match?.id, searchFailed: false)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return MatchResult(index: index, trackID: nil, searchFailed: true)
        }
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
