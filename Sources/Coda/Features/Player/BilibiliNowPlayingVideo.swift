#if os(iOS)
import AVFoundation
import SwiftUI
import UIKit

struct BilibiliNowPlayingVideo<Artwork: View>: View {
    let track: Track
    let progress: TimeInterval
    let isPlaying: Bool
    let showsVideoAsArtwork: Bool
    var onVideoSizeChange: ((CGSize) -> Void)?
    @ViewBuilder private let artwork: () -> Artwork
    @StateObject private var playback = BilibiliVideoPlayback()
    @State private var hasDisplayedVideoFrame = false
    @Environment(\.scenePhase) private var scenePhase

    private var videoIsPlaying: Bool {
        isPlaying && scenePhase == .active
    }

    init(
        track: Track,
        progress: TimeInterval,
        isPlaying: Bool,
        showsVideoAsArtwork: Bool,
        onVideoSizeChange: ((CGSize) -> Void)? = nil,
        @ViewBuilder artwork: @escaping () -> Artwork
    ) {
        self.track = track
        self.progress = progress
        self.isPlaying = isPlaying
        self.showsVideoAsArtwork = showsVideoAsArtwork
        self.onVideoSizeChange = onVideoSizeChange
        self.artwork = artwork
    }

    var body: some View {
        GeometryReader { geometry in
            let sourceSize = playback.videoSize
            let aspectRatio = sourceSize.width / sourceSize.height
            let videoSize: CGSize = {
                guard geometry.size.width > 0, geometry.size.height > 0,
                      aspectRatio.isFinite, aspectRatio > 0 else { return .zero }
                if geometry.size.width / geometry.size.height > aspectRatio {
                    return CGSize(width: geometry.size.height * aspectRatio, height: geometry.size.height)
                }
                return CGSize(width: geometry.size.width, height: geometry.size.width / aspectRatio)
            }()
            ZStack {
                if showsVideoAsArtwork {
                    ZStack {
                        artwork()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                        if let errorMessage = playback.errorMessage {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .padding(10)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                        } else if let player = playback.player {
                            BilibiliVideoLayer(player: player) { isReadyForDisplay in
                                hasDisplayedVideoFrame = isReadyForDisplay
                            }
                            .frame(width: videoSize.width, height: videoSize.height)
                            .opacity(playback.isReady && hasDisplayedVideoFrame ? 1 : 0)
                            .animation(.easeInOut(duration: 0.18), value: hasDisplayedVideoFrame)
                        }
                        if playback.isLoading || (playback.isReady && !hasDisplayedVideoFrame) {
                            ProgressView("正在加载视频…")
                                .tint(.white)
                                .padding(12)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    artwork()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .task(id: track.identityKey) {
            hasDisplayedVideoFrame = false
            await playback.load(track: track, progress: progress, isPlaying: videoIsPlaying)
        }
        .onChange(of: playback.videoSize) { size in
            onVideoSizeChange?(size)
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

struct BilibiliNowPlayingMetadata: View {
    let track: Track
    @State private var video: BilibiliVideo?
    @State private var chapters: [BilibiliChapter] = []
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var requestID = UUID()

    private var selectedPart: BilibiliVideo.Part? {
        guard let reference = track.platformSong?.bilibili,
              let video else { return nil }
        return video.selectionParts.first(where: {
            $0.cid == reference.cid && ($0.videoBVID ?? video.bvid) == reference.bvid
        })
    }

    var body: some View {
        Group {
            if let video {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        BilibiliCreatorAvatar(url: video.uploaderAvatarURL, size: 22)
                        Text(video.uploader)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(BilibiliMetadataFormat.count(video.playCount)) 播放")
                            .lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))

                    HStack(spacing: 10) {
                        if let publishedAt = video.publishedAt {
                            Label(BilibiliMetadataFormat.date(publishedAt), systemImage: "calendar")
                        }
                        Label(BilibiliMetadataFormat.duration(video.totalDuration), systemImage: "clock")
                    }
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.66))

                    if video.selectionParts.count > 1 {
                        let selectionIndex = selectedPart.flatMap { selected in
                            video.selectionParts.firstIndex(where: { $0.id == selected.id })
                        }
                        Menu {
                            ForEach(Array(video.selectionParts.enumerated()), id: \.element.id) { index, part in
                                Button {
                                    do {
                                        try BilibiliPlaybackController.shared.play(video: video, part: part)
                                    } catch {
                                        errorMessage = error.localizedDescription
                                    }
                                } label: {
                                    let title = video.season.count > 1
                                        ? "\(index + 1). \(part.title)"
                                        : "\(part.page). \(part.title)"
                                    if selectedPart?.id == part.id {
                                        Label(title, systemImage: "checkmark")
                                    } else {
                                        Text(title)
                                    }
                                }
                            }
                        } label: {
                            Label(
                                selectionIndex.map {
                                    "\(video.season.count > 1 ? "选集" : "分P") \($0 + 1)/\(video.selectionParts.count)"
                                } ?? (video.season.count > 1 ? "选择选集" : "选择分P"),
                                systemImage: "list.number"
                            )
                            .lineLimit(1)
                        }
                        .accessibilityLabel(video.season.count > 1 ? "选择视频选集" : "选择视频分 P")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.66))
                    }
                    if !chapters.isEmpty {
                        Menu {
                            ForEach(chapters) { chapter in
                                Button {
                                    PlayerService.shared.seek(to: chapter.start)
                                } label: {
                                    Text("\(BilibiliMetadataFormat.duration(chapter.start)) · \(chapter.title)")
                                }
                            }
                        } label: {
                            Label("时间选集 \(chapters.count)", systemImage: "list.number")
                                .lineLimit(1)
                        }
                        .accessibilityLabel("选择视频时间选集")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.66))
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption2)
                            .foregroundStyle(.red.opacity(0.9))
                            .lineLimit(2)
                    }
                }
            } else if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white.opacity(0.75))
            } else if let errorMessage {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(2)
            }
        }
        .task(id: track.identityKey) {
            guard let reference = track.platformSong?.bilibili else { return }
            let request = UUID()
            requestID = request
            video = nil
            chapters = []
            isLoading = true
            errorMessage = nil
            defer {
                if requestID == request { isLoading = false }
            }
            do {
                let result = try await BilibiliPlaybackController.shared.videoDetails(bvid: reference.bvid)
                try Task.checkCancellation()
                guard requestID == request else { return }
                video = result
                let metadata = try await BilibiliIOSAPI.shared.chaptersAndSubtitles(
                    bvid: reference.bvid,
                    cid: reference.cid
                )
                try Task.checkCancellation()
                guard requestID == request else { return }
                chapters = metadata.chapters
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, requestID == request else { return }
                errorMessage = error.localizedDescription
            }
        }
    }
}

