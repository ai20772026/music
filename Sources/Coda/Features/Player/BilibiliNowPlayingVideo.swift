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
    @State private var showsPages = false
    @State private var pageVideo: BilibiliVideo?
    @State private var pageSwitchError: String?
    @State private var isSwitchingPage = false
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
                        if let pageVideo, pageVideo.selectionCount > 1 {
                            VStack {
                                Spacer()
                                HStack {
                                    Spacer()
                                    Button {
                                        showsPages = true
                                    } label: {
                                        Label(
                                            pageVideo.season.count > 1
                                                ? "选集 \(pageVideo.selectionCount)"
                                                : "分P \(pageVideo.selectionCount)",
                                            systemImage: "list.number"
                                        )
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 7)
                                            .background(.ultraThinMaterial, in: Capsule())
                                    }
                                    .accessibilityLabel("打开视频分P列表")
                                }
                            }
                            .padding(.bottom, 10)
                            .padding(.trailing, 10)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    artwork()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                    if let pageVideo, pageVideo.selectionCount > 1 {
                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                Button {
                                    showsPages = true
                                } label: {
                                    Label(
                                        pageVideo.season.count > 1
                                            ? "选集 \(pageVideo.selectionCount)"
                                            : "分P \(pageVideo.selectionCount)",
                                        systemImage: "list.number"
                                    )
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(.ultraThinMaterial, in: Capsule())
                                }
                                .accessibilityLabel("打开视频分P列表")
                            }
                        }
                        .padding(.bottom, 10)
                        .padding(.trailing, 10)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .task(id: track.identityKey) {
            hasDisplayedVideoFrame = false
            pageVideo = nil
            if let reference = track.platformSong?.bilibili {
                do {
                    let video = try await BilibiliPlaybackController.shared.videoDetails(
                        bvid: reference.bvid
                    )
                    try Task.checkCancellation()
                    pageVideo = video
                } catch {
                    if !Task.isCancelled { pageVideo = nil }
                }
            }
        }
        .task(id: track.identityKey) {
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
        .sheet(isPresented: $showsPages) {
            if let pageVideo, pageVideo.selectionCount > 1 {
                let reference = track.platformSong?.bilibili
                NavigationStack {
                    List {
                        if let pageSwitchError {
                            Section {
                                Label(pageSwitchError, systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.red)
                            }
                        }
                        ForEach(Array(pageVideo.selectionParts.enumerated()), id: \.element.id) { index, part in
                            let isCurrent = part.cid == reference?.cid
                                && (part.videoBVID ?? pageVideo.bvid) == reference?.bvid
                            Button {
                                switchPage(part, in: pageVideo)
                            } label: {
                                HStack(spacing: 12) {
                                    Text(pageVideo.season.count > 1 ? "E\(index + 1)" : "P\(part.page)")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(minWidth: 38, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(part.title.isEmpty ? pageVideo.title : part.title)
                                            .lineLimit(2)
                                        Text(BilibiliMetadataFormat.duration(
                                            pageVideo.playbackDuration(for: part)
                                        ))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if isCurrent {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.tint)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(isSwitchingPage)
                            .listRowBackground(isCurrent ? Color.accentColor.opacity(0.12) : Color.clear)
                        }
                    }
                    .navigationTitle(pageVideo.season.count > 1 ? "选集列表" : "分P列表")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { showsPages = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    private func switchPage(_ part: BilibiliVideo.Part, in video: BilibiliVideo) {
        guard !isSwitchingPage else { return }
        isSwitchingPage = true
        pageSwitchError = nil
        Task {
            defer { isSwitchingPage = false }
            do {
                try await BilibiliPlaybackController.shared.switchPage(
                    video: video,
                    to: part,
                    validatesVideo: false
                )
                showsPages = false
            } catch {
                pageSwitchError = error.localizedDescription
            }
        }
    }
}

struct BilibiliNowPlayingMetadata: View {
    let track: Track
    @AppStorage("bilibiliNowPlayingVideoEnabled") private var videoPlaybackEnabled = false
    @State private var video: BilibiliVideo?
    @State private var chapters: [BilibiliChapter] = []
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var isSwitchingPage = false
    @State private var switchingPageID: String?
    @State private var pageSwitchError: String?
    @State private var showsPages = false
    @State private var pageSwitchTask: Task<Void, Never>?
    @State private var pageSwitchRequestID = UUID()
    @State private var requestID = UUID()

    private var selectedPart: BilibiliVideo.Part? {
        guard let reference = track.platformSong?.bilibili,
              let video else { return nil }
        return video.selectionParts.first(where: {
            $0.cid == reference.cid && ($0.videoBVID ?? video.bvid) == reference.bvid
        })
    }

    private var selectedPage: BilibiliVideo.Part? {
        guard let reference = track.platformSong?.bilibili,
              let video else { return nil }
        return video.pages.first(where: {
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

                    if video.season.count > 1 {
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
                                    let title = "\(index + 1). \(part.title)"
                                    if selectedPart?.id == part.id {
                                        Label(title, systemImage: "checkmark")
                                    } else {
                                        Text(title)
                                    }
                                }
                            }
                        } label: {
                            Label(
                                selectionIndex.map { "选集 \($0 + 1)/\(video.season.count)" } ?? "选择选集",
                                systemImage: "list.number"
                            )
                            .lineLimit(1)
                        }
                        .accessibilityLabel("选择视频选集")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.66))
                    }
                    if video.pages.count > 1 {
                        Button {
                            showsPages = true
                        } label: {
                            Label(
                                selectedPage.map { "分P \($0.page)/\(video.pages.count)" } ?? "选择分P",
                                systemImage: "list.number"
                            )
                            .lineLimit(1)
                        }
                        .accessibilityLabel("打开视频分 P 列表")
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
            pageSwitchTask?.cancel()
            pageSwitchTask = nil
            pageSwitchRequestID = UUID()
            isSwitchingPage = false
            switchingPageID = nil
            pageSwitchError = nil
            showsPages = false
            video = nil
            chapters = BilibiliIOSAPI.savedCommentChapters(bvid: reference.bvid, cid: reference.cid)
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
                chapters = metadata.chapters.isEmpty
                    ? BilibiliIOSAPI.savedCommentChapters(bvid: reference.bvid, cid: reference.cid)
                    : metadata.chapters
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, requestID == request else { return }
                chapters = BilibiliIOSAPI.savedCommentChapters(bvid: reference.bvid, cid: reference.cid)
                errorMessage = chapters.isEmpty ? error.localizedDescription : nil
            }
        }
        .sheet(isPresented: $showsPages) {
            if let video, video.pages.count > 1 {
                NavigationStack {
                    List {
                        if let pageSwitchError {
                            Section {
                                Label(
                                    "切换失败：\(pageSwitchError)",
                                    systemImage: "exclamationmark.triangle.fill"
                                )
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                        }
                        ForEach(video.pages) { part in
                            let isCurrent = selectedPage?.id == part.id
                            Button {
                                switchPage(part, in: video)
                            } label: {
                                HStack(spacing: 12) {
                                    Text("P\(part.page)")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(minWidth: 38, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(part.title.isEmpty ? video.title : part.title)
                                            .font(.body)
                                            .lineLimit(2)
                                        Text(BilibiliMetadataFormat.duration(video.playbackDuration(for: part)))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 4)
                                    if isCurrent {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.tint)
                                    } else if switchingPageID == part.id {
                                        ProgressView()
                                            .controlSize(.small)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(isSwitchingPage)
                            .listRowBackground(
                                isCurrent ? Color.accentColor.opacity(0.12) : Color.clear
                            )
                        }
                    }
                    .navigationTitle("分P列表")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { showsPages = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            } else {
                ProgressView()
                    .presentationDetents([.medium])
            }
        }
    }

    private func switchPage(_ part: BilibiliVideo.Part, in video: BilibiliVideo) {
        guard !isSwitchingPage else { return }
        isSwitchingPage = true
        switchingPageID = part.id
        pageSwitchError = nil
        let request = UUID()
        pageSwitchRequestID = request
        pageSwitchTask = Task {
            defer {
                if pageSwitchRequestID == request {
                    isSwitchingPage = false
                    switchingPageID = nil
                    pageSwitchTask = nil
                }
            }
            do {
                try await BilibiliPlaybackController.shared.switchPage(
                    video: video,
                    to: part,
                    validatesVideo: videoPlaybackEnabled
                )
                guard pageSwitchRequestID == request else { return }
                showsPages = false
            } catch is CancellationError {
                return
            } catch {
                if pageSwitchRequestID == request {
                    pageSwitchError = error.localizedDescription
                }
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
