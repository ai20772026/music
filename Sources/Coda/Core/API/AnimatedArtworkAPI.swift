import Foundation
import OSLog

struct AnimatedArtworkResult: Codable, Equatable {
    let url: URL?
    let urlTall: URL?

    enum CodingKeys: String, CodingKey {
        case url
        case urlTall = "url_tall"
    }

    var preferredURL: URL? { url ?? urlTall }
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

        init(artist: String, album: String, title: String?) {
            self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.album = album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let normalizedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.title = normalizedTitle?.isEmpty == false ? normalizedTitle : nil
        }
    }

    private struct PersistedCacheEntry: Codable {
        let key: SearchKey
        let entry: CacheEntry
    }

    private static let cacheDefaultsKey = "animatedArtwork.searchCache"

    private let session: URLSession
    private let defaults: UserDefaults
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Coda", category: "AnimatedArtwork")
    private var cache: [SearchKey: CacheEntry] = [:]

    init(session: URLSession = .shared, defaults: UserDefaults = .standard) {
        self.session = session
        self.defaults = defaults
        restoreCache()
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
}