@MainActor
private final class BilibiliVideoPlayback: ObservableObject {
    private enum VideoSource: Equatable {
        case progressive
        case dash
    }

    @Published private(set) var player: AVPlayer?
    @Published private(set) var isLoading = false
    @Published private(set) var isReady = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var videoSize = CGSize(width: 16, height: 9)

    private var itemObservation: NSKeyValueObservation?
    private var presentationSizeObservation: NSKeyValueObservation?
    private var readinessTimeoutTask: Task<Void, Never>?
    private var requestID = UUID()
    private var latestProgress: TimeInterval = 0
    private var latestIsPlaying = false
    private var isSeeking = false
    private var streamURLs: [URL] = []
    private var streamIndex = 0
    private var currentSource: VideoSource = .progressive
    private var hasTriedProgressive = false
    private var hasTriedDASH = false
    private var currentReference: BilibiliTrackReference?
    private var synchronizationTask: Task<Void, Never>?

    func load(track: Track, progress: TimeInterval, isPlaying: Bool) async {
        stop()
        let request = requestID
        latestProgress = progress
        latestIsPlaying = isPlaying
        guard let reference = track.platformSong?.bilibili, reference.cid > 0 else {
            errorMessage = "比站视频信息不可用"
            return
        }
        currentReference = reference
        startSynchronization()

        isLoading = true
        let api = BilibiliIOSAPI.shared
        do {
            try await installProgressiveSource(
                api: api,
                reference: reference,
                request: request
            )
        } catch is CancellationError {
            guard requestID == request else { return }
            isLoading = false
        } catch {
            let progressiveError = error
            do {
                try await installDASHSource(
                    api: api,
                    reference: reference,
                    request: request
                )
            } catch is CancellationError {
                guard requestID == request else { return }
                isLoading = false
            } catch {
                guard requestID == request else { return }
                isLoading = false
                errorMessage = "\(progressiveError.localizedDescription); \(error.localizedDescription)"
            }
        }
    }

