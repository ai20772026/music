import AVFoundation
import CoreVideo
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
    var preferredPeakBitRate: Double = 100_000_000
    var restartOnForeground = false
    var onEdgeSample: (([Color]) -> Void)? = nil

    private var shouldPlay: Bool {
        isPlaying && !reduceMotion && applicationIsActive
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
            let isActive = UIApplication.shared.applicationState == .active
            applicationIsActive = isActive
            playback.setEdgeSampleHandler(onEdgeSample)
            playback.configure(url: url, fallbackURL: fallbackURL, shouldPlay: isPlaying && !reduceMotion && isActive,
                               preferredPeakBitRate: preferredPeakBitRate)
        }
        .onChange(of: url) { value in
            playback.configure(url: value, fallbackURL: fallbackURL, shouldPlay: shouldPlay,
                               preferredPeakBitRate: preferredPeakBitRate)
        }
        .onChange(of: fallbackURL) { value in
            playback.updateFallbackURL(value)
        }
        .onChange(of: reloadID) { _ in
            playback.restart(url: url, fallbackURL: fallbackURL, shouldPlay: shouldPlay,
                             preferredPeakBitRate: preferredPeakBitRate)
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
        .onDisappear {
            playback.setEdgeSampleHandler(nil)
            playback.stop()
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: playback.isReady)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func resumeForActiveApplication() {
        let wasActive = applicationIsActive
        applicationIsActive = true
        let shouldPlay = isPlaying && !reduceMotion
        if restartOnForeground && !wasActive {
            playback.restart(url: url, fallbackURL: fallbackURL, shouldPlay: shouldPlay,
                             preferredPeakBitRate: preferredPeakBitRate)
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
    private static let edgeSampleInterval: CFTimeInterval = 0.45

    @Published private(set) var player: AVPlayer?
    @Published private(set) var isReady = false

    private var currentURL: URL?
    private var endObserver: NSObjectProtocol?
    private var itemObservation: NSKeyValueObservation?
    private var fallbackURL: URL?
    private var videoOutput: AVPlayerItemVideoOutput?
    private var frameMonitoringTask: Task<Void, Never>?
    private var resumeVerificationTask: Task<Void, Never>?
    private var retriedStalledResume = false
    private var seekGeneration = 0
    private var sampledVideoFrameCount = 0
    private var lastEdgeSampleTime: CFTimeInterval = 0
    private var edgeSampleHandler: (([Color]) -> Void)?
    private var shouldPlay = false
    private var preferredPeakBitRate: Double = 100_000_000

    func setEdgeSampleHandler(_ handler: (([Color]) -> Void)?) {
        edgeSampleHandler = handler
    }

    func configure(url: URL, fallbackURL: URL?, shouldPlay: Bool, preferredPeakBitRate: Double) {
        self.preferredPeakBitRate = preferredPeakBitRate
        if currentURL != url {
            stop()
            currentURL = url
            self.fallbackURL = fallbackURL
            let item = AVPlayerItem(url: url)
            item.preferredMaximumResolution = CGSize(width: 4096, height: 4096)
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
                            preferredPeakBitRate: preferredPeakBitRate
                        )
                        return
                    }
                    guard isReady, self.shouldPlay,
                          let player = self.player else { return }
                    player.playImmediately(atRate: 1)
                    if let videoOutput = self.videoOutput { self.startFrameMonitoring(videoOutput) }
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
                if let videoOutput { startFrameMonitoring(videoOutput) }
            }
        } else {
            seekGeneration += 1
            resumeVerificationTask?.cancel()
            resumeVerificationTask = nil
            frameMonitoringTask?.cancel()
            frameMonitoringTask = nil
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
                    preferredPeakBitRate: preferredPeakBitRate)
            return
        }
        guard item.status != .failed else {
            restart(url: activeURL, fallbackURL: activeFallbackURL, shouldPlay: true,
                    preferredPeakBitRate: preferredPeakBitRate)
            return
        }

        self.shouldPlay = true
        guard item.status == .readyToPlay else {
            player.play()
            if let videoOutput { startFrameMonitoring(videoOutput) }
            return
        }

        if isAtEnd(player, item: item) {
            seekToStartAndPlay(player)
        } else {
            player.playImmediately(atRate: 1)
            if let videoOutput { startFrameMonitoring(videoOutput) }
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

    func restart(url: URL, fallbackURL: URL?, shouldPlay: Bool, preferredPeakBitRate: Double) {
        stop()
        configure(url: url, fallbackURL: fallbackURL, shouldPlay: shouldPlay,
                  preferredPeakBitRate: preferredPeakBitRate)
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
                preferredPeakBitRate: preferredPeakBitRate
            )
        }
    }

    private func startFrameMonitoring(_ output: AVPlayerItemVideoOutput) {
        frameMonitoringTask?.cancel()
        frameMonitoringTask = Task { @MainActor [weak self, weak output] in
            while !Task.isCancelled {
                guard let self, let output else { return }
                let itemTime = output.itemTime(forHostTime: CACurrentMediaTime())
                if output.hasNewPixelBuffer(forItemTime: itemTime),
                   let pixelBuffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) {
                    self.sampledVideoFrameCount += 1
                    let sampleTime = CACurrentMediaTime()
                    if let edgeSampleHandler = self.edgeSampleHandler,
                       sampleTime - self.lastEdgeSampleTime >= Self.edgeSampleInterval {
                        self.lastEdgeSampleTime = sampleTime
                        if let colors = Self.sampleEdgeColors(from: pixelBuffer) {
                            edgeSampleHandler(colors)
                        }
                    }
                }
                do { try await Task.sleep(nanoseconds: 250_000_000) }
                catch { return }
            }
        }
    }

    private static func sampleEdgeColors(from pixelBuffer: CVPixelBuffer) -> [Color]? {
        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard width > 0, height > 0, bytesPerRow >= width * 4 else { return nil }

        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        // Preserve the cover's horizontal light/shadow pattern at its fade boundary.
        let firstRow = min(height - 1, Int(Double(height) * 0.60))
        let endRow = max(firstRow + 1, min(height, Int(Double(height) * 0.72)))
        let rowStep = max(1, (endRow - firstRow) / 3)
        var colors: [Color] = []

        for segment in 0..<7 {
            let firstColumn = width * segment / 7
            let endColumn = max(firstColumn + 1, width * (segment + 1) / 7)
            let columnStep = max(1, (endColumn - firstColumn) / 12)
            var red = 0.0
            var green = 0.0
            var blue = 0.0
            var count = 0
            for row in stride(from: firstRow, to: endRow, by: rowStep) {
                for column in stride(from: firstColumn, to: endColumn, by: columnStep) {
                    let offset = row * bytesPerRow + column * 4
                    blue += Double(bytes[offset]) / 255
                    green += Double(bytes[offset + 1]) / 255
                    red += Double(bytes[offset + 2]) / 255
                    count += 1
                }
            }
            guard count > 0 else { return nil }
            colors.append(Color(red: red / Double(count), green: green / Double(count),
                                blue: blue / Double(count)))
        }
        return colors
    }

    private func seekToStartAndPlay(_ player: AVPlayer) {
        seekGeneration += 1
        let generation = seekGeneration
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            Task { @MainActor [weak self, weak player] in
                guard let self, self.shouldPlay, self.seekGeneration == generation,
                      let player, self.player === player else { return }
                guard finished else {
                    if let url = self.currentURL {
                        self.restart(
                            url: url,
                            fallbackURL: self.fallbackURL,
                            shouldPlay: true,
                            preferredPeakBitRate: self.preferredPeakBitRate
                        )
                    }
                    return
                }
                player.playImmediately(atRate: 1)
                if let videoOutput = self.videoOutput {
                    self.startFrameMonitoring(videoOutput)
                }
                if let url = self.currentURL {
                    self.verifyResumeAdvances(
                        url: url,
                        fallbackURL: self.fallbackURL,
                        player: player,
                        preferredPeakBitRate: self.preferredPeakBitRate
                    )
                }
            }
        }
    }

    func stop() {
        seekGeneration += 1
        frameMonitoringTask?.cancel()
        frameMonitoringTask = nil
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
        itemObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        currentURL = nil
        fallbackURL = nil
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
