import Combine
import OSLog
import SwiftUI

/// Shares the current track artwork and palette between app surfaces.
@MainActor
final class NowPlayingArtworkStore: ObservableObject {
    typealias ImageLoader = (URL, @escaping ImageCache.CachedImageHandler) async -> PlatformImage?

    @Published private(set) var colors: ArtworkColors = .fallback
    @Published private(set) var artwork: PlatformImage?
    @Published private(set) var trackID: Int?
    @Published private(set) var animatedArtworkURL: URL?
    @Published private(set) var animatedArtworkTallURL: URL?
    @Published private(set) var animatedArtworkRevision = 0
    @Published private(set) var isAnimatedArtworkLoading = false

    private struct Request: Equatable {
        let trackID: Int
        let artworkURL: String?
        let imageURL: URL?
        let artist: String?
        let album: String?
        let title: String?
    }

    private let imageLoader: ImageLoader
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Coda", category: "AnimatedArtwork")
    private var request: Request?
    private var loadTask: Task<Void, Never>?
    private var animatedArtworkTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var artworkURL: String?
    private var artist: String?
    private var album: String?
    private var title: String?
    private var artworkIsNeeded = false
    private var playbackProgressTrackID: Int?
    private var lastPlaybackProgress: TimeInterval?

    init(
        player: PlayerService?,
        imageLoader: @escaping ImageLoader = { url, onCachedImage in
            await ImageCache.shared.image(for: url, onCachedImage: onCachedImage)
        }
    ) {
        self.imageLoader = imageLoader

        if let player {
            player.$currentTrack
                .sink { [weak self] track in
                    self?.update(
                        trackID: track?.id,
                        artworkURL: track?.album.picUrl,
                        artist: track?.artists.first(where: {
                            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        })?.name ?? track?.artistNames,
                        album: track?.album.name,
                        title: track?.name
                    )
                }
                .store(in: &cancellables)

            #if os(iOS)
            player.clock.$progress
                .sink { [weak self, weak player] progress in
                    guard let player else { return }
                    self?.observePlaybackProgress(progress, trackID: player.currentTrack?.id)
                }
                .store(in: &cancellables)
            #else
            player.$progress
                .sink { [weak self, weak player] progress in
                    guard let player else { return }
                    self?.observePlaybackProgress(progress, trackID: player.currentTrack?.id)
                }
                .store(in: &cancellables)
            #endif
        }

        #if os(iOS)
        SettingsManager.shared.$animatedArtworkEnabled
            .dropFirst()
            .sink { [weak self] isEnabled in
                self?.animatedArtworkSettingChanged(isEnabled)
            }
            .store(in: &cancellables)
        #endif
    }

    convenience init() {
        self.init(player: PlayerService.shared)
    }

    func update(
        trackID: Int?,
        artworkURL: String?,
        artist: String? = nil,
        album: String? = nil,
        title: String? = nil
    ) {
        guard self.trackID != trackID
                || self.artworkURL != artworkURL
                || self.artist != artist
                || self.album != album
                || self.title != title else { return }

        if self.trackID != trackID {
            playbackProgressTrackID = trackID
            lastPlaybackProgress = nil
        }
        cancelArtworkLoad()
        self.trackID = trackID
        self.artworkURL = artworkURL
        self.artist = artist
        self.album = album
        self.title = title
        animatedArtworkURL = nil
        animatedArtworkTallURL = nil
        isAnimatedArtworkLoading = false
        // Keep the visible artwork and tint until its replacement is ready.
        // Clearing a stopped queue still releases the previous track's assets.
        if trackID == nil {
            artwork = nil
            colors = .fallback
        }

        loadArtworkForCurrentTrack()
    }

    func observePlaybackProgress(_ progress: TimeInterval, trackID: Int?) {
        guard self.trackID == trackID else { return }
        guard playbackProgressTrackID == trackID else {
            playbackProgressTrackID = trackID
            lastPlaybackProgress = progress
            return
        }

        if artworkIsNeeded,
           let lastPlaybackProgress,
           lastPlaybackProgress - progress > 1 {
            animatedArtworkRevision += 1
        }
        lastPlaybackProgress = progress
    }

