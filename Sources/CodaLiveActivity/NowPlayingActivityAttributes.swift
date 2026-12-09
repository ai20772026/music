#if os(iOS)
import ActivityKit
import Foundation

public enum NowPlayingActivityLink {
    public static let scheme = "coda"
    public static let host = "player"
    private static let legacyScheme = "com.hhlz.hhy.now-playing"
    private static let legacyHost = "now-playing"

    public static func url(forTrackID trackID: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.queryItems = [URLQueryItem(name: "id", value: trackID)]
        guard let url = components.url else {
            preconditionFailure("Could not build the Coda Live Activity URL")
        }
        return url
    }

    public static func trackID(from url: URL) -> String? {
        guard url.scheme?.caseInsensitiveCompare(scheme) == .orderedSame,
              url.host?.caseInsensitiveCompare(host) == .orderedSame,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let trackID = components.queryItems?.first(where: { $0.name == "id" })?.value,
              !trackID.isEmpty else { return nil }
        return trackID
    }

    public static func matches(_ url: URL) -> Bool {
        trackID(from: url) != nil
            || (url.scheme?.caseInsensitiveCompare(legacyScheme) == .orderedSame
                && url.host?.caseInsensitiveCompare(legacyHost) == .orderedSame)
    }
}

@available(iOS 16.1, *)
public struct NowPlayingActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public let trackID: String
        public let title: String
        public let artist: String
        public let album: String
        public let duration: TimeInterval
        public let elapsed: TimeInterval
        public let isPlaying: Bool
        public let updatedAt: Date
        public let artworkData: Data

        public init(
            trackID: String,
            title: String,
            artist: String,
            album: String,
            duration: TimeInterval,
            elapsed: TimeInterval,
            isPlaying: Bool,
            updatedAt: Date,
            artworkData: Data = Data()
        ) {
            self.trackID = trackID
            self.title = title
            self.artist = artist
            self.album = album
            self.duration = duration.isFinite ? max(0, duration) : 0
            self.elapsed = elapsed.isFinite ? max(0, elapsed) : 0
            self.isPlaying = isPlaying
            self.updatedAt = updatedAt
            self.artworkData = artworkData
        }

        private enum CodingKeys: String, CodingKey {
            case trackID
            case title
            case artist
            case album
            case duration
            case elapsed
            case isPlaying
            case updatedAt
            case artworkData
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            trackID = try values.decode(String.self, forKey: .trackID)
            title = try values.decode(String.self, forKey: .title)
            artist = try values.decode(String.self, forKey: .artist)
            album = try values.decode(String.self, forKey: .album)
            let decodedDuration = try values.decode(TimeInterval.self, forKey: .duration)
            let decodedElapsed = try values.decode(TimeInterval.self, forKey: .elapsed)
            duration = decodedDuration.isFinite ? max(0, decodedDuration) : 0
            elapsed = decodedElapsed.isFinite ? max(0, decodedElapsed) : 0
            isPlaying = try values.decode(Bool.self, forKey: .isPlaying)
            updatedAt = try values.decode(Date.self, forKey: .updatedAt)
            artworkData = try values.decodeIfPresent(Data.self, forKey: .artworkData) ?? Data()
        }
    }

    public let sessionID: UUID

    public init(sessionID: UUID = UUID()) {
        self.sessionID = sessionID
    }
}
#endif
