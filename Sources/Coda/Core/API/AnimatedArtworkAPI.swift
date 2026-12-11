import Foundation
import OSLog

struct AnimatedArtworkResult: Codable, Equatable {
    let url: URL?
    let urlTall: URL?

    enum CodingKeys: String, CodingKey {
        case url
        case urlTall = "url_tall"
    }

    var squareURL: URL? { url }
    var tallURL: URL? { urlTall }
    var preferredURL: URL? { urlTall ?? url }
}

enum AnimatedArtworkAPIError: LocalizedError {
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .httpStatus(let statusCode):
            return "动态封面服务返回 HTTP \(statusCode)"
        }
    }
}

@MainActor
final class AnimatedArtworkAPI {
    static let shared = AnimatedArtworkAPI()

    private struct CacheEntry: Codable {
        let expiresAt: Date
        let result: AnimatedArtworkResult?
    }

    private struct SearchKey: Codable, Hashable {
        let artist: String
        let album: String
        let title: String?
        let lookupType: String?

        init(artist: String, album: String, title: String?, lookupType: String? = nil) {
            self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.album = album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let normalizedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.title = normalizedTitle?.isEmpty == false ? normalizedTitle : nil
            self.lookupType = lookupType
        }
    }

    private struct AppleMusicSongSearchResponse: Decodable {
        let results: [AppleMusicSongSearchResult]
    }

    private struct AppleMusicSongSearchResult: Decodable {
        let artistName: String?
        let trackName: String?
        let collectionName: String?
        let collectionViewUrl: String?
        let trackViewUrl: String?
    }

    private struct PersistedCacheEntry: Codable {
        let key: SearchKey
        let entry: CacheEntry
    }

    private static let cacheDefaultsKey = "animatedArtwork.searchCache"

    private let session: URLSession
    private let defaults: UserDefaults
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Coda", category: "AnimatedArtwork")
    private let tidalProvider: TidalMotionArtworkProvider
    private var cache: [SearchKey: CacheEntry] = [:]

    init(session: URLSession = .shared, defaults: UserDefaults = .standard) {
        self.session = session
        self.defaults = defaults
        tidalProvider = TidalMotionArtworkProvider(session: session)
        restoreCache()
    }