    private func installProgressiveSource(
        api: BilibiliIOSAPI,
        reference: BilibiliTrackReference,
        request: UUID
    ) async throws {
        hasTriedProgressive = true
        currentSource = .progressive
        let segments = try await api.progressiveVideoSegments(
            bvid: reference.bvid,
            cid: reference.cid
        )
        try Task.checkCancellation()
        guard requestID == request else { throw CancellationError() }
        guard let firstSegment = segments.first else { throw BilibiliAPIError.noVideo }
        streamIndex = 0
        if segments.count == 1, let url = firstSegment.first {
            streamURLs = firstSegment
            installPlayer(url, api: api, request: request)
        } else {
            streamURLs = []
            installProgressiveComposition(segments, api: api, request: request)
        }
    }

    private func installDASHSource(
        api: BilibiliIOSAPI,
        reference: BilibiliTrackReference,
        request: UUID
    ) async throws {
        hasTriedDASH = true
        currentSource = .dash
        let urls = try await api.videoURLs(bvid: reference.bvid, cid: reference.cid)
        try Task.checkCancellation()
        guard requestID == request else { throw CancellationError() }
        streamURLs = urls
        streamIndex = 0
        installPlayer(urls[0], api: api, request: request)
    }

    private func installProgressiveComposition(
        _ segments: [[URL]],
        api: BilibiliIOSAPI,
        request: UUID
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let composition = AVMutableComposition()
                guard let compositionTrack = composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) else {
                    throw BilibiliAPIError.noVideo
                }
                var insertionTime = CMTime.zero
                for candidates in segments {
                    var inserted = false
                    var lastError: Error?
                    for url in candidates {
                        let asset = AVURLAsset(url: url, options: [
                            "AVURLAssetHTTPHeaderFieldsKey": api.playerHeaders(),
                        ])
                        do {
                            let sourceTracks = try await asset.loadTracks(withMediaType: .video)
                            guard let sourceTrack = sourceTracks.first else {
                                throw BilibiliAPIError.noVideo
                            }
                            let duration = try await asset.load(.duration)
                            guard duration.seconds.isFinite, duration.seconds > 0 else {
                                throw BilibiliAPIError.noVideo
                            }
                            if insertionTime.seconds == 0 {
                                compositionTrack.preferredTransform = sourceTrack.preferredTransform
                            }
                            try compositionTrack.insertTimeRange(
                                CMTimeRange(start: .zero, duration: duration),
                                of: sourceTrack,
                                at: insertionTime
                            )
                            insertionTime = CMTimeAdd(insertionTime, duration)
                            inserted = true
                            break
                        } catch {
                            lastError = error
                        }
                    }
                    guard inserted else { throw lastError ?? BilibiliAPIError.noVideo }
                }
                guard insertionTime.seconds.isFinite, insertionTime.seconds > 0 else {
                    throw BilibiliAPIError.noVideo
                }
                guard self.requestID == request else { return }
                self.installPlayer(AVPlayerItem(asset: composition), request: request)
            } catch {
                guard self.requestID == request else { return }
                self.retryVideoSource(request: request, reason: error.localizedDescription)
            }
        }
    }

    private func installPlayer(_ url: URL, api: BilibiliIOSAPI, request: UUID) {
        let asset = AVURLAsset(url: url, options: [
            "AVURLAssetHTTPHeaderFieldsKey": api.playerHeaders(),
        ])
        installPlayer(AVPlayerItem(asset: asset), request: request)
    }

    private func installPlayer(_ item: AVPlayerItem, request: UUID) {
        itemObservation = nil
        presentationSizeObservation = nil
        readinessTimeoutTask?.cancel()
        readinessTimeoutTask = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)

        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        self.player = player
        isLoading = true
        isReady = false
        isSeeking = false
        errorMessage = nil
        itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            let ready = item.status == .readyToPlay
            let failed = item.status == .failed
            let message = item.error?.localizedDescription ?? "视频加载失败"
            Task { @MainActor [weak self] in
                guard let self, self.requestID == request,
                      let currentItem = self.player?.currentItem, currentItem === item else { return }
                if ready {
                    self.updateVideoSize(item.presentationSize)
                    self.readinessTimeoutTask?.cancel()
                    self.readinessTimeoutTask = nil
                    self.isLoading = false
                    self.isReady = true
                    self.synchronize(progress: self.latestProgress, isPlaying: self.latestIsPlaying, force: true)
                } else if failed {
                    self.retryVideoSource(request: request, reason: message)
                }
            }
        }
        presentationSizeObservation = item.observe(\.presentationSize, options: [.initial, .new]) { [weak self] item, _ in
            let size = item.presentationSize
            Task { @MainActor [weak self] in
                guard let self, self.requestID == request,
                      self.player?.currentItem === item else { return }
                self.updateVideoSize(size)
            }
        }
        readinessTimeoutTask = Task { @MainActor [weak self, weak player] in
            do { try await Task.sleep(for: .seconds(10)) }
            catch { return }
            guard let self, let player, self.player === player,
                  self.requestID == request, !self.isReady else { return }
            self.retryVideoSource(request: request, reason: "视频加载超时")
        }
        synchronize(progress: latestProgress, isPlaying: latestIsPlaying, force: true)
    }

    private func updateVideoSize(_ size: CGSize) {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
        videoSize = size
    }

    private func retryVideoSource(request: UUID, reason: String) {
        readinessTimeoutTask?.cancel()
        readinessTimeoutTask = nil
        isLoading = false
        isReady = false
        player?.pause()
        if streamIndex + 1 < streamURLs.count {
            streamIndex += 1
            installPlayer(streamURLs[streamIndex], api: BilibiliIOSAPI.shared, request: request)
            return
        }
        guard let currentReference else {
            errorMessage = reason
            return
        }
        let shouldTryProgressive = currentSource == .dash && !hasTriedProgressive
        let shouldTryDASH = currentSource == .progressive && !hasTriedDASH
        guard shouldTryProgressive || shouldTryDASH else {
            errorMessage = reason
            return
        }
        isLoading = true
        itemObservation = nil
        player?.replaceCurrentItem(with: nil)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                if shouldTryProgressive {
                    try await self.installProgressiveSource(
                        api: BilibiliIOSAPI.shared,
                        reference: currentReference,
                        request: request
                    )
                } else {
                    try await self.installDASHSource(
                        api: BilibiliIOSAPI.shared,
                        reference: currentReference,
                        request: request
                    )
                }
            } catch {
                guard self.requestID == request else { return }
                self.isLoading = false
                self.errorMessage = "\(reason); \(error.localizedDescription)"
            }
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
        let drift = currentTime - latestProgress
        if force || !currentTime.isFinite || abs(drift) > 0.7 {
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
                    self.synchronize(progress: self.latestProgress, isPlaying: self.latestIsPlaying)
                }
            }
        } else if isPlaying {
            let correctedRate: Float = abs(drift) > 0.12 ? (drift > 0 ? 0.97 : 1.03) : 1
            if player.rate == 0 {
                player.playImmediately(atRate: correctedRate)
            } else if abs(player.rate - correctedRate) > 0.005 {
                player.rate = correctedRate
            }
        } else if player.rate != 0 {
            player.pause()
        }
    }

    private func startSynchronization() {
        synchronizationTask?.cancel()
        synchronizationTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self else { return }
                self.synchronize(
                    progress: PlayerService.shared.livePlaybackTime,
                    isPlaying: self.latestIsPlaying
                )
            }
        }
    }

    func stop() {
        requestID = UUID()
        synchronizationTask?.cancel()
        synchronizationTask = nil
        itemObservation = nil
        presentationSizeObservation = nil
        readinessTimeoutTask?.cancel()
        readinessTimeoutTask = nil
        streamURLs = []
        streamIndex = 0
        currentSource = .progressive
        hasTriedProgressive = false
        hasTriedDASH = false
        currentReference = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        isLoading = false
        isReady = false
        videoSize = CGSize(width: 16, height: 9)
        errorMessage = nil
        isSeeking = false
    }
}

private struct BilibiliVideoLayer: UIViewRepresentable {
    let player: AVPlayer

    var onReadyForDisplay: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onReadyForDisplay: onReadyForDisplay)
    }

    func makeUIView(context: Context) -> BilibiliVideoLayerView {
        let view = BilibiliVideoLayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        context.coordinator.observe(view.playerLayer)
        return view
    }

    func updateUIView(_ view: BilibiliVideoLayerView, context: Context) {
        context.coordinator.onReadyForDisplay = onReadyForDisplay
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
            let onReadyForDisplay = context.coordinator.onReadyForDisplay
            Task { @MainActor in onReadyForDisplay(false) }
        }
    }

    final class Coordinator {
        var onReadyForDisplay: (Bool) -> Void
        private var observation: NSKeyValueObservation?

        init(onReadyForDisplay: @escaping (Bool) -> Void) {
            self.onReadyForDisplay = onReadyForDisplay
        }

        func observe(_ layer: AVPlayerLayer) {
            observation = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
                let ready = layer.isReadyForDisplay
                Task { @MainActor [weak self] in
                    self?.onReadyForDisplay(ready)
                }
            }
        }
    }
}

private final class BilibiliVideoLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }
}
#endif
