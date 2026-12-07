// SPDX-License-Identifier: GPL-3.0-only
// Adapted from BitChord's TidalCanvas (GPL-3.0). See ThirdPartyNotices/BitChord.md.
import Foundation

@MainActor
final class TidalMotionArtworkProvider {
    private struct SearchResponse: Decodable {
        let tracks: TrackSection?
    }

    private struct TrackSection: Decodable {
        let items: [Track]
    }

    private struct Track: Decodable {
        let title: String?
        let artists: [Artist]?
        let album: Album?
    }

    private struct Artist: Decodable {
        let name: String?
    }

    private struct Album: Decodable {
        let title: String?
        let videoCover: String?
    }

    private static let endpoint = "https://api.tidal.com/v1/search"
    // Public client token used by Tidal's embeddable player; it is not a user credential.
    private static let embedToken = "vNVdglQOjFJJGG2U"

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func search(artist: String, title: String, album: String?) async throws -> AnimatedArtworkResult? {
        let url = try Self.makeSearchURL(artist: artist, title: title, album: album)
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue(Self.embedToken, forHTTPHeaderField: "X-Tidal-Token")
        request.setValue("Coda/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw AnimatedArtworkAPIError.httpStatus(response.statusCode)
        }
        return Self.result(from: data, artist: artist, title: title, album: album)
    }

    static func makeSearchURL(artist: String, title: String, album: String?) throws -> URL {
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanArtist.isEmpty, !cleanTitle.isEmpty,
              var components = URLComponents(string: endpoint) else {
            throw URLError(.badURL)
        }

        let cleanAlbum = album?.trimmingCharacters(in: .whitespacesAndNewlines)
        let region = Locale.current.region?.identifier
        let countryCode = region.flatMap { $0.count == 2 ? $0.uppercased() : nil } ?? "US"
        let query = [cleanAlbum, cleanArtist, cleanTitle]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        components.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "types", value: "TRACKS"),
            URLQueryItem(name: "countryCode", value: countryCode)
        ]
        guard let url = components.url else { throw URLError(.badURL) }
        return url
    }

    static func result(
        from data: Data,
        artist: String,
        title: String,
        album: String?
    ) -> AnimatedArtworkResult? {
        guard let response = try? JSONDecoder().decode(SearchResponse.self, from: data),
              let tracks = response.tracks?.items else { return nil }

        let wantedTitle = normalized(title)
        let wantedArtists = Set(artistTokens(artist))
        guard !wantedTitle.isEmpty, !wantedArtists.isEmpty else { return nil }

        for track in tracks {
            guard let trackTitle = track.title,
                  normalized(trackTitle) == wantedTitle else { continue }
            let creditedArtists = Set((track.artists ?? []).compactMap(\.name).flatMap { artistTokens($0) })
            guard wantedArtists.isSubset(of: creditedArtists) else { continue }
            if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let albumTitle = track.album?.title,
                      normalized(albumTitle) == normalized(album) else { continue }
            }
            guard let coverID = track.album?.videoCover,
                  let url = videoCoverURL(for: coverID) else { continue }
            return AnimatedArtworkResult(url: url, urlTall: nil)
        }
        return nil
    }

    private static func videoCoverURL(for id: String) -> URL? {
        let parts = id.split(separator: "-")
        guard parts.map(\.count) == [8, 4, 4, 4, 12],
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy(isHexDigit) }) else { return nil }
        return URL(string: "https://resources.tidal.com/videos/\(parts.joined(separator: "/"))/1280x1280.mp4")
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }

    private static func artistTokens(_ value: String) -> [String] {
        let expanded = value.replacingOccurrences(
            of: #"(?i)\b(feat\.?|ft\.?|featuring|with)\b"#,
            with: ",",
            options: .regularExpression
        )
        return expanded
            .components(separatedBy: CharacterSet(charactersIn: ",，、/;；&|"))
            .map(normalized)
            .filter { !$0.isEmpty }
    }

    private static func normalized(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }
}
