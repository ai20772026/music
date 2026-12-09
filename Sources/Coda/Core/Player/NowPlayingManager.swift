import Combine
import Foundation
import MediaPlayer
import OSLog
#if os(iOS)
import AVFoundation
import CoreImage
import CoreVideo
import QuartzCore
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
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Coda", category: "NowPlaying")
    #if os(iOS)
    private var liveActivityArtworkData = Data()
    private var animatedArtworkLookupTask: Task<Void, Never>?
    private var animatedArtworkFrameTask: Task<Void, Never>?
    private var animatedArtworkPlayer: AVPlayer?
    private var animatedArtworkOutput: AVPlayerItemVideoOutput?
    private var animatedArtworkEndObserver: NSObjectProtocol?
    private var staticArtwork: UIImage?
    private var animatedArtworkURL: URL?
    private var applicationStateObservers: [NSObjectProtocol] = []
    private var hasAnimatedArtworkFrame = false
    private var animatedArtworkIsPlaying = false
    private var animatedArtworkGeneration = 0
    private var isApplicationInBackground = false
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

        #if os(iOS)
        SettingsManager.shared.$animatedArtworkEnabled
            .dropFirst()
            .sink { [weak self] enabled in
                self?.animatedArtworkSettingChanged(enabled)
            }
            .store(in: &playbackStateCancellables)
        installApplicationStateObservers()
        #endif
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
            staticArtwork = nil
            liveActivityArtworkData = Data()
            hasAnimatedArtworkFrame = false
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
        #if os(iOS)
        if trackChanged {
            prepareAnimatedArtwork(for: track)
        }
        #endif
        // 1024px: the lock screen's tap-to-fullscreen artwork presentation
        // needs high-resolution art to engage.
        guard let url = track.album.picUrl?.resizedImageURL(1024) else { return }
        artworkTask = Task { [weak self] in
            let apply: ImageCache.CachedImageHandler = { [weak self] image in
                guard let self, !Task.isCancelled else { return }
                #if os(iOS)
                self.staticArtwork = image
                self.liveActivityArtworkData = Self.makeLiveActivityArtworkData(from: image)
                self.publishLiveActivity()
                guard !self.hasAnimatedArtworkFrame else { return }
                #endif
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.info[MPMediaItemPropertyArtwork] = artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = self.info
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
        setAnimatedArtworkPlaying(rate > 0)
        publishLiveActivity(elapsed: elapsed, rate: rate)
        #endif
    }

    func clear() {
        artworkTask?.cancel()
        artworkTask = nil
        #if os(iOS)
        stopAnimatedArtwork()
        staticArtwork = nil
        liveActivityArtworkData = Data()
        hasAnimatedArtworkFrame = false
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

    private static func makeLiveActivityArtworkData(from image: UIImage) -> Data {
        guard image.size.width > 0, image.size.height > 0 else { return Data() }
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
        return Data()
    }

    private func prepareAnimatedArtwork(for track: Track, forceRefresh: Bool = false) {
        stopAnimatedArtwork()
        hasAnimatedArtworkFrame = false
        animatedArtworkIsPlaying = player?.isPlaying ?? true
        guard SettingsManager.shared.animatedArtworkEnabled else { return }

        let artist = track.artists.first(where: {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        })?.name ?? track.artistNames
        let album = track.album.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = track.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let lookupAlbum = album.isEmpty ? title : album
        guard !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !lookupAlbum.isEmpty else { return }

        let trackID = track.identityKey
        let generation = animatedArtworkGeneration
        animatedArtworkLookupTask = Task { [weak self] in
            do {
                var result = try await AnimatedArtworkAPI.shared.searchBySong(
                    artist: artist,
                    title: title,
                    forceRefresh: forceRefresh
                )
                if result?.preferredURL == nil {
                    result = try await AnimatedArtworkAPI.shared.search(
                        artist: artist,
                        album: lookupAlbum,
                        title: title,
                        forceRefresh: forceRefresh
                    )
                }
                guard !Task.isCancelled,
                      let self,
                      self.currentTrackID == trackID,
                      self.animatedArtworkGeneration == generation else { return }
                self.animatedArtworkLookupTask = nil
                guard let url = result?.preferredURL else { return }
                self.animatedArtworkURL = url
                self.startAnimatedArtwork(url: url, trackID: trackID, generation: generation)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.animatedArtworkLookupTask = nil
                self.logger.error("Lock-screen animated artwork lookup failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func startAnimatedArtwork(url: URL, trackID: String, generation: Int) {
        guard isApplicationInBackground, animatedArtworkPlayer == nil else { return }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ])
        let item = AVPlayerItem(url: url)
        item.add(output)

        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.volume = 0
        player.actionAtItemEnd = .none
        animatedArtworkOutput = output
        animatedArtworkPlayer = player

        animatedArtworkEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak player] _ in
            Task { @MainActor in
                guard let self,
                      self.animatedArtworkGeneration == generation,
                      let player,
                      self.animatedArtworkPlayer === player else { return }
                player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
                    Task { @MainActor [weak self, weak player] in
                        guard finished,
                              let self,
                              self.animatedArtworkGeneration == generation,
                              self.animatedArtworkIsPlaying,
                              let player,
                              self.animatedArtworkPlayer === player else { return }
                        player.play()
                    }
                }
            }
        }

        if animatedArtworkIsPlaying {
            player.play()
        }
        animatedArtworkFrameTask = Task { [weak self] in
            let context = CIContext()
            while !Task.isCancelled {
                guard let self,
                      self.currentTrackID == trackID,
                      self.animatedArtworkGeneration == generation else { return }
                if self.animatedArtworkIsPlaying,
                   let output = self.animatedArtworkOutput,
                   let player = self.animatedArtworkPlayer,
                   let item = player.currentItem {
                    let itemTime = output.itemTime(forHostTime: CACurrentMediaTime())
                    if itemTime.isValid,
                       output.hasNewPixelBuffer(forItemTime: itemTime),
                       let pixelBuffer = output.copyPixelBuffer(
                           forItemTime: itemTime,
                           itemTimeForDisplay: nil
                       ),
                       let frame = Self.makeArtworkFrame(from: pixelBuffer, context: context) {
                        self.applyAnimatedArtworkFrame(UIImage(cgImage: frame))
                    }
                    if item.status == .failed {
                        self.logger.error("Lock-screen animated artwork playback failed: \(item.error?.localizedDescription ?? "unknown error", privacy: .public)")
                        self.stopAnimatedArtwork()
                        self.hasAnimatedArtworkFrame = false
                        self.applyStaticArtworkIfAvailable()
                        return
                    }
                }
                do {
                    try await Task.sleep(for: .milliseconds(500))
                } catch {
                    return
                }
            }
        }
    }

    private func applyAnimatedArtworkFrame(_ image: UIImage) {
        hasAnimatedArtworkFrame = true
        let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        info[MPMediaItemPropertyArtwork] = artwork
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        // Live Activity artwork remains sourced from the static album image.
    }

    private static func makeArtworkFrame(from pixelBuffer: CVPixelBuffer, context: CIContext) -> CGImage? {
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let scale = min(1, 512 / max(image.extent.width, image.extent.height))
        let resizedImage = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return context.createCGImage(resizedImage, from: resizedImage.extent)
    }

    private func applyStaticArtworkIfAvailable() {
        guard let staticArtwork else { return }
        let artwork = MPMediaItemArtwork(boundsSize: staticArtwork.size) { _ in staticArtwork }
        info[MPMediaItemPropertyArtwork] = artwork
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setAnimatedArtworkPlaying(_ isPlaying: Bool) {
        guard animatedArtworkIsPlaying != isPlaying else { return }
        animatedArtworkIsPlaying = isPlaying
        if isPlaying {
            animatedArtworkPlayer?.play()
        } else {
            animatedArtworkPlayer?.pause()
        }
    }

    private func animatedArtworkSettingChanged(_ isEnabled: Bool) {
        guard let track = player?.currentTrack else {
            stopAnimatedArtwork()
            return
        }
        if isEnabled {
            prepareAnimatedArtwork(for: track)
        } else {
            stopAnimatedArtwork()
            hasAnimatedArtworkFrame = false
            applyStaticArtworkIfAvailable()
        }
    }

    private func installApplicationStateObservers() {
        guard applicationStateObservers.isEmpty else { return }
        isApplicationInBackground = UIApplication.shared.applicationState == .background
        let center = NotificationCenter.default
        applicationStateObservers = [
            center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.applicationDidEnterBackground()
                }
            },
            center.addObserver(
                forName: UIApplication.willEnterForegroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.applicationWillEnterForeground()
                }
            }
        ]
    }

    private func applicationDidEnterBackground() {
        isApplicationInBackground = true
        guard let animatedArtworkURL, let currentTrackID else { return }
        startAnimatedArtwork(
            url: animatedArtworkURL,
            trackID: currentTrackID,
            generation: animatedArtworkGeneration
        )
    }

    private func applicationWillEnterForeground() {
        isApplicationInBackground = false
        stopAnimatedArtworkPlayback()
        if let track = player?.currentTrack {
            prepareAnimatedArtwork(for: track, forceRefresh: true)
        }
    }

    private func stopAnimatedArtwork() {
        animatedArtworkGeneration += 1
        animatedArtworkLookupTask?.cancel()
        animatedArtworkLookupTask = nil
        animatedArtworkURL = nil
        stopAnimatedArtworkPlayback()
    }

    private func stopAnimatedArtworkPlayback() {
        animatedArtworkFrameTask?.cancel()
        animatedArtworkFrameTask = nil
        animatedArtworkPlayer?.pause()
        animatedArtworkPlayer?.replaceCurrentItem(with: nil)
        animatedArtworkPlayer = nil
        animatedArtworkOutput = nil
        if let animatedArtworkEndObserver {
            NotificationCenter.default.removeObserver(animatedArtworkEndObserver)
            self.animatedArtworkEndObserver = nil
        }
    }
    #endif
}
