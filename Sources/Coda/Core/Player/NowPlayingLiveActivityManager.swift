#if os(iOS)
import ActivityKit
import CodaLiveActivity
import Foundation
import OSLog

@MainActor
@available(iOS 16.1, *)
final class NowPlayingLiveActivityManager {
    static let shared = NowPlayingLiveActivityManager()

    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Coda", category: "NowPlayingLiveActivity")
    private let sessionID = UUID()
    private var lastEnqueuedState: NowPlayingActivityAttributes.ContentState?
    private var operationTask: Task<Void, Never>?
    private var endIsEnqueued = false

    private init() {}

    func update(
        trackID: String,
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval,
        elapsed: TimeInterval,
        isPlaying: Bool,
        artworkData: Data? = nil
    ) {
        guard #available(iOS 16.1, *) else { return }

        let state = NowPlayingActivityAttributes.ContentState(
            trackID: trackID,
            title: title,
            artist: artist,
            album: album,
            duration: max(0, duration),
            elapsed: max(0, elapsed),
            isPlaying: isPlaying,
            updatedAt: Date(),
            artworkData: artworkData
        )
        guard shouldPublish(state) else { return }
        lastEnqueuedState = state
        endIsEnqueued = false
        enqueue { [weak self] in
            await self?.publish(state)
        }
    }

    func end() {
        guard #available(iOS 16.1, *) else { return }
        guard !endIsEnqueued else { return }
        endIsEnqueued = true
        lastEnqueuedState = nil
        enqueue { [weak self] in
            await self?.finish()
        }
    }

    private func shouldPublish(_ state: NowPlayingActivityAttributes.ContentState) -> Bool {
        guard let previous = lastEnqueuedState else { return true }
        let metadataChanged = previous.trackID != state.trackID
            || previous.title != state.title
            || previous.artist != state.artist
            || previous.album != state.album
            || previous.artworkData != state.artworkData
            || abs(previous.duration - state.duration) >= 1
        guard !metadataChanged, previous.isPlaying == state.isPlaying else { return true }
        let expectedElapsed = previous.elapsed
            + (previous.isPlaying ? state.updatedAt.timeIntervalSince(previous.updatedAt) : 0)
        return abs(state.elapsed - expectedElapsed) >= 2
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = operationTask
        operationTask = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    private func publish(_ state: NowPlayingActivityAttributes.ContentState) async {
        guard #available(iOS 16.1, *) else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            logger.info("Live Activities are disabled")
            return
        }

        let activities = Activity<NowPlayingActivityAttributes>.activities
        if let activity = activities.first(where: { $0.attributes.sessionID == sessionID }) {
            await activity.update(using: state)
            for duplicate in activities where duplicate.id != activity.id {
                await duplicate.end(using: nil, dismissalPolicy: .immediate)
            }
            return
        }

        for staleActivity in activities {
            await staleActivity.end(using: nil, dismissalPolicy: .immediate)
        }

        do {
            _ = try Activity.request(
                attributes: NowPlayingActivityAttributes(sessionID: sessionID),
                contentState: state,
                pushType: nil
            )
        } catch {
            logger.error("Could not start Now Playing Live Activity: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func finish() async {
        guard #available(iOS 16.1, *) else { return }
        for activity in Activity<NowPlayingActivityAttributes>.activities {
            await activity.end(using: nil, dismissalPolicy: .immediate)
        }
    }
}
#endif
