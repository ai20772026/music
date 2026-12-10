#if os(iOS)
import AVFoundation
import SwiftUI
import UIKit

struct BilibiliNowPlayingVideo<Artwork: View>: View {
    let track: Track
    let progress: TimeInterval
    let isPlaying: Bool
    @ViewBuilder private let artwork: () -> Artwork
    @StateObject private var playback = BilibiliVideoPlayback()
    @Environment(\.scenePhase) private var scenePhase

    private var videoIsPlaying: Bool {
        isPlaying && scenePhase == .active
    }

    init(
        track: Track,
        progress: TimeInterval,
        isPlaying: Bool,
        @ViewBuilder artwork: @escaping () -> Artwork
    ) {
        self.track = track
        self.progress = progress
        self.isPlaying = isPlaying
        self.artwork = artwork
    }

    var body: some View {
        ZStack {
            artwork()
            if let player = playback.player {
                BilibiliVideoLayer(player: player)
                    .opacity(playback.isReady ? 1 : 0)
                    .animation(.easeInOut(duration: 0.18), value: playback.isReady)
            }
            if playback.isLoading {
                ProgressView("正在加载视频…")
                    .tint(.white)
                    .padding(12)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            if let errorMessage = playback.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(12)
            }
        }
        .clipped()
        .task(id: track.identityKey) {
            await playback.load(track: track, progress: progress, isPlaying: videoIsPlaying)
        }
        .onChange(of: progress) { _ in
            playback.synchronize(progress: progress, isPlaying: videoIsPlaying)
        }
        .onChange(of: isPlaying) { _ in
            playback.synchronize(progress: progress, isPlaying: videoIsPlaying)
        }
        .onChange(of: scenePhase) { _ in
            playback.synchronize(progress: progress, isPlaying: videoIsPlaying)
        }
        .onDisappear {
            playback.stop()
        }
    }
}

@MainActor
private final class BilibiliVideoPlayback: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var isLoading = false
    @Published private(set) var isReady = false
    @Published private(set) var errorMessage: String?

    private var itemObservation: NSKeyValueObservation?
    private var requestID = UUID()
    private var latestProgress: TimeInterval = 0
    private var latestIsPlaying = false
    private var isSeeking = false

    func load(track: Track, progress: TimeInterval, isPlaying: Bool) async {
        stop()
        let request = requestID
        latestProgress = progress
        latestIsPlaying = isPlaying
        guard let reference = track.platformSong?.bilibili, reference.cid > 0 else {
            errorMessage = "比站视频信息不可用"
            return
        }

        isLoading = true
        do {
            let api = BilibiliIOSAPI.shared
            let url = try await api.videoURL(bvid: reference.bvid, cid: reference.cid)
            try Task.checkCancellation()
            guard requestID == request else { return }

            let asset = AVURLAsset(url: url, options: [
                "AVURLAssetHTTPHeaderFieldsKey": api.playerHeaders(),
            ])
            let item = AVPlayerItem(asset: asset)
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            self.player = player
            itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                let ready = item.status == .readyToPlay
                let failed = item.status == .failed
                let message = item.error?.localizedDescription ?? "视频加载失败"
                Task { @MainActor [weak self] in
                    guard let self, self.requestID == request else { return }
                    if ready {
                        self.isLoading = false
                        self.isReady = true
                        self.synchronize(progress: self.latestProgress, isPlaying: self.latestIsPlaying, force: true)
                    } else if failed {
                        self.isLoading = false
                        self.isReady = false
                        self.errorMessage = message
                        self.player?.pause()
                    }
                }
            }
            synchronize(progress: progress, isPlaying: isPlaying, force: true)
        } catch is CancellationError {
            guard requestID == request else { return }
            isLoading = false
        } catch {
            guard requestID == request else { return }
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    func synchronize(progress: TimeInterval, isPlaying: Bool, force: Bool = false) {
        latestProgress = progress.isFinite ? max(0, progress) : 0
        latestIsPlaying = isPlaying
        guard let player else { return }
        guard isReady, !isSeeking else {
            if !isPlaying { player.pause() }
            return
        }

        let currentTime = player.currentTime().seconds
        if force || !currentTime.isFinite || abs(currentTime - latestProgress) > 0.8 {
            isSeeking = true
            player.pause()
            let target = CMTime(seconds: latestProgress, preferredTimescale: 600)
            let request = requestID
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.requestID == request, let player = self.player else { return }
                    self.isSeeking = false
                    if self.latestIsPlaying {
                        player.play()
                    }
                }
            }
        } else if isPlaying {
            if player.rate == 0 { player.play() }
        } else if player.rate != 0 {
            player.pause()
        }
    }

    func stop() {
        requestID = UUID()
        itemObservation = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        isLoading = false
        isReady = false
        errorMessage = nil
        isSeeking = false
    }
}

private struct BilibiliVideoLayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> BilibiliVideoLayerView {
        let view = BilibiliVideoLayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: BilibiliVideoLayerView, context: Context) {
        view.playerLayer.player = player
    }
}

private final class BilibiliVideoLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }
}
#endif
