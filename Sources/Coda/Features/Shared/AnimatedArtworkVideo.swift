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
    var preferredPeakBitRate: Double = 0

    private var shouldPlay: Bool {
        isPlaying && !reduceMotion && scenePhase == .active
    }

    var body: some View {
        Group {
            if playback.isReady, let player = playback.player {
                AnimatedArtworkPlayerLayer(player: player, fitsFrame: fitsFrame)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            playback.configure(url: url, shouldPlay: shouldPlay, preferredPeakBitRate: preferredPeakBitRate)
        }
        .onChange(of: url) { value in
            playback.configure(url: value, shouldPlay: shouldPlay, preferredPeakBitRate: preferredPeakBitRate)
        }
        .onChange(of: reloadID) { _ in
            playback.restart(url: url, shouldPlay: shouldPlay, preferredPeakBitRate: preferredPeakBitRate)
        }
        .onChange(of: isPlaying) { _ in
            playback.resume(url: url, shouldPlay: shouldPlay, preferredPeakBitRate: preferredPeakBitRate)
        }
        .onChange(of: reduceMotion) { _ in
            playback.setPlaying(shouldPlay)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                playback.resume(url: url, shouldPlay: shouldPlay, preferredPeakBitRate: preferredPeakBitRate)
            } else {
                playback.setPlaying(shouldPlay)
            }
        }
        .onDisappear { playback.stop() }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: playback.isReady)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@MainActor
private final class AnimatedArtworkPlayback: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var isReady = false

    private var currentURL: URL?
    private var endObserver: NSObjectProtocol?
    private var itemObservation: NSKeyValueObservation?
    private var shouldPlay = false

    func configure(url: URL, shouldPlay: Bool, preferredPeakBitRate: Double) {
        if currentURL != url {
            stop()
            currentURL = url
            let item = AVPlayerItem(url: url)
            if preferredPeakBitRate > 0 {
                item.preferredPeakBitRate = preferredPeakBitRate
            }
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
        }
        setPlaying(shouldPlay)
    }

    func setPlaying(_ shouldPlay: Bool) {
        self.shouldPlay = shouldPlay
        guard let player else { return }
        if shouldPlay {
            guard let item = player.currentItem else { return }
            let currentTime = player.currentTime()
            let duration = item.duration
            if currentTime.isNumeric, duration.isNumeric, CMTimeCompare(currentTime, duration) >= 0 {
                seekToStartAndPlay(player)
            } else {
                player.play()
            }
        } else {
            player.pause()
        }
    }

    func resume(url: URL, shouldPlay: Bool, preferredPeakBitRate: Double) {
        guard shouldPlay else {
            setPlaying(shouldPlay)
            return
        }

        guard let player, let item = player.currentItem else {
            restart(url: url, shouldPlay: true, preferredPeakBitRate: preferredPeakBitRate)
            return
        }
        guard item.status != .failed else {
            restart(url: url, shouldPlay: true, preferredPeakBitRate: preferredPeakBitRate)
            return
        }

        self.shouldPlay = true
        guard item.status == .readyToPlay else {
            player.play()
            return
        }

        let currentTime = player.currentTime()
        let duration = item.duration
        let targetTime = currentTime.isNumeric
            && (!duration.isNumeric || CMTimeCompare(currentTime, duration) < 0)
            ? currentTime
            : .zero
        player.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            Task { @MainActor [weak self, weak player] in
                guard finished, let self, self.shouldPlay, let player, self.player === player else { return }
                player.play()
            }
        }
    }

    func restart(url: URL, shouldPlay: Bool, preferredPeakBitRate: Double) {
        stop()
        configure(url: url, shouldPlay: shouldPlay, preferredPeakBitRate: preferredPeakBitRate)
    }

    private func seekToStartAndPlay(_ player: AVPlayer) {
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            Task { @MainActor [weak self, weak player] in
                guard finished, let self, self.shouldPlay, let player else { return }
                player.play()
            }
        }
    }

    func stop() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        isReady = false
        itemObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        currentURL = nil
        shouldPlay = false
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