    func searchMotionArtwork(
        artist: String,
        title: String,
        album: String?,
        forceRefresh: Bool = false
    ) async throws -> AnimatedArtworkResult? {
        let requestedAlbum = album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let appleAlbum = requestedAlbum.isEmpty ? title : requestedAlbum
        let key = SearchKey(artist: artist, album: requestedAlbum, title: title, lookupType: "motion")
        if !forceRefresh, let entry = cache[key], entry.expiresAt > Date() {
            return entry.result
        }

        var result: AnimatedArtworkResult?
        var lookupFailed = false
        do {
            result = try await searchBySong(
                artist: artist, title: title, album: requestedAlbum, forceRefresh: forceRefresh
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            lookupFailed = true
            logger.error("Apple song motion-art lookup failed: \(error.localizedDescription, privacy: .public)")
        }

        if result?.preferredURL == nil {
            do {
                result = try await search(
                    artist: artist,
                    album: appleAlbum,
                    title: title,
                    forceRefresh: forceRefresh
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                lookupFailed = true
                logger.error("Apple album motion-art lookup failed: \(error.localizedDescription, privacy: .public)")
            }
        }

        if result?.preferredURL == nil {
            do {
                result = try await tidalProvider.search(
                    artist: artist,
                    title: title,
                    album: requestedAlbum.isEmpty ? nil : requestedAlbum
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                lookupFailed = true
                logger.error("Tidal motion-art lookup failed: \(error.localizedDescription, privacy: .public)")
            }
        }

        if result?.preferredURL != nil || !lookupFailed {
            cache[key] = CacheEntry(
                expiresAt: Date().addingTimeInterval(result?.preferredURL == nil ? 30 * 60 : 12 * 60 * 60),
                result: result
            )
            persistCache()
        }
        return result
    }

    func search(
        artist: String,
        album: String,
        title: String? = nil,
        forceRefresh: Bool = false
    ) async throws -> AnimatedArtworkResult? {
        let key = SearchKey(artist: artist, album: album, title: title)
        if !forceRefresh, let entry = cache[key], entry.expiresAt > Date() {
            return entry.result
        }

        let url = try Self.makeSearchURL(artist: artist, album: album, title: title)
        var request = URLRequest(
            url: url,
            cachePolicy: forceRefresh ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy,
            timeoutInterval: 20
        )
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if forceRefresh {
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        }

        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        if response.statusCode == 404 {
            cache[key] = CacheEntry(expiresAt: Date().addingTimeInterval(30 * 60), result: nil)
            return nil
        }
        guard (200..<300).contains(response.statusCode) else {
            throw AnimatedArtworkAPIError.httpStatus(response.statusCode)
        }

        let result = try JSONDecoder().decode(AnimatedArtworkResult.self, from: data)
        cache[key] = CacheEntry(expiresAt: Date().addingTimeInterval(12 * 60 * 60), result: result)
        persistCache()
        return result
    }

    func searchBySong(
        artist: String,
        title: String,
        album: String? = nil,
        forceRefresh: Bool = false
    ) async throws -> AnimatedArtworkResult? {
        let requestedAlbum = album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = SearchKey(artist: artist, album: requestedAlbum, title: title, lookupType: "song")
        if !forceRefresh, let entry = cache[key], entry.expiresAt > Date() {
            return entry.result
        }

        let searchURL = try Self.makeSongSearchURL(artist: artist, title: title, album: requestedAlbum)
        var searchRequest = URLRequest(
            url: searchURL,
            cachePolicy: forceRefresh ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy,
            timeoutInterval: 20
        )
        searchRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        if forceRefresh {
            searchRequest.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        }

        let (searchData, searchResponse) = try await session.data(for: searchRequest)
        guard let searchResponse = searchResponse as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200..<300).contains(searchResponse.statusCode) else {
            throw AnimatedArtworkAPIError.httpStatus(searchResponse.statusCode)
        }

        let searchResults = try JSONDecoder().decode(AppleMusicSongSearchResponse.self, from: searchData)
        guard let appleMusicURL = Self.matchingAlbumURL(
            in: searchResults.results,
            artist: artist,
            title: title,
            album: requestedAlbum
        ) else {
            cache[key] = CacheEntry(expiresAt: Date().addingTimeInterval(30 * 60), result: nil)
            return nil
        }

        let artworkURL = try Self.makeURLSearchURL(appleMusicURL: appleMusicURL)
        var artworkRequest = URLRequest(
            url: artworkURL,
            cachePolicy: forceRefresh ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy,
            timeoutInterval: 20
        )
        artworkRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        if forceRefresh {
            artworkRequest.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        }

        let (data, response) = try await session.data(for: artworkRequest)
        guard let response = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        if response.statusCode == 404 {
            cache[key] = CacheEntry(expiresAt: Date().addingTimeInterval(30 * 60), result: nil)
            return nil
        }
        guard (200..<300).contains(response.statusCode) else {
            throw AnimatedArtworkAPIError.httpStatus(response.statusCode)
        }

        let result = try JSONDecoder().decode(AnimatedArtworkResult.self, from: data)
        cache[key] = CacheEntry(expiresAt: Date().addingTimeInterval(12 * 60 * 60), result: result)
        persistCache()
        return result
    }

    private func restoreCache() {
        guard let data = defaults.data(forKey: Self.cacheDefaultsKey) else { return }
        do {
            let entries = try JSONDecoder().decode([PersistedCacheEntry].self, from: data)
            let now = Date()
            for entry in entries where entry.entry.expiresAt > now && entry.entry.result?.preferredURL != nil {
                cache[entry.key] = entry.entry
            }
        } catch {
            logger.error("Could not restore animated artwork cache: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func persistCache() {
        let entries = cache.compactMap { key, entry -> PersistedCacheEntry? in
            guard entry.expiresAt > Date(), entry.result?.preferredURL != nil else { return nil }
            return PersistedCacheEntry(key: key, entry: entry)
        }
        do {
            defaults.set(try JSONEncoder().encode(entries), forKey: Self.cacheDefaultsKey)
        } catch {
            logger.error("Could not persist animated artwork cache: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func makeSearchURL(artist: String, album: String, title: String? = nil) throws -> URL {
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAlbum = album.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedArtist.isEmpty, !trimmedAlbum.isEmpty else {
            throw URLError(.badURL)
        }
        guard var components = URLComponents(string: "https://artwork.m8tec.top/api/v1/artwork/search") else {
            throw URLError(.badURL)
        }

        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        components.queryItems = [
            URLQueryItem(name: "artist", value: trimmedArtist),
            URLQueryItem(name: "album", value: trimmedAlbum)
        ]
        if let trimmedTitle, !trimmedTitle.isEmpty {
            components.queryItems?.append(URLQueryItem(name: "title", value: trimmedTitle))
        }
        guard let url = components.url else { throw URLError(.badURL) }
        return url
    }

    static func preferredPortraitVariantURL(in manifest: String, baseURL: URL) -> URL? {
        struct Variant {
            let url: URL
            let width: Int
            let height: Int
            let bandwidth: Int
        }

        let lines = manifest.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var variants: [Variant] = []
        for index in lines.indices where lines[index].hasPrefix("#EXT-X-STREAM-INF:") {
            let attributes = lines[index]
                .dropFirst("#EXT-X-STREAM-INF:".count)
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let resolutionAttribute = attributes.first(where: { $0.hasPrefix("RESOLUTION=") }) else {
                continue
            }
            let resolution = resolutionAttribute.dropFirst("RESOLUTION=".count)
            guard let separator = resolution.firstIndex(of: "x"),
                  let width = Int(resolution[..<separator]),
                  let height = Int(resolution[resolution.index(after: separator)...]),
                  width > 0, height > 0, width <= 16_384, height <= 16_384 else { continue }
            let bandwidth = attributes.first(where: { $0.hasPrefix("BANDWIDTH=") })
                .flatMap { Int($0.dropFirst("BANDWIDTH=".count)) } ?? 0
            let uriIndex = lines.index(after: index)
            guard uriIndex < lines.endIndex,
                  !lines[uriIndex].hasPrefix("#"),
                  let url = URL(string: lines[uriIndex], relativeTo: baseURL)?.absoluteURL else {
                continue
            }
            variants.append(Variant(url: url, width: width, height: height, bandwidth: bandwidth))
        }

        let portraitVariants = variants.filter { $0.height > $0.width }
        let candidates = portraitVariants.isEmpty ? variants : portraitVariants
        let withinTarget = candidates.filter { $0.width <= 2048 && $0.height <= 2732 }
        guard !withinTarget.isEmpty else { return nil }
        let preferredVariant = withinTarget.max {
            let leftPixels = $0.width * $0.height
            let rightPixels = $1.width * $1.height
            return leftPixels == rightPixels
                ? $0.bandwidth < $1.bandwidth
                : leftPixels < rightPixels
        }
        return preferredVariant?.url
    }

    static func makeSongSearchURL(artist: String, title: String, album: String? = nil) throws -> URL {
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAlbum = album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedArtist.isEmpty, !trimmedTitle.isEmpty else {
            throw URLError(.badURL)
        }
        guard var components = URLComponents(string: "https://itunes.apple.com/search") else {
            throw URLError(.badURL)
        }

        let searchTerms = [trimmedTitle, trimmedAlbum, trimmedArtist].filter { !$0.isEmpty }
        components.queryItems = [
            URLQueryItem(name: "term", value: searchTerms.joined(separator: " ")),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "10")
        ]
        guard let url = components.url else { throw URLError(.badURL) }
        return url
    }

    static func makeURLSearchURL(appleMusicURL: URL) throws -> URL {
        guard appleMusicURL.scheme?.lowercased() == "https",
              appleMusicURL.host?.lowercased() == "music.apple.com",
              appleMusicURL.pathComponents.contains("album") else {
            throw URLError(.badURL)
        }
        guard var components = URLComponents(string: "https://artwork.m8tec.top/api/v1/artwork/url") else {
            throw URLError(.badURL)
        }

        components.queryItems = [URLQueryItem(name: "url", value: appleMusicURL.absoluteString)]
        guard let url = components.url else { throw URLError(.badURL) }
        return url
    }

    private static func matchingAlbumURL(
        in results: [AppleMusicSongSearchResult],
        artist: String,
        title: String,
        album: String
    ) -> URL? {
        let normalizedTitle = normalizedSearchValue(title)
        let normalizedAlbum = normalizedSearchValue(album)
        let artistSeparators = CharacterSet(charactersIn: ",，、/;；&|")
        let requestedArtists = artist
            .components(separatedBy: artistSeparators)
            .map(normalizedSearchValue)
            .filter { !$0.isEmpty }
        guard !normalizedTitle.isEmpty, !requestedArtists.isEmpty else { return nil }

        var best: (url: URL, albumMatches: Bool)?
        for result in results {
            guard let trackName = result.trackName,
                  normalizedSearchValue(trackName) == normalizedTitle,
                  let resultArtist = result.artistName else { continue }
            let normalizedArtist = normalizedSearchValue(resultArtist)
            guard !normalizedArtist.isEmpty else { continue }
            guard requestedArtists.contains(where: {
                normalizedArtist == $0 || normalizedArtist.contains($0) || $0.contains(normalizedArtist)
            }) else { continue }

            for candidate in [result.trackViewUrl, result.collectionViewUrl].compactMap({ $0 }) {
                guard let url = URL(string: candidate),
                      url.scheme?.lowercased() == "https",
                      url.host?.lowercased() == "music.apple.com",
                      url.pathComponents.contains("album") else { continue }
                let albumMatches = !normalizedAlbum.isEmpty
                    && normalizedSearchValue(result.collectionName ?? "") == normalizedAlbum
                if best == nil || (albumMatches && best?.albumMatches == false) {
                    best = (url, albumMatches)
                }
                break
            }
        }
        return best?.url
    }

    private static func normalizedSearchValue(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }
}
