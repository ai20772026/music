import AVFoundation
import SwiftUI

#if os(iOS)
import UIKit

struct AnimatedArtworkVideo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var playback = AnimatedArtworkPlayback()

    let url: URL
    var isPlaying = true
    var reloadID = 0
    var fitsFrame = false
    var minimumPresentationPixels: CGFloat = 0
    var onReadyChanged: ((Bool) -> Void)? = nil

    private var isReadyForDisplay: Bool {
        guard playback.isReady else { return false }
        guard minimumPresentationPixels > 0 else { return true }
        let size = playback.presentationSize
        let hasEnoughPixels = size.width * size.height >= minimumPresentationPixels
        return (hasEnoughPixels && playback.qualityWarmupElapsed) || playback.resolutionWaitExpired
    }

    private var shouldPlay: Bool {
        isPlaying && !reduceMotion && scenePhase == .active
    }

    var body: some View {
        Group {
            if isReadyForDisplay, let player = playback.player {
                AnimatedArtworkPlayerLayer(player: player, fitsFrame: fitsFrame)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            playback.configure(
                url: url,
                shouldPlay: shouldPlay,
                minimumPresentationPixels: minimumPresentationPixels
            )
            onReadyChanged?(isReadyForDisplay)
        }
        .onChange(of: isReadyForDisplay) { onReadyChanged?($0) }
        .onChange(of: url) { value in
            playback.configure(
                url: value,
                shouldPlay: shouldPlay,
                minimumPresentationPixels: minimumPresentationPixels
            )
        }
        .onChange(of: reloadID) { _ in
            playback.restart(
                url: url,
                shouldPlay: shouldPlay,
                minimumPresentationPixels: minimumPresentationPixels
            )
        }
        .onChange(of: isPlaying) { isPlaying in
            if isPlaying {
                playback.restart(
                    url: url,
                    shouldPlay: shouldPlay,
                    minimumPresentationPixels: minimumPresentationPixels
                )
            } else {
                playback.setPlaying(shouldPlay)
            }
        }
        .onChange(of: reduceMotion) { _ in
            playback.setPlaying(shouldPlay)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                playback.restart(
                    url: url,
                    shouldPlay: shouldPlay,
                    minimumPresentationPixels: minimumPresentationPixels
                )
            } else {
                playback.setPlaying(shouldPlay)
            }
        }
        .onDisappear { playback.stop() }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: isReadyForDisplay)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@MainActor
private final class AnimatedArtworkPlayback: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var isReady = false
    @Published private(set) var presentationSize = CGSize.zero
    @Published private(set) var qualityWarmupElapsed = false
    @Published private(set) var resolutionWaitExpired = false

    private var currentURL: URL?
    private var endObserver: NSObjectProtocol?
    private var itemObservation: NSKeyValueObservation?
    private var presentationSizeObservation: NSKeyValueObservation?
    private var qualityWarmupTask: Task<Void, Never>?
    private var resolutionWaitTask: Task<Void, Never>?
    private var shouldPlay = false
    private var hasStartedPlayback = false
    private var minimumPresentationPixels: CGFloat = 0

    func configure(url: URL, shouldPlay: Bool, minimumPresentationPixels: CGFloat) {
        if currentURL != url {
            stop()
            self.minimumPresentationPixels = max(0, minimumPresentationPixels)
            currentURL = url
            let item = AVPlayerItem(url: url)
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.volume = 0
            player.actionAtItemEnd = .none
            self.player = player
            itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                let isReady = item.status == .readyToPlay
                Task { @MainActor [weak self] in
                    guard let self, self.player?.currentItem === item else { return }
                    self.isReady = isReady
                    guard self.minimumPresentationPixels > 0 else { return }
                    self.presentationSize = item.presentationSize
                    if isReady { self.beginQualityGate(for: item) }
                }
            }
            if self.minimumPresentationPixels > 0 {
                presentationSizeObservation = item.observe(\.presentationSize, options: [.initial, .new]) { [weak self] item, _ in
                    let size = item.presentationSize
                    Task { @MainActor [weak self] in
                        guard let self, self.player?.currentItem === item else { return }
                        self.presentationSize = size
                        if size.width * size.height >= self.minimumPresentationPixels {
                            self.resolutionWaitTask?.cancel()
                            self.resolutionWaitTask = nil
                        }
                    }
                }
            }
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let player = self.player else { return }
                    player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
                        Task { @MainActor [weak self, weak player] in
                            guard finished, let self, self.shouldPlay, let player else { return }
                            player.play()
                        }
                    }
                }
            }
        } else {
            self.minimumPresentationPixels = max(0, minimumPresentationPixels)
        }
        setPlaying(shouldPlay)
    }

    private func beginQualityGate(for item: AVPlayerItem) {
        guard minimumPresentationPixels > 0 else { return }
        if qualityWarmupTask == nil, !qualityWarmupElapsed {
            qualityWarmupTask = Task { @MainActor [weak self, weak item] in
                do { try await Task.sleep(for: .seconds(2)) }
                catch { return }
                guard let self, let item, self.player?.currentItem === item else { return }
                self.qualityWarmupElapsed = true
                self.qualityWarmupTask = nil
            }
        }
        guard presentationSize.width * presentationSize.height < minimumPresentationPixels,
              resolutionWaitTask == nil else { return }
        resolutionWaitTask = Task { @MainActor [weak self, weak item] in
            do { try await Task.sleep(for: .seconds(4)) }
            catch { return }
            guard let self, let item, self.player?.currentItem === item else { return }
            self.resolutionWaitExpired = true
            self.resolutionWaitTask = nil
        }
    }

    func setPlaying(_ shouldPlay: Bool) {
        let isResuming = shouldPlay && !self.shouldPlay && hasStartedPlayback
        self.shouldPlay = shouldPlay
        guard let player else { return }
        if shouldPlay {
            guard let item = player.currentItem else { return }
            if isResuming {
                seekToStartAndPlay(player)
                return
            }
            let currentTime = player.currentTime()
            let duration = item.duration
            if currentTime.isNumeric, duration.isNumeric, CMTimeCompare(currentTime, duration) >= 0 {
                seekToStartAndPlay(player)
            } else {
                player.play()
                hasStartedPlayback = true
            }
        } else {
            player.pause()
        }
    }

    func restart(url: URL, shouldPlay: Bool, minimumPresentationPixels: CGFloat) {
        stop()
        configure(
            url: url,
            shouldPlay: shouldPlay,
            minimumPresentationPixels: minimumPresentationPixels
        )
    }

    private func seekToStartAndPlay(_ player: AVPlayer) {
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            Task { @MainActor [weak self, weak player] in
                guard finished, let self, self.shouldPlay, let player else { return }
                player.play()
                self.hasStartedPlayback = true
            }
        }
    }

    func stop() {
        qualityWarmupTask?.cancel()
        qualityWarmupTask = nil
        resolutionWaitTask?.cancel()
        resolutionWaitTask = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        isReady = false
        presentationSize = .zero
        qualityWarmupElapsed = false
        resolutionWaitExpired = false
        itemObservation = nil
        presentationSizeObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        currentURL = nil
        shouldPlay = false
        hasStartedPlayback = false
        minimumPresentationPixels = 0
    }
}

private struct AnimatedArtworkPlayerLayer: UIViewRepresentable {
    let player: AVPlayer?
    let fitsFrame: Bool

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = fitsFrame ? .resizeAspect : .resizeAspectFill
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        view.playerLayer.videoGravity = fitsFrame ? .resizeAspect : .resizeAspectFill
        view.playerLayer.player = player
    }
}

private final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }
}
#endif
