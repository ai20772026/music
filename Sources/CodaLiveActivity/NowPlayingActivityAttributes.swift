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
        public let artworkData: Data?

        public init(
            trackID: String,
            title: String,
            artist: String,
            album: String,
            duration: TimeInterval,
            elapsed: TimeInterval,
            isPlaying: Bool,
            updatedAt: Date,
            artworkData: Data? = nil
        ) {
            self.trackID = trackID
            self.title = title
            self.artist = artist
            self.album = album
            self.duration = duration
            self.elapsed = elapsed
            self.isPlaying = isPlaying
            self.updatedAt = updatedAt
            self.artworkData = artworkData
        }
    }

    public let sessionID: UUID

    public init(sessionID: UUID = UUID()) {
        self.sessionID = sessionID
    }
}
#endif
