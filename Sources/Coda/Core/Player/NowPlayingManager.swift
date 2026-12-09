import Combine
import Foundation
import MediaPlayer
#if os(iOS)
import UIKit
#endif

/// System Now Playing integration: media keys, Control Center, lock-screen metadata.
@MainActor
final class NowPlayingManager {
    static let shared = NowPlayingManager()

    private weak var player: PlayerService?
    private var artworkTask: Task<Void, Never>?
    private var playbackStateCancellables: Set<AnyCancellable> = []
    private var info: [String: Any] = [:]
    private var currentTrackID: String?
    private var currentLyric: String?
    #if os(iOS)
    private var liveActivityArtworkData: Data?
    #endif

    private init() {}

    func attach(to player: PlayerService) {
        self.player = player
        playbackStateCancellables.removeAll()
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak player] _ in
            guard let player, player.hasCurrentTrack else { return .noActionableNowPlayingItem }
            if !player.isPlaying { player.togglePlayPause() }
            return .success
        }
        center.pauseCommand.addTarget { [weak player] _ in
            guard let player, player.hasCurrentTrack else { return .noActionableNowPlayingItem }
            if player.isPlaying { player.togglePlayPause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak player] _ in
            guard let player, player.hasCurrentTrack else { return .noActionableNowPlayingItem }
            player.togglePlayPause()
            return .success
        }
        center.nextTrackCommand.addTarget { [weak player] _ in
            player?.next()
            return .success
        }
        center.previousTrackCommand.addTarget { [weak player] _ in
            player?.previous()
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak player] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            player?.seek(to: event.positionTime)
            return .success
        }

        // Like feedback (Control Center long-press / CarPlay; isActive = hearted)
        center.likeCommand.isEnabled = true
        center.likeCommand.localizedTitle = String(localized: "喜欢")
        center.likeCommand.localizedShortTitle = String(localized: "喜欢")
        center.likeCommand.addTarget { [weak player] _ in
            guard let track = player?.currentTrack else { return .noActionableNowPlayingItem }
            Task { @MainActor in
                await AccountStore.shared.toggleLike(track)
                NowPlayingManager.shared.refreshLikeState()
            }
            return .success
        }

        // NB: we deliberately do NOT register skipForward/skipBackward (±15s).
        // Enabling those commands makes iOS show "back 15s / forward 15s" on the
        // lock screen and Dynamic Island *instead of* previous/next track — a
        // podcast-style layout that's wrong for a music player and hid the
        // skip-track buttons (#83, #87). Previous/next above stay the system
        // media buttons everywhere, including CarPlay.

        // Shuffle / Repeat — backs the shuffle and repeat buttons on the CarPlay Now Playing screen.
        center.changeShuffleModeCommand.addTarget { [weak player] event in
            guard let player,
                  let event = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            let wantOn = event.shuffleType != .off
            if player.shuffleEnabled != wantOn { player.toggleShuffle() }
            return .success
        }
        center.changeRepeatModeCommand.addTarget { [weak player] event in
            guard let player,
                  let event = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            // MPRepeatType: .off / .one / .all → RepeatMode: .off / .one / .all
            let target: RepeatMode? = switch event.repeatType {
                case .off:  .off
                case .one:  .one
                case .all:  .all
                default:    nil
            }
            if let target, player.repeatMode != target { player.repeatMode = target }
            return .success
        }

        #if os(macOS)
        // Shuffle is one of the queue orders on macOS (`shuffleEnabled` is
        // derived), so observe the order and map it back to on/off.
        player.$queueOrder
            .map { $0 == .shuffled }
            .removeDuplicates()
            .sink { enabled in
                center.changeShuffleModeCommand.currentShuffleType = enabled ? .items : .off
            }
            .store(in: &playbackStateCancellables)
        #else
        player.$shuffleEnabled
            .removeDuplicates()
            .sink { enabled in
                center.changeShuffleModeCommand.currentShuffleType = enabled ? .items : .off
            }
            .store(in: &playbackStateCancellables)
        #endif

        player.$repeatMode
            .removeDuplicates()
            .sink { mode in
                center.changeRepeatModeCommand.currentRepeatType = switch mode {
                case .off: .off
                case .one: .one
                case .all: .all
                }
            }
            .store(in: &playbackStateCancellables)

    }

    /// Reflects the current track's hearted state on the like command.
    func refreshLikeState() {
        guard let track = player?.currentTrack else {
            MPRemoteCommandCenter.shared().likeCommand.isActive = false
            return
        }
        MPRemoteCommandCenter.shared().likeCommand.isActive =
            AccountStore.shared.isLiked(track)
    }

    func updateMetadata(for track: Track, duration: TimeInterval) {
        let trackChanged = currentTrackID != track.identityKey
        if trackChanged {
            currentLyric = nil
            #if os(iOS)
            liveActivityArtworkData = nil
            #endif
        }
        currentTrackID = track.identityKey
        info = [
            MPMediaItemPropertyTitle: track.name,
            MPMediaItemPropertyArtist: Self.mediaArtistText(artist: track.artistNames, lyric: currentLyric),
            MPMediaItemPropertyAlbumTitle: track.album.name,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: 0.0,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
            // Declare the session as audio so system surfaces treat it as a
            // complete now-playing app (best-effort hardening for #36/#40).
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = .playing
        refreshLikeState()
        #if os(iOS)
        publishLiveActivity(duration: duration)
        #endif

        artworkTask?.cancel()
        // 1024px: the lock screen's tap-to-fullscreen artwork presentation
        // needs high-resolution art to engage.
        guard let url = track.album.picUrl?.resizedImageURL(1024) else { return }
        artworkTask = Task { [weak self] in
            let apply: ImageCache.CachedImageHandler = { [weak self] image in
                guard let self, !Task.isCancelled, self.currentTrackID == track.identityKey else { return }
                #if os(iOS)
                self.liveActivityArtworkData = Self.liveActivityArtworkData(from: image)
                #endif
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.info[MPMediaItemPropertyArtwork] = artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = self.info
                #if os(iOS)
                self.publishLiveActivity()
                #endif
            }
            if let image = await ImageCache.shared.image(for: url, onCachedImage: apply) {
                apply(image)
            }
        }
    }

    func updateLyric(_ lyric: String?, for track: Track) {
        guard currentTrackID == track.identityKey else { return }
        let cleanedLyric = lyric?
            .replacingOccurrences(of: "[♪♫♬♩🎵🎶]", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let displayLyric = cleanedLyric.flatMap { $0.isEmpty ? nil : $0 }
        guard currentLyric != displayLyric else { return }
        currentLyric = displayLyric
        info[MPMediaItemPropertyArtist] = Self.mediaArtistText(artist: track.artistNames, lyric: displayLyric)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    static func mediaArtistText(artist: String, lyric: String?) -> String {
        guard let lyric = lyric?.trimmingCharacters(in: .whitespacesAndNewlines), !lyric.isEmpty else {
            return artist
        }
        return lyric
    }

    func updateElapsed(_ elapsed: TimeInterval, rate: Double) {
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = rate > 0 ? .playing : .paused
        #if os(iOS)
        publishLiveActivity(elapsed: elapsed, rate: rate)
        #endif
    }

    func clear() {
        artworkTask?.cancel()
        artworkTask = nil
        #if os(iOS)
        liveActivityArtworkData = nil
        #endif
        currentTrackID = nil
        currentLyric = nil
        info = [:]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        MPRemoteCommandCenter.shared().likeCommand.isActive = false
        #if os(iOS)
        if #available(iOS 16.1, *) {
            NowPlayingLiveActivityManager.shared.end()
        }
        #endif
    }

    #if os(iOS)
    private func publishLiveActivity(
        duration: TimeInterval? = nil,
        elapsed: TimeInterval? = nil,
        rate: Double? = nil
    ) {
        guard #available(iOS 16.1, *), let track = player?.currentTrack else { return }
        let isPlaying = rate.map { $0 > 0 } ?? (player?.isPlaying ?? true)
        guard isPlaying else {
            NowPlayingLiveActivityManager.shared.end()
            return
        }
        NowPlayingLiveActivityManager.shared.update(
            trackID: track.identityKey,
            title: track.name,
            artist: track.artistNames,
            album: track.album.name,
            duration: duration ?? player?.duration ?? track.duration,
            elapsed: elapsed ?? player?.progress ?? 0,
            isPlaying: true,
            artworkData: liveActivityArtworkData
        )
    }

    private static func liveActivityArtworkData(from image: UIImage) -> Data? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let size = CGSize(width: 48, height: 48)
        let renderer = UIGraphicsImageRenderer(size: size)
        let thumbnail = renderer.image { _ in
            let scale = max(size.width / image.size.width, size.height / image.size.height)
            let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let rect = CGRect(
                x: (size.width - drawSize.width) / 2,
                y: (size.height - drawSize.height) / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            image.draw(in: rect)
        }
        for quality in [0.55, 0.4, 0.25, 0.15] {
            if let data = thumbnail.jpegData(compressionQuality: quality), data.count <= 1_200 {
                return data
            }
        }
        return nil
    }
    #endif
}
