#if os(iOS)
import ActivityKit
import Foundation

public enum NowPlayingActivityLink {
    public static let scheme = "com.hhlz.hhy.now-playing"
    public static let host = "now-playing"
    public static let url = URL(string: "\(scheme)://\(host)")!

    public static func matches(_ url: URL) -> Bool {
        url.scheme?.caseInsensitiveCompare(scheme) == .orderedSame
            && url.host?.caseInsensitiveCompare(host) == .orderedSame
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

        public init(
            trackID: String,
            title: String,
            artist: String,
            album: String,
            duration: TimeInterval,
            elapsed: TimeInterval,
            isPlaying: Bool,
            updatedAt: Date
        ) {
            self.trackID = trackID
            self.title = title
            self.artist = artist
            self.album = album
            self.duration = duration
            self.elapsed = elapsed
            self.isPlaying = isPlaying
            self.updatedAt = updatedAt
        }

        public var playbackInterval: ClosedRange<Date> {
            let safeDuration = max(duration, 1)
            let safeElapsed = min(max(elapsed, 0), safeDuration)
            let start = updatedAt.addingTimeInterval(-safeElapsed)
            return start...start.addingTimeInterval(safeDuration)
        }
    }

    public let sessionID: UUID

    public init(sessionID: UUID = UUID()) {
        self.sessionID = sessionID
    }
}
#endif
