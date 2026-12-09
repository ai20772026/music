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
    private var isTerminating = false

    private init() {}

    func update(
        trackID: String,
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval,
        elapsed: TimeInterval,
        isPlaying: Bool,
        artworkData: Data = Data()
    ) {
        guard #available(iOS 16.1, *) else { return }
        guard !isTerminating else { return }
        guard isPlaying else {
            end()
            return
        }

        let state = NowPlayingActivityAttributes.ContentState(
            trackID: trackID,
            title: title,
            artist: artist,
            album: album,
            duration: duration.isFinite ? max(0, duration) : 0,
            elapsed: elapsed.isFinite ? max(0, elapsed) : 0,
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

    func endForTermination() {
        guard #available(iOS 16.1, *) else { return }
        isTerminating = true
        endIsEnqueued = true
        lastEnqueuedState = nil
        operationTask?.cancel()
        operationTask = Task { @MainActor [weak self] in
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
            guard !Task.isCancelled else { return }
            await operation()
        }
    }

    private func publish(_ state: NowPlayingActivityAttributes.ContentState) async {
        guard #available(iOS 16.1, *) else { return }
        guard !isTerminating else { return }
        let activities = Activity<NowPlayingActivityAttributes>.activities
        for activity in activities {
            log(activity, action: "Found")
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            logger.info("Live Activities are disabled; ending existing player activities")
            for activity in activities {
                await endActivity(activity, reason: "Live Activities disabled")
            }
            return
        }

        if let activity = activities.first(where: {
            $0.attributes.sessionID == sessionID && $0.activityState == .active
        }) {
            log(activity, action: "Updating")
            await activity.update(using: state)
            guard !isTerminating else { return }
            log(activity, action: "Updated")
            for duplicate in activities where duplicate.id != activity.id {
                await endActivity(duplicate, reason: "Duplicate activity")
            }
            return
        }

        for staleActivity in activities {
            await endActivity(staleActivity, reason: "Stale activity before request")
        }

        do {
            let activity = try Activity.request(
                attributes: NowPlayingActivityAttributes(sessionID: sessionID),
                contentState: state,
                pushType: nil
            )
            log(activity, action: "Requested")
        } catch {
            logger.error("Could not request Now Playing Live Activity: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func finish() async {
        guard #available(iOS 16.1, *) else { return }
        for activity in Activity<NowPlayingActivityAttributes>.activities {
            await endActivity(activity, reason: "Playback ended")
        }
    }

    private func endActivity(
        _ activity: Activity<NowPlayingActivityAttributes>,
        reason: String
    ) async {
        guard activity.activityState != .ended && activity.activityState != .dismissed else {
            log(activity, action: "Skipping end: \(reason)")
            return
        }
        log(activity, action: "Ending: \(reason)")
        await activity.end(using: nil, dismissalPolicy: .immediate)
        log(activity, action: "Ended: \(reason)")
    }

    private func log(_ activity: Activity<NowPlayingActivityAttributes>, action: String) {
        let state = String(describing: activity.activityState)
        logger.info(
            "\(action, privacy: .public) Live Activity id=\(activity.id, privacy: .public) state=\(state, privacy: .public)"
        )
    }
}
#endif
