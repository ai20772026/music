import AVFoundation
import SwiftUI

#if os(iOS)
import UIKit

struct AnimatedArtworkFramePalette: Equatable {
    let upper: SIMD3<Double>
    let lower: SIMD3<Double>
}

struct AnimatedArtworkVideo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var playback = AnimatedArtworkPlayback()

    let url: URL
    var isPlaying = true
    var reloadID = 0
    var fitsFrame = false
    var preferredPeakBitRate: Double = 0
    var onReadyChanged: ((Bool) -> Void)? = nil
    var onFramePaletteChanged: ((AnimatedArtworkFramePalette) -> Void)? = nil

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
            playback.configure(
                url: url,
                shouldPlay: shouldPlay,
                preferredPeakBitRate: preferredPeakBitRate,
                samplesPalette: onFramePaletteChanged != nil
            )
            onReadyChanged?(playback.isReady)
            if let framePalette = playback.framePalette {
                onFramePaletteChanged?(framePalette)
            }
        }
        .onChange(of: playback.isReady) { onReadyChanged?($0) }
        .onChange(of: playback.framePalette) { palette in
            if let palette { onFramePaletteChanged?(palette) }
        }
        .onChange(of: url) { value in
            playback.configure(
                url: value,
                shouldPlay: shouldPlay,
                preferredPeakBitRate: preferredPeakBitRate,
                samplesPalette: onFramePaletteChanged != nil
            )
        }
        .onChange(of: reloadID) { _ in
            playback.restart(
                url: url,
                shouldPlay: shouldPlay,
                preferredPeakBitRate: preferredPeakBitRate,
                samplesPalette: onFramePaletteChanged != nil
            )
        }
        .onChange(of: isPlaying) { isPlaying in
            if isPlaying {
                playback.restart(
                    url: url,
                    shouldPlay: shouldPlay,
                    preferredPeakBitRate: preferredPeakBitRate,
                    samplesPalette: onFramePaletteChanged != nil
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
                    preferredPeakBitRate: preferredPeakBitRate,
                    samplesPalette: onFramePaletteChanged != nil
                )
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
    @Published private(set) var framePalette: AnimatedArtworkFramePalette?

    private var currentURL: URL?
    private var endObserver: NSObjectProtocol?
    private var itemObservation: NSKeyValueObservation?
    private var videoOutput: AVPlayerItemVideoOutput?
    private var paletteSamplingTask: Task<Void, Never>?
    private var shouldPlay = false
    private var hasStartedPlayback = false

    func configure(url: URL, shouldPlay: Bool, preferredPeakBitRate: Double, samplesPalette: Bool) {
        if currentURL != url {
            stop()
            currentURL = url
            let item = AVPlayerItem(url: url)
            if preferredPeakBitRate > 0 {
                item.preferredPeakBitRate = preferredPeakBitRate
            }
            if samplesPalette {
                let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
                ])
                item.add(output)
                videoOutput = output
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
            if samplesPalette {
                startPaletteSampling()
            }
        }
        setPlaying(shouldPlay)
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

    func restart(url: URL, shouldPlay: Bool, preferredPeakBitRate: Double, samplesPalette: Bool) {
        stop()
        configure(
            url: url,
            shouldPlay: shouldPlay,
            preferredPeakBitRate: preferredPeakBitRate,
            samplesPalette: samplesPalette
        )
    }

    private func startPaletteSampling() {
        paletteSamplingTask?.cancel()
        paletteSamplingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.shouldPlay, let palette = self.sampleCurrentFramePalette() {
                    self.framePalette = palette
                }
                do {
                    try await Task.sleep(for: .milliseconds(250))
                } catch {
                    return
                }
            }
        }
    }

    private func sampleCurrentFramePalette() -> AnimatedArtworkFramePalette? {
        guard let player,
              let item = player.currentItem,
              let videoOutput,
              item.status == .readyToPlay else { return nil }
        let itemTime = videoOutput.itemTime(forHostTime: CACurrentMediaTime())
        guard videoOutput.hasNewPixelBuffer(forItemTime: itemTime),
              let pixelBuffer = videoOutput.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) else {
            return nil
        }
        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer)?.assumingMemoryBound(to: UInt8.self) else {
            return nil
        }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard width > 0, height > 0 else { return nil }

        func averageColor(yRange: ClosedRange<Double>) -> SIMD3<Double> {
            var total = SIMD3<Double>.zero
            var count = 0.0
            for yFraction in stride(from: yRange.lowerBound, through: yRange.upperBound, by: 0.04) {
                let y = min(height - 1, max(0, Int(Double(height) * yFraction)))
                for xFraction in stride(from: 0.2, through: 0.8, by: 0.15) {
                    let x = min(width - 1, max(0, Int(Double(width) * xFraction)))
                    let pixel = baseAddress + y * bytesPerRow + x * 4
                    total += SIMD3(
                        Double(pixel[2]) / 255,
                        Double(pixel[1]) / 255,
                        Double(pixel[0]) / 255
                    )
                    count += 1
                }
            }
            return count > 0 ? total / count : .zero
        }

        return AnimatedArtworkFramePalette(
            upper: averageColor(yRange: 0.62...0.74),
            lower: averageColor(yRange: 0.84...0.96)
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
        paletteSamplingTask?.cancel()
        paletteSamplingTask = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        isReady = false
        framePalette = nil
        itemObservation = nil
        videoOutput = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        currentURL = nil
        shouldPlay = false
        hasStartedPlayback = false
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