    func setArtworkNeeded(_ artworkIsNeeded: Bool) {
        guard self.artworkIsNeeded != artworkIsNeeded else { return }
        self.artworkIsNeeded = artworkIsNeeded

        if artworkIsNeeded {
            loadArtworkForCurrentTrack()
        } else {
            cancelArtworkLoad()
            artwork = nil
            colors = .fallback
            animatedArtworkURL = nil
            animatedArtworkTallURL = nil
            isAnimatedArtworkLoading = false
        }
    }

    private func loadArtworkForCurrentTrack(forceRefreshAnimated: Bool = false) {
        guard artworkIsNeeded, let trackID else { return }

        let request = Request(
            trackID: trackID,
            artworkURL: artworkURL,
            imageURL: artworkURL?.resizedImageURL(1536),
            artist: artist,
            album: album,
            title: title
        )
        self.request = request

        if let imageURL = request.imageURL {
            let imageLoader = imageLoader
            loadTask = Task { [weak self] in
                let image = await imageLoader(imageURL) { [weak self] preview in
                    guard !Task.isCancelled, let self, self.request == request else { return }
                    self.artwork = preview
                    self.colors = ArtworkPalette.extract(from: preview, cacheKey: request.artworkURL ?? imageURL.absoluteString)
                }
                guard !Task.isCancelled,
                      let self,
                      self.request == request else {
                    return
                }

                self.loadTask = nil
                guard let image else { return }
                self.artwork = image
                self.colors = ArtworkPalette.extract(from: image, cacheKey: request.artworkURL ?? imageURL.absoluteString)
            }
        }

        #if os(iOS)
        loadAnimatedArtwork(for: request, forceRefresh: forceRefreshAnimated)
        #endif
    }

    private func cancelArtworkLoad() {
        loadTask?.cancel()
        loadTask = nil
        animatedArtworkTask?.cancel()
        animatedArtworkTask = nil
        request = nil
        isAnimatedArtworkLoading = false
    }

    #if os(iOS)
    func refreshAnimatedArtwork(forceRefresh: Bool = false) {
        guard artworkIsNeeded, let request else { return }
        guard forceRefresh || (animatedArtworkURL == nil && animatedArtworkTask == nil) else { return }
        animatedArtworkTask?.cancel()
        animatedArtworkTask = nil
        loadAnimatedArtwork(for: request, forceRefresh: forceRefresh)
    }

    private func animatedArtworkSettingChanged(_ isEnabled: Bool) {
        animatedArtworkTask?.cancel()
        animatedArtworkTask = nil
        animatedArtworkURL = nil
        animatedArtworkTallURL = nil
        isAnimatedArtworkLoading = false
        guard isEnabled, artworkIsNeeded, let request else { return }
        loadAnimatedArtwork(for: request)
    }

    private func loadAnimatedArtwork(for request: Request, forceRefresh: Bool = false) {
        guard SettingsManager.shared.animatedArtworkEnabled,
              let artist = request.artist?.trimmingCharacters(in: .whitespacesAndNewlines),
              !artist.isEmpty else { return }
        let album = request.album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = request.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !album.isEmpty || !title.isEmpty else { return }

        isAnimatedArtworkLoading = true
        animatedArtworkTask = Task { [weak self] in
            do {
                let result = try await AnimatedArtworkAPI.shared.searchMotionArtwork(
                    artist: artist,
                    title: title,
                    album: album.isEmpty ? nil : album,
                    forceRefresh: forceRefresh
                )
                guard !Task.isCancelled, let self, self.request == request else { return }
                if result?.preferredURL != nil {
                    let squareURL = result?.squareURL
                    let tallURL = result?.tallURL
                    if forceRefresh,
                       self.animatedArtworkURL == squareURL,
                       self.animatedArtworkTallURL == tallURL {
                        self.animatedArtworkRevision += 1
                    }
                    self.animatedArtworkURL = squareURL
                    self.animatedArtworkTallURL = tallURL
                } else if !forceRefresh {
                    self.animatedArtworkURL = nil
                    self.animatedArtworkTallURL = nil
                }
                self.animatedArtworkTask = nil
                self.isAnimatedArtworkLoading = false
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self, self.request == request else { return }
                self.animatedArtworkTask = nil
                self.isAnimatedArtworkLoading = false
                self.logger.error("Animated artwork lookup failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
    #endif
}
