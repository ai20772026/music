// SPDX-License-Identifier: GPL-3.0-only
// Frame capture cadence follows BitChord's CanvasArtworkPlayer.
import AVFoundation
import CoreGraphics
import CoreImage
import QuartzCore
import SwiftUI

#if os(iOS)
import UIKit

struct AnimatedArtworkVideo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var playback = AnimatedArtworkPlayback()
    @State private var applicationIsActive = true

    let url: URL
    var fallbackURL: URL? = nil
    var isPlaying = true
    var reloadID = 0
    var fitsFrame = false
    var preferredPeakBitRate: Double = 0
    var restartOnForeground = false
    var onBottomColorChange: ((Color) -> Void)?
    var onFrameCapture: ((CGImage) -> Void)?

    private var shouldPlay: Bool {
        isPlaying && !reduceMotion && applicationIsActive
    }

    private var shouldShowVideo: Bool {
        playback.hasRenderedFrame || (onFrameCapture == nil && playback.isReady)
    }

    var body: some View {
        Group {
            if shouldShowVideo, let player = playback.player {
                AnimatedArtworkPlayerLayer(player: player, fitsFrame: fitsFrame)
                    .transition(.opacity)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            let isActive = UIApplication.shared.applicationState == .active
            applicationIsActive = isActive
            playback.configure(url: url, fallbackURL: fallbackURL, shouldPlay: isPlaying && !reduceMotion && isActive,
                               preferredPeakBitRate: preferredPeakBitRate,
                               capturesArtworkFrames: onFrameCapture != nil)
        }
        .onChange(of: url) { value in
            playback.configure(url: value, fallbackURL: fallbackURL, shouldPlay: shouldPlay,
                               preferredPeakBitRate: preferredPeakBitRate,
                               capturesArtworkFrames: onFrameCapture != nil)
        }
        .onChange(of: fallbackURL) { value in
            playback.updateFallbackURL(value)
        }
        .onChange(of: reloadID) { _ in
            playback.restart(url: url, fallbackURL: fallbackURL, shouldPlay: shouldPlay,
                             preferredPeakBitRate: preferredPeakBitRate,
                             capturesArtworkFrames: onFrameCapture != nil)
        }
        .onChange(of: playback.sampledFrameRevision) { _ in
            if let frame = playback.sampledFrame {
                onFrameCapture?(frame)
            }
        }
        .onChange(of: playback.sampledBottomColor) { color in
            if let color { onBottomColorChange?(color) }
        }
        .onChange(of: isPlaying) { _ in
            if isPlaying && shouldPlay {
                playback.resume(url: url, fallbackURL: fallbackURL, shouldPlay: true,
                                preferredPeakBitRate: preferredPeakBitRate)
            } else {
                playback.setPlaying(false)
            }
        }
        .onChange(of: reduceMotion) { _ in
            if shouldPlay {
                playback.resume(url: url, fallbackURL: fallbackURL, shouldPlay: true,
                                preferredPeakBitRate: preferredPeakBitRate)
            } else {
                playback.setPlaying(shouldPlay)
            }
        }
        .onChange(of: scenePhase) { _ in
            if UIApplication.shared.applicationState == .active {
                resumeForActiveApplication()
            } else {
                suspendForBackground()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            suspendForBackground()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            resumeForActiveApplication()
        }
        .onDisappear { playback.stop() }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: shouldShowVideo)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func resumeForActiveApplication() {
        let wasActive = applicationIsActive
        applicationIsActive = true
        let shouldPlay = isPlaying && !reduceMotion
        if restartOnForeground && !wasActive {
            playback.restart(url: url, fallbackURL: fallbackURL, shouldPlay: shouldPlay,
                             preferredPeakBitRate: preferredPeakBitRate,
                             capturesArtworkFrames: onFrameCapture != nil)
        } else {
            playback.resume(url: url, fallbackURL: fallbackURL, shouldPlay: shouldPlay,
                            preferredPeakBitRate: preferredPeakBitRate)
        }
    }

    private func suspendForBackground() {
        applicationIsActive = false
        playback.setPlaying(false)
    }
}

@MainActor
private final class AnimatedArtworkPlayback: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var isReady = false
    @Published private(set) var hasRenderedFrame = false
    @Published private(set) var sampledBottomColor: Color?
    @Published private(set) var sampledFrame: CGImage?
    @Published private(set) var sampledFrameRevision = 0

    private var currentURL: URL?
    private var endObserver: NSObjectProtocol?
    private var itemObservation: NSKeyValueObservation?
    private var fallbackURL: URL?
    private var videoOutput: AVPlayerItemVideoOutput?
    private var colorSamplingTask: Task<Void, Never>?
    private var resumeVerificationTask: Task<Void, Never>?
    private var retriedStalledResume = false
    private var seekGeneration = 0
    private var sampledVideoFrameCount = 0
    private var shouldPlay = false
    private var capturesArtworkFrames = false
    private var lastFrameCaptureTime = 0.0
    private static let frameContext = CIContext(options: [.cacheIntermediates: false])

    private static func thumbnailFrame(in pixelBuffer: CVPixelBuffer) -> CGImage? {
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let longestEdge = max(image.extent.width, image.extent.height)
        guard longestEdge > 0 else { return nil }
        let scale = min(1, 128 / longestEdge)
        let thumbnail = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return frameContext.createCGImage(thumbnail, from: thumbnail.extent.integral)
    }

    func configure(
        url: URL,
        fallbackURL: URL?,
        shouldPlay: Bool,
        preferredPeakBitRate: Double,
        capturesArtworkFrames: Bool
    ) {
        if currentURL != url {
            stop()
            currentURL = url
            self.fallbackURL = fallbackURL
            let item = AVPlayerItem(url: url)
            if preferredPeakBitRate > 0 {
                item.preferredPeakBitRate = preferredPeakBitRate
            }
            let videoOutput = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            item.add(videoOutput)
            self.videoOutput = videoOutput
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.volume = 0
            player.actionAtItemEnd = .none
            self.player = player
            itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.player?.currentItem === item else { return }
                    let isReady = item.status == .readyToPlay
                    self.isReady = isReady
                    if item.status == .failed,
                       let fallbackURL = self.fallbackURL,
                       fallbackURL != self.currentURL {
                        self.restart(
                            url: fallbackURL,
                            fallbackURL: nil,
                            shouldPlay: self.shouldPlay,
                            preferredPeakBitRate: preferredPeakBitRate,
                            capturesArtworkFrames: self.capturesArtworkFrames
                        )
                        return
                    }
                    guard isReady, self.shouldPlay,
                          let player = self.player else { return }
                    player.playImmediately(atRate: 1)
                    if let videoOutput = self.videoOutput { self.startColorSampling(videoOutput) }
                }
            }
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.shouldPlay, let player = self.player else { return }
                    self.seekToStartAndPlay(player)
                }
            }
        } else {
            self.fallbackURL = fallbackURL
        }
        self.capturesArtworkFrames = capturesArtworkFrames
        setPlaying(shouldPlay)
    }

    func setPlaying(_ shouldPlay: Bool) {
        self.shouldPlay = shouldPlay
        guard let player else { return }
        if shouldPlay {
            guard let item = player.currentItem else { return }
            if isAtEnd(player, item: item) {
                seekToStartAndPlay(player)
            } else {
                player.play()
                if let videoOutput { startColorSampling(videoOutput) }
            }
        } else {
            seekGeneration += 1
            resumeVerificationTask?.cancel()
            resumeVerificationTask = nil
            colorSamplingTask?.cancel()
            colorSamplingTask = nil
            player.pause()
        }
    }

    func updateFallbackURL(_ url: URL?) {
        fallbackURL = url
    }

    func resume(url: URL, fallbackURL: URL?, shouldPlay: Bool, preferredPeakBitRate: Double) {
        guard shouldPlay else {
            setPlaying(shouldPlay)
            return
        }

        let activeURL = currentURL ?? url
        let activeFallbackURL = activeURL == url ? fallbackURL : nil
        guard let player, let item = player.currentItem else {
            restart(url: activeURL, fallbackURL: activeFallbackURL, shouldPlay: true,
                    preferredPeakBitRate: preferredPeakBitRate,
                    capturesArtworkFrames: capturesArtworkFrames)
            return
        }
        guard item.status != .failed else {
            restart(url: activeURL, fallbackURL: activeFallbackURL, shouldPlay: true,
                    preferredPeakBitRate: preferredPeakBitRate,
                    capturesArtworkFrames: capturesArtworkFrames)
            return
        }

        self.shouldPlay = true
        guard item.status == .readyToPlay else {
            player.play()
            if let videoOutput { startColorSampling(videoOutput) }
            return
        }

        if isAtEnd(player, item: item) {
            seekToStartAndPlay(player)
        } else {
            player.playImmediately(atRate: 1)
            if let videoOutput { startColorSampling(videoOutput) }
            verifyResumeAdvances(
                url: activeURL,
                fallbackURL: activeFallbackURL,
                player: player,
                preferredPeakBitRate: preferredPeakBitRate
            )
        }
    }

    private func isAtEnd(_ player: AVPlayer, item: AVPlayerItem) -> Bool {
        let currentTime = player.currentTime()
        let duration = item.duration
        guard item.status == .readyToPlay,
              currentTime.isNumeric,
              duration.isNumeric,
              duration.seconds.isFinite,
              duration.seconds > 0 else { return false }
        return CMTimeCompare(currentTime, duration) >= 0
    }

    func restart(
        url: URL,
        fallbackURL: URL?,
        shouldPlay: Bool,
        preferredPeakBitRate: Double,
        capturesArtworkFrames: Bool
    ) {
        stop()
        configure(url: url, fallbackURL: fallbackURL, shouldPlay: shouldPlay,
                  preferredPeakBitRate: preferredPeakBitRate,
                  capturesArtworkFrames: capturesArtworkFrames)
    }

    private func verifyResumeAdvances(
        url: URL,
        fallbackURL: URL?,
        player: AVPlayer,
        preferredPeakBitRate: Double
    ) {
        resumeVerificationTask?.cancel()
        retriedStalledResume = false
        let startingFrameCount = sampledVideoFrameCount
        resumeVerificationTask = Task { @MainActor [weak self, weak player] in
            do { try await Task.sleep(nanoseconds: 1_500_000_000) }
            catch { return }
            guard let self, !Task.isCancelled, self.shouldPlay,
                  let player, self.player === player,
                  player.currentItem?.status == .readyToPlay else { return }
            guard self.sampledVideoFrameCount == startingFrameCount,
                  !self.retriedStalledResume else { return }
            self.retriedStalledResume = true
            self.restart(
                url: url,
                fallbackURL: fallbackURL,
                shouldPlay: true,
                preferredPeakBitRate: preferredPeakBitRate,
                capturesArtworkFrames: capturesArtworkFrames
            )
        }
    }

    private func startColorSampling(_ output: AVPlayerItemVideoOutput) {
        colorSamplingTask?.cancel()
        colorSamplingTask = Task { @MainActor [weak self, weak output] in
            while !Task.isCancelled {
                guard let self, let output else { return }
                let itemTime = output.itemTime(forHostTime: CACurrentMediaTime())
                if output.hasNewPixelBuffer(forItemTime: itemTime),
                   let buffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil),
                   let color = Self.bottomColor(in: buffer) {
                    self.sampledVideoFrameCount += 1
                    self.hasRenderedFrame = true
                    self.sampledBottomColor = color
                    let now = CACurrentMediaTime()
                    if self.capturesArtworkFrames,
                       (self.sampledFrame == nil || now - self.lastFrameCaptureTime >= 3),
                       let frame = Self.thumbnailFrame(in: buffer) {
                        self.sampledFrame = frame
                        self.sampledFrameRevision += 1
                        self.lastFrameCaptureTime = now
                    }
                }
                do { try await Task.sleep(nanoseconds: 600_000_000) }
                catch { return }
            }
        }
    }

    private static func bottomColor(in pixelBuffer: CVPixelBuffer) -> Color? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard width > 0, height > 0 else { return nil }

        let pixels = baseAddress.assumingMemoryBound(to: UInt8.self)
        let xStep = max(1, width / 28)
        let yStep = max(1, height / 80)
        let firstRow = max(0, height - yStep * 5)
        var red = 0.0
        var green = 0.0
        var blue = 0.0
        var count = 0.0

        for y in stride(from: firstRow, to: height, by: yStep) {
            for x in stride(from: width / 5, to: width * 4 / 5, by: xStep) {
                let offset = y * bytesPerRow + x * 4
                blue += Double(pixels[offset]) / 255
                green += Double(pixels[offset + 1]) / 255
                red += Double(pixels[offset + 2]) / 255
                count += 1
            }
        }
        guard count > 0 else { return nil }
        return Color(red: red / count, green: green / count, blue: blue / count)
    }

    private func seekToStartAndPlay(_ player: AVPlayer) {
        seekGeneration += 1
        let generation = seekGeneration
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            Task { @MainActor [weak self, weak player] in
                guard finished, let self, self.shouldPlay, self.seekGeneration == generation,
                      let player, self.player === player else { return }
                player.playImmediately(atRate: 1)
                if let videoOutput = self.videoOutput { self.startColorSampling(videoOutput) }
            }
        }
    }

    func stop() {
        seekGeneration += 1
        colorSamplingTask?.cancel()
        colorSamplingTask = nil
        resumeVerificationTask?.cancel()
        resumeVerificationTask = nil
        if let videoOutput, let item = player?.currentItem {
            item.remove(videoOutput)
        }
        videoOutput = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        isReady = false
        hasRenderedFrame = false
        itemObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        currentURL = nil
        fallbackURL = nil
        shouldPlay = false
        capturesArtworkFrames = false
        lastFrameCaptureTime = 0
        sampledFrame = nil
        sampledFrameRevision += 1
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
