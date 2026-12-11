#if os(iOS)
import CoreImage.CIFilterBuiltins
import Combine
import SwiftUI

struct BilibiliFlowingCardBackground: View {
    var variant = 0

    var body: some View {
        GeometryReader { geometry in
            FlowingPaletteArtwork(
                palette: BilibiliPlatformStyle.palette,
                paletteKey: BilibiliPlatformStyle.paletteKey,
                variant: variant,
                size: geometry.size
            )
            .overlay(Color.black.opacity(0.16))
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private enum BilibiliSection: String, CaseIterable, Identifiable {
    case recommended = "推荐"
    case dynamic = "动态"
    case favorites = "收藏夹"
    case search = "搜索"

    var id: String { rawValue }
}

private struct BilibiliVideoTrackEntry: Identifiable {
    let video: BilibiliVideo
    let track: Track
    var id: String { String(track.id) }
}

@MainActor
private enum BilibiliMetadataMatcher {
    static func match(for track: Track) async throws -> ProviderSong? {
        guard let reference = track.platformSong?.bilibili else { return nil }
        let queries = [reference.partTitle, track.name]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .reduce(into: [String]()) { result, query in
                if !result.contains(where: { normalize($0) == normalize(query) }) {
                    result.append(query)
                }
            }
        guard !queries.isEmpty else { return nil }

        var candidates: [ProviderSong] = []
        var firstError: Error?
        for query in queries.prefix(2) {
            do {
                candidates.append(contentsOf: try await QQMusicAPI.shared.searchSongs(keyword: query, limit: 10))
            } catch {
                if firstError == nil { firstError = error }
            }
            do {
                candidates.append(contentsOf: try await KugouMusicAPI.shared.searchSongs(keyword: query, limit: 10))
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        guard !candidates.isEmpty else {
            if let firstError { throw firstError }
            return nil
        }

        let normalizedTitles = queries.map(normalize).filter { !$0.isEmpty }
        guard !normalizedTitles.isEmpty else { return nil }
        var bestSong: ProviderSong?
        var bestScore = 0.0
        for song in candidates {
            let candidateTitle = normalize(song.name)
            guard !candidateTitle.isEmpty else { continue }
            let exactTitle = normalizedTitles.contains(candidateTitle)
            let titleContained = candidateTitle.count >= 3 && normalizedTitles.contains {
                $0.contains(candidateTitle) || candidateTitle.contains($0)
            }
            let durationDifference = track.duration > 0 && song.duration > 0
                ? abs(track.duration - song.duration)
                : 0
            let durationMatches = track.duration > 0 && song.duration > 0 && durationDifference <= 3
            let score = exactTitle ? 1 + (durationDifference <= 5 ? 0.1 : 0)
                : (titleContained && durationMatches ? 0.8 : 0)
            if score > bestScore {
                bestSong = song
                bestScore = score
            }
        }
        return bestSong
    }

    private static func normalize(_ value: String) -> String {
        String(value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber })
    }
}

private enum BilibiliPageDestination: Identifiable {
    case video(BilibiliVideo)
    case creator(BilibiliCreator)

    var id: String {
        switch self {
        case .video(let video): "video:\(video.id)"
        case .creator(let creator): "creator:\(creator.id)"
        }
    }
}

enum BilibiliMetadataFormat {
    static func count(_ value: Int64) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: max(0, value)), number: .decimal)
    }

    static func date(_ value: Date) -> String {
        value.formatted(date: .abbreviated, time: .omitted)
    }

    static func duration(_ value: TimeInterval) -> String {
        let total = max(0, Int(value))
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}

struct BilibiliCreatorAvatar: View {
    let url: URL?
    var size: CGFloat

    var body: some View {
        CachedAsyncImage(url: url) {
            Circle()
                .fill(Color.primary.opacity(0.08))
                .overlay {
                    Image(systemName: "person.fill")
                        .foregroundStyle(.secondary)
                }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

struct BilibiliSearchTabPicker: View {
    @Binding var selection: BilibiliSearchTab

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            ForEach(BilibiliSearchTab.allCases) { tab in
                Button {
                    selection = tab
                } label: {
                    Text(tab.rawValue)
                        .font(Theme.Typography.caption.weight(selection == tab ? .semibold : .medium))
                        .foregroundStyle(selection == tab ? BilibiliPlatformStyle.accentColor : Color.primary)
                        .padding(.horizontal, Theme.Spacing.component)
                        .padding(.vertical, Theme.Spacing.small)
                        .background(selection == tab
                                    ? BilibiliPlatformStyle.accentColor.opacity(0.15)
                                    : Color.primary.opacity(0.055), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(
                                selection == tab ? BilibiliPlatformStyle.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                lineWidth: 0.8
                            )
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Layout.contentInset)
        .accessibilityIdentifier("bilibiliSearchCategoryPicker")
    }
}

private struct BilibiliAddToPlayNextButton: View {
    let video: BilibiliVideo
    let tint: Color
    @State private var isAdding = false

    var body: some View {
        Button {
            guard !isAdding else { return }
            isAdding = true
            Task { @MainActor in
                defer { isAdding = false }
                do {
                    try await BilibiliPlaybackController.shared.addToPlayNext(video: video)
                } catch {
                    ToastCenter.shared.show(error.localizedDescription)
                }
            }
        } label: {
            Group {
                if isAdding {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "text.badge.plus")
                        .foregroundStyle(tint)
                }
            }
            .frame(width: 40, height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isAdding)
        .accessibilityLabel("添加到下一首播放：\(video.title)")
        .accessibilityIdentifier("bilibili-add-next-\(video.id)")
    }
}

private struct BilibiliSongFavoriteButton: View {
    let track: Track
    let tint: Color

    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var presentation = BilibiliAccountPresentation.shared
    @State private var isUpdating = false

    var body: some View {
        let isLiked = account.isLiked(track)
        Button {
            guard !isUpdating else { return }
            isUpdating = true
            Task { @MainActor in
                await account.toggleLike(track)
                isUpdating = false
            }
        } label: {
            Group {
                if isUpdating {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .foregroundStyle(isLiked ? Color.pink : tint)
                }
            }
            .frame(width: 40, height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!presentation.canUseAccount || isUpdating)
        .accessibilityLabel(isLiked ? "从比站收藏夹移除" : "收藏到比站默认收藏夹")
        .accessibilityIdentifier("bilibili-song-favorite-\(track.id)")
        .task(id: "\(track.id)-\(presentation.canUseAccount)-\(account.bilibiliFavoriteStatusRevision)") {
            guard presentation.canUseAccount,
                  let aid = track.platformSong?.bilibili?.aid else { return }
            await account.refreshBilibiliFavoriteStatus(aid: aid)
        }
    }
}

@MainActor
private final class BilibiliPlatformSearchModel: ObservableObject {
    @Published private(set) var entries: [BilibiliVideoTrackEntry] = []
    @Published private(set) var creators: [BilibiliCreator] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var hasMore = false
    private var page = 1
    private var requestID = UUID()

    func search(_ query: String, tab: BilibiliSearchTab = .all, reset: Bool = false) async {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if reset {
            requestID = UUID()
            isLoading = false
            entries = []
            creators = []
            errorMessage = nil
            page = 1
            hasMore = false
        }
        guard !query.isEmpty, !isLoading, reset || hasMore else { return }
        let request = requestID
        let requestedPage = page
        isLoading = true
        errorMessage = nil
        defer { if requestID == request { isLoading = false } }

        do {
            if tab == .creators {
                let results = try await BilibiliIOSAPI.shared.searchCreators(query, page: requestedPage)
                guard !Task.isCancelled, requestID == request else { return }
                var seen = Set(creators.map(\.id))
                creators.append(contentsOf: results.filter { seen.insert($0.id).inserted })
                hasMore = results.count >= 20
            } else {
                let videos = try await BilibiliIOSAPI.shared.search(query, page: requestedPage)
                guard !Task.isCancelled, requestID == request else { return }
                let results = try videos.map {
                    BilibiliVideoTrackEntry(video: $0, track: try BilibiliPlaybackController.previewTrack($0))
                }
                var seen = Set(entries.map(\.id))
                entries.append(contentsOf: results.filter { seen.insert($0.id).inserted })
                hasMore = videos.count >= 20
            }
            page = requestedPage + 1
        } catch {
            guard !Task.isCancelled, requestID == request else { return }
            errorMessage = error.localizedDescription
        }
    }

    func resetForSearchTabChange() {
        requestID = UUID()
        isLoading = false
        entries = []
        creators = []
        errorMessage = nil
        page = 1
        hasMore = false
    }
}

struct BilibiliPlatformSearchResultsView: View {
    let query: String
    var searchTab: BilibiliSearchTab = .all
    @StateObject private var model = BilibiliPlatformSearchModel()
    @State private var queueingVideoID: String?
    @State private var playbackRequestID = UUID()
    @State private var playbackTask: Task<Void, Never>?
    @State private var selectedCreator: BilibiliCreator?
    @State private var previousSearchTab: BilibiliSearchTab?
    @ObservedObject private var player = PlayerService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                EmptyStateView(icon: "magnifyingglass",
                               title: searchTab == .creators ? "搜索 B 站 UP 主" : "搜索 B 站视频")
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                let isEmpty = searchTab == .creators ? model.creators.isEmpty : model.entries.isEmpty
                if isEmpty, model.isLoading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 100)
                }
                if let error = model.errorMessage {
                    ErrorStateView(message: error) {
                        Task { await model.search(query, tab: searchTab, reset: true) }
                    }
                }
                if searchTab == .creators {
                    LazyVStack(spacing: Theme.Spacing.small) {
                        ForEach(Array(model.creators.enumerated()), id: \.element.id) { index, creator in
                            creatorRow(creator)
                                .onAppear {
                                    if index == model.creators.count - 1, model.hasMore, !model.isLoading {
                                        Task { await model.search(query, tab: searchTab) }
                                    }
                                }
                        }
                    }
                } else {
                    LazyVStack(spacing: Theme.Spacing.small) {
                        ForEach(Array(model.entries.enumerated()), id: \.element.id) { index, entry in
                            resultRow(entry)
                                .onAppear {
                                    if index == model.entries.count - 1, model.hasMore, !model.isLoading {
                                        Task { await model.search(query, tab: searchTab) }
                                    }
                                }
                        }
                    }
                }
                if model.isLoading, !isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.Spacing.control)
                }
                if isEmpty, !model.isLoading, model.errorMessage == nil {
                    Text(searchTab == .creators ? "没有找到 UP 主" : "没有找到视频")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 72)
                }
            }
        }
        .padding(.horizontal, Theme.Layout.contentInset)
        .onChange(of: searchTab) { _ in
            cancelPlaybackRequest()
            model.resetForSearchTabChange()
        }
        .onChange(of: query) { _ in cancelPlaybackRequest() }
        .task(id: "\(query):\(searchTab.rawValue)") {
            let tabChanged = previousSearchTab != nil && previousSearchTab != searchTab
            previousSearchTab = searchTab
            if !tabChanged {
                do { try await Task.sleep(for: .milliseconds(300)) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            await model.search(query, tab: searchTab, reset: true)
        }
        .sheet(item: $selectedCreator) { creator in
            BilibiliCreatorProfileView(creator: creator)
        }
        .onDisappear(perform: cancelPlaybackRequest)
        .accessibilityIdentifier("bilibiliSearchResults")
    }

    private func creatorRow(_ creator: BilibiliCreator) -> some View {
        Button {
            selectedCreator = creator
        } label: {
            HStack(spacing: Theme.Spacing.control) {
                BilibiliCreatorAvatar(url: creator.avatarURL, size: 52)
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text(creator.name)
                        .font(Theme.Typography.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(creator.signature.isEmpty ? "B 站 UP 主" : creator.signature)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Text("粉丝 \(BilibiliMetadataFormat.count(creator.followerCount)) · 投稿 \(BilibiliMetadataFormat.count(creator.videoCount))")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(Theme.Spacing.small)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.standard))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开 UP 主主页：\(creator.name)")
    }

    private func resultRow(_ entry: BilibiliVideoTrackEntry) -> some View {
        let isCurrent = currentTrackMatches(entry)
        return HStack(spacing: Theme.Spacing.control) {
            Button {
                playSearchResults(startingAt: entry)
            } label: {
                HStack(spacing: Theme.Spacing.control) {
                    ZStack(alignment: .bottomLeading) {
                        CachedAsyncImage(url: entry.video.coverURL)
                            .frame(width: 112, height: 64)
                        if entry.video.selectionCount > 1 {
                            Label(
                                entry.video.season.count > 1
                                    ? "选集 \(entry.video.selectionCount)"
                                    : "P\(entry.video.requestedPage)/\(entry.video.selectionCount)",
                                systemImage: "list.number"
                            )
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.72), in: Capsule())
                                .padding(4)
                                .accessibilityLabel("\(entry.video.pageCount) 个分 P")
                        }
                    }
                    .frame(width: 112, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(alignment: .bottomTrailing) {
                        if entry.video.selectionCount > 1 {
                            Label("分P \(entry.video.selectionCount)", systemImage: "list.number")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.72), in: Capsule())
                                .padding(4)
                        }
                    }
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        Text(entry.track.name)
                            .font(Theme.Typography.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(entry.video.uploader)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                    if queueingVideoID == entry.id {
                        ProgressView()
                            .controlSize(.small)
                    } else if isCurrent {
                        PlayingIndicator(animating: player.isPlaying)
                    } else {
                        Image(systemName: "play.fill")
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .buttonStyle(.plain)
            BilibiliSongFavoriteButton(track: entry.track, tint: Theme.accent)
        }
        .padding(Theme.Spacing.small)
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.standard))
        .background(
            isCurrent ? Theme.accent.opacity(0.08) : Color.clear,
            in: RoundedRectangle(cornerRadius: Theme.Radius.standard)
        )
    }

    private func currentTrackMatches(_ entry: BilibiliVideoTrackEntry) -> Bool {
        guard let current = player.currentTrack?.platformSong?.bilibili,
              let candidate = entry.track.platformSong?.bilibili,
              current.bvid == candidate.bvid else { return false }
        return candidate.cid <= 0 || current.cid == candidate.cid
    }

    private func cancelPlaybackRequest() {
        playbackTask?.cancel()
        playbackTask = nil
        playbackRequestID = UUID()
        queueingVideoID = nil
    }

    private func playSearchResults(startingAt entry: BilibiliVideoTrackEntry) {
        playbackTask?.cancel()
        let request = UUID()
        playbackRequestID = request
        queueingVideoID = entry.id
        let entries = model.entries
        playbackTask = Task { @MainActor in
            defer {
                if playbackRequestID == request {
                    queueingVideoID = nil
                    playbackTask = nil
                }
            }
            do {
                try await BilibiliPlaybackController.shared.play(
                    searchEntries: entries,
                    startingAt: entry
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }
}

private struct BilibiliCreatorProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var creator: BilibiliCreator
    @State private var entries: [BilibiliVideoTrackEntry] = []
    @State private var page = 1
    @State private var hasMore = true
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var queueingVideoID: String?
    @State private var errorMessage: String?
    @State private var profileErrorMessage: String?

    init(creator: BilibiliCreator) {
        _creator = State(initialValue: creator)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                    profileHeader
                        .padding(.horizontal, Theme.Layout.contentInset)
                        .padding(.top, Theme.Spacing.section)

                    if let profileErrorMessage {
                        Text("UP 主资料暂不可用：\(profileErrorMessage)")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Theme.Layout.contentInset)
                    }

                    if let errorMessage {
                        ErrorStateView(message: errorMessage) {
                            Task { await loadVideos(reset: entries.isEmpty) }
                        }
                        .padding(.horizontal, Theme.Layout.contentInset)
                    }

                    LazyVStack(spacing: Theme.Spacing.small) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            profileVideoRow(entry)
                                .onAppear {
                                    if index == entries.count - 1, hasMore, !isLoadingMore {
                                        Task { await loadVideos(reset: false) }
                                    }
                                }
                        }
                    }
                    .padding(.horizontal, Theme.Layout.contentInset)

                    if isLoading || isLoadingMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.control)
                    } else if entries.isEmpty, errorMessage == nil {
                        Text("暂无投稿")
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 100)
                    }

                    PlayerClearanceSpacer()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(creator.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .background {
                FlowingPalettePageBackground(
                    palette: BilibiliPlatformStyle.palette,
                    paletteKey: BilibiliPlatformStyle.paletteKey
                )
            }
            .task(id: creator.mid) {
                await loadProfile()
                await loadVideos(reset: true)
            }
        }
    }

    private var profileHeader: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.control) {
            BilibiliCreatorAvatar(url: creator.avatarURL, size: 84)
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                Text(creator.name)
                    .font(Theme.Typography.detailTitle)
                    .lineLimit(2)
                HStack(spacing: Theme.Spacing.section) {
                    Label(BilibiliMetadataFormat.count(creator.followerCount), systemImage: "person.2")
                    Label(BilibiliMetadataFormat.count(creator.videoCount), systemImage: "play.rectangle")
                }
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
                if !creator.signature.isEmpty {
                    Text(creator.signature)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Theme.Spacing.component)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: Theme.Radius.standard))
    }

    private func profileVideoRow(_ entry: BilibiliVideoTrackEntry) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            Button {
                Task { await play(entry) }
            } label: {
                HStack(spacing: Theme.Spacing.control) {
                    CachedAsyncImage(url: entry.video.coverURL) {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.primary.opacity(0.08))
                    }
                    .frame(width: 112, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        Text(entry.video.title)
                            .font(Theme.Typography.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text("\(BilibiliMetadataFormat.count(entry.video.playCount)) 播放 · \(BilibiliMetadataFormat.duration(entry.video.duration))")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if queueingVideoID == entry.id {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "play.fill")
                            .foregroundStyle(BilibiliPlatformStyle.accentColor)
                    }
                }
                .padding(Theme.Spacing.small)
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.standard))
            }
            .buttonStyle(.plain)
            .disabled(queueingVideoID != nil)
            BilibiliAddToPlayNextButton(video: entry.video, tint: BilibiliPlatformStyle.accentColor)
        }
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: Theme.Radius.standard))
    }

    @MainActor
    private func loadProfile() async {
        do {
            creator = try await BilibiliIOSAPI.shared.creatorProfile(mid: creator.mid)
        } catch {
            guard !Task.isCancelled else { return }
            profileErrorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func loadVideos(reset: Bool) async {
        guard !isLoadingMore else { return }
        if reset {
            page = 1
            entries = []
            hasMore = true
        }
        guard hasMore else { return }
        isLoadingMore = true
        isLoading = reset
        errorMessage = nil
        defer {
            isLoadingMore = false
            isLoading = false
        }

        do {
            let result = try await BilibiliIOSAPI.shared.creatorVideos(mid: creator.mid, page: page)
            guard !Task.isCancelled else { return }
            let nextEntries = try result.videos.map {
                BilibiliVideoTrackEntry(video: $0, track: try BilibiliPlaybackController.previewTrack($0))
            }
            var seen = Set(entries.map(\.id))
            entries.append(contentsOf: nextEntries.filter { seen.insert($0.id).inserted })
            hasMore = result.hasMore
            page += 1
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func play(_ entry: BilibiliVideoTrackEntry) async {
        guard queueingVideoID == nil else { return }
        queueingVideoID = entry.id
        defer { queueingVideoID = nil }
        do {
            try await BilibiliPlaybackController.shared.play(video: entry.video)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct BilibiliExploreSearchView: View {
    let initialQuery: String?

    @State private var draftQuery = ""
    @State private var submittedQuery = ""

    init(initialQuery: String?) {
        self.initialQuery = initialQuery
        _draftQuery = State(initialValue: initialQuery ?? "")
        _submittedQuery = State(initialValue: initialQuery ?? "")
    }

    private var title: String {
        initialQuery ?? "其他探索"
    }

    var body: some View {
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                if initialQuery == nil {
                    HStack(spacing: Theme.Spacing.small) {
                        TextField("搜索比站视频", text: $draftQuery)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit(submitSearch)

                        Button(action: submitSearch) {
                            Image(systemName: "magnifyingglass")
                                .font(.body.weight(.semibold))
                                .frame(width: 42, height: 42)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .background(BilibiliPlatformStyle.accentColor, in: Circle())
                        .disabled(draftQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("搜索")
                    }
                    .padding(.leading, Theme.Spacing.component)
                    .padding(.trailing, Theme.Spacing.small)
                    .compatGlass(interactive: true, in: Capsule())
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, Theme.Spacing.component)
                }

                if !submittedQuery.isEmpty {
                    BilibiliPlatformSearchResultsView(
                        query: submittedQuery,
                        searchTab: .all
                    )
                } else {
                    EmptyStateView(icon: "magnifyingglass", title: "搜索比站视频")
                        .frame(maxWidth: .infinity, minHeight: 180)
                }

                PlayerClearanceSpacer()
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .background {
            FlowingPalettePageBackground(
                palette: BilibiliPlatformStyle.palette,
                paletteKey: BilibiliPlatformStyle.paletteKey
            )
        }
    }

    private func submitSearch() {
        let query = draftQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        submittedQuery = query
    }
}

struct BilibiliExploreCategoriesView: View {
    private let categories = [
        "热门华语新歌", "2026 热歌榜", "抖音 BGM 合集", "全网高分单曲",
        "循环不腻，深夜治愈", "通勤单曲循环", "睡前轻音乐", "开车专用",
        "自习专注", "微醺氛围感", "独处慢歌", "华语流行",
        "R&B", "复古 disco", "citypop", "独立民谣", "日系 ACG",
        "韩流", "欧美摇滚", "lofi hiphop", "纯音乐 OST",
        "无损高音质", "现场 live 合集", "acoustic 不插电", "remix 混音",
        "纯伴奏", "老歌重制", "精选无损歌单", "高音质合集", "官方正版音源合集"
    ]

    var body: some View {
        ScenePreservingScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.small) {
                ForEach(categories, id: \.self) { category in
                    NavigationLink(value: Destination.bilibiliExploreSearch(category)) {
                        HStack {
                            Text(category)
                                .font(Theme.Typography.body)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, Theme.Spacing.page)
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                        .background(.ultraThinMaterial,
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.standard, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, Theme.Spacing.component)
                }
            }
            .padding(.top, Theme.Spacing.component)

            PlayerClearanceSpacer()
        }
        .navigationTitle("其他歌单")
        .navigationBarTitleDisplayMode(.inline)
        .background {
            FlowingPalettePageBackground(
                palette: BilibiliPlatformStyle.palette,
                paletteKey: BilibiliPlatformStyle.paletteKey
            )
        }
    }
}

@MainActor
private final class BilibiliViewModel: ObservableObject {
    @Published var entries: [BilibiliVideoTrackEntry] = []
    @Published var creators: [BilibiliCreator] = []
    @Published var folders: [BilibiliFavoriteFolder] = []
    @Published var subscribedSeasons: [BilibiliSubscribedSeason] = []
    @Published var suggestions: [String] = []
    @Published var suggestionError: String?
    @Published var errorMessage: String?
    @Published var isLoading = false
    @Published var hasMorePages = false
    @Published var section: BilibiliSection = .recommended
    @Published var searchTab: BilibiliSearchTab = .all
    @Published var folderID: Int64?
    @Published var selectedSeason: BilibiliSubscribedSeason?
    private let api = BilibiliIOSAPI.shared
    private var requestID = UUID()
    private var suggestionRequestID = UUID()
    private var nextPage = 1
    private var dynamicOffset: String?
    private var loadedQuery = ""
    var videos: [BilibiliVideo] { entries.map(\.video) }
    var hasVisibleContent: Bool {
        if section == .search && searchTab == .creators { return !creators.isEmpty }
        return !videos.isEmpty || !folders.isEmpty || !subscribedSeasons.isEmpty
    }

    init(startsInFavorites: Bool = false, favoriteFolderID: Int64? = nil) {
        folderID = favoriteFolderID
        if startsInFavorites || favoriteFolderID != nil {
            section = .favorites
        }
    }

    func updateTrackMetadata(_ track: Track) {
        guard let index = entries.firstIndex(where: { $0.track.id == track.id }) else { return }
        var video = entries[index].video
        video.coverURL = track.platformSong?.coverURL ?? video.coverURL
        entries[index] = BilibiliVideoTrackEntry(video: video, track: track)
    }

    func load(query: String = "", append: Bool = false) async {
        guard !isLoading, (!append || hasMorePages) else { return }
        if append, section == .search, query != loadedQuery { return }
        let request = UUID()
        requestID = request
        isLoading = true
        errorMessage = nil
        defer { if requestID == request { isLoading = false } }
        do {
            let page = append ? nextPage : 1
            let nextVideos: [BilibiliVideo]
            var nextCreators: [BilibiliCreator] = []
            var serverHasMore: Bool?
            var nextDynamicOffset: String?
            switch section {
            case .recommended:
                nextVideos = try await api.recommendedVideos(page: page)
            case .dynamic:
                guard BilibiliAccountPresentation.shared.canUseAccount else {
                    throw BilibiliAPIError.notLoggedIn
                }
                let dynamicPage = try await api.dynamicVideos(offset: append ? dynamicOffset : nil)
                nextVideos = dynamicPage.videos
                serverHasMore = dynamicPage.hasMore
                nextDynamicOffset = dynamicPage.nextOffset
            case .favorites:
                guard BilibiliAccountPresentation.shared.canUseAccount else {
                    throw BilibiliAPIError.notLoggedIn
                }
                if let folderID {
                    if folders.isEmpty {
                        folders = try await api.favoriteFolders()
                        guard requestID == request else { return }
                    }
                    let favoritePage = try await api.favoriteVideos(folderID: folderID, page: page)
                    nextVideos = favoritePage.videos
                    serverHasMore = favoritePage.hasMore
                } else if let selectedSeason {
                    let seasonPage = try await api.seasonVideos(
                        uploaderID: selectedSeason.uploaderID, seasonID: selectedSeason.id, page: page
                    )
                    nextVideos = seasonPage.videos
                    serverHasMore = seasonPage.hasMore
                } else {
                    let nextFolders: [BilibiliFavoriteFolder]
                    if append { nextFolders = folders }
                    else { nextFolders = try await api.favoriteFolders() }
                    let seasonPage = try await api.subscribedSeasons(page: page)
                    guard requestID == request else { return }
                    folders = nextFolders
                    if append {
                        var existing = Set(subscribedSeasons.map(\.id))
                        subscribedSeasons.append(contentsOf: seasonPage.seasons.filter {
                            existing.insert($0.id).inserted
                        })
                    } else {
                        subscribedSeasons = seasonPage.seasons
                    }
                    nextVideos = []
                    serverHasMore = seasonPage.hasMore
                }
            case .search:
                guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    entries = []
                    creators = []
                    hasMorePages = false
                    nextPage = 1
                    return
                }
                suggestions = []
                suggestionError = nil
                if !append { loadedQuery = query }
                if searchTab == .creators {
                    nextVideos = []
                    nextCreators = try await api.searchCreators(query, page: page)
                    serverHasMore = nextCreators.count >= 20
                } else {
                    nextVideos = try await api.search(query, page: page)
                }
            }
            let nextEntries = try nextVideos.map {
                BilibiliVideoTrackEntry(video: $0, track: try BilibiliPlaybackController.previewTrack($0))
            }
            guard requestID == request else { return }
            if section == .dynamic { dynamicOffset = nextDynamicOffset }
            if section == .search && searchTab == .creators {
                if append {
                    var existing = Set(creators.map(\.id))
                    creators.append(contentsOf: nextCreators.filter { existing.insert($0.id).inserted })
                } else {
                    creators = nextCreators
                }
                entries = []
            } else {
                creators = []
                if append {
                    var existing = Set(entries.map(\.id))
                    entries.append(contentsOf: nextEntries.filter { existing.insert($0.id).inserted })
                } else {
                    entries = nextEntries
                }
            }
            if section == .dynamic || section == .search || section == .favorites || section == .recommended {
                let resultCount = section == .search && searchTab == .creators
                    ? nextCreators.count : nextVideos.count
                hasMorePages = serverHasMore ?? (resultCount >= 20)
                nextPage = page + 1
            } else {
                hasMorePages = false
            }
        } catch {
            if requestID == request { errorMessage = error.localizedDescription }
        }

    }

    func accountAvailabilityChanged() async {
        guard section == .dynamic || section == .favorites else { return }
        requestID = UUID()
        isLoading = false
        entries = []
        creators = []
        folders = []
        subscribedSeasons = []
        hasMorePages = false
        nextPage = 1
        dynamicOffset = nil
        await load()
    }

    func loadSuggestions(_ query: String) async {
        let request = UUID()
        suggestionRequestID = request
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard section == .search, !trimmed.isEmpty else {
            suggestions = []
            suggestionError = nil
            return
        }
        do {
            let values = try await api.searchSuggestions(trimmed)
            guard suggestionRequestID == request else { return }
            suggestions = values
            suggestionError = nil
        } catch {
            if suggestionRequestID == request {
                suggestions = []
                suggestionError = error.localizedDescription
            }
        }
    }

    func selectFavoriteFolder(_ id: Int64?) {
        requestID = UUID()
        isLoading = false
        folderID = id
        selectedSeason = nil
        entries = []
        creators = []
        nextPage = 1
        hasMorePages = false
    }

    func selectSeason(_ season: BilibiliSubscribedSeason?) {
        requestID = UUID()
        isLoading = false
        folderID = nil
        selectedSeason = season
        entries = []
        creators = []
        nextPage = 1
        hasMorePages = false
    }

    func select(_ section: BilibiliSection) {
        requestID = UUID()
        suggestionRequestID = UUID()
        isLoading = false
        self.section = section
        folderID = nil
        selectedSeason = nil
        entries = []
        creators = []
        folders = []
        subscribedSeasons = []
        suggestions = []
        suggestionError = nil
        nextPage = 1
        dynamicOffset = nil
        hasMorePages = false
    }

    func selectSearchTab(_ tab: BilibiliSearchTab) {
        guard searchTab != tab else { return }
        requestID = UUID()
        isLoading = false
        searchTab = tab
        entries = []
        creators = []
        nextPage = 1
        hasMorePages = false
        loadedQuery = ""
        errorMessage = nil
    }
}

@MainActor
final class BilibiliPlaybackController {
    static let shared = BilibiliPlaybackController()

    private struct CachedVideo {
        let value: BilibiliVideo
        let expiresAt: Date
    }

    private var videoDetailCache: [String: CachedVideo] = [:]

    private init() {}

    func play(video: BilibiliVideo, part: BilibiliVideo.Part) throws {
        cacheVideo(video)
        let matchesSelection: (BilibiliVideo.Part) -> Bool = {
            $0.cid == part.cid && ($0.videoBVID ?? video.bvid) == (part.videoBVID ?? video.bvid)
        }
        let parts = video.season.count > 1 && video.season.contains(where: matchesSelection)
            ? video.season
            : video.parts
        let tracks = try parts.map { try Self.track(video: video, part: $0) }
        guard let startAt = tracks.first(where: {
            $0.platformSong?.bilibili?.cid == part.cid
                && $0.platformSong?.bilibili?.bvid == (part.videoBVID ?? video.bvid)
        }) else {
            throw BilibiliAPIError.invalidVideo
        }
        guard PlayerService.shared.playTransientSequence(tracks, startingAt: startAt) else {
            throw BilibiliAPIError.invalidVideo
        }
    }

    func switchPage(
        video: BilibiliVideo,
        to part: BilibiliVideo.Part,
        validatesVideo: Bool
    ) async throws {
        let parts = video.selectionParts
        let tracks = try parts.map { try Self.track(video: video, part: $0) }
        guard let startAt = tracks.first(where: {
            $0.platformSong?.bilibili?.cid == part.cid
                && $0.platformSong?.bilibili?.bvid == (part.videoBVID ?? video.bvid)
        }), let reference = startAt.platformSong?.bilibili else {
            throw BilibiliAPIError.invalidVideo
        }

        let api = BilibiliIOSAPI.shared
        async let audioAddress = api.audioURL(
            bvid: reference.bvid,
            cid: reference.cid,
            duration: startAt.duration
        )
        if validatesVideo {
            async let videoAddress = Self.validateVideoSource(
                api: api,
                bvid: reference.bvid,
                cid: reference.cid
            )
            _ = try await (audioAddress, videoAddress)
        } else {
            _ = try await audioAddress
        }

        try Task.checkCancellation()
        cacheVideo(video)
        guard PlayerService.shared.playTransientSequence(tracks, startingAt: startAt) else {
            throw BilibiliAPIError.invalidVideo
        }
    }

    private static func validateVideoSource(
        api: BilibiliIOSAPI,
        bvid: String,
        cid: Int64
    ) async throws {
        do {
            _ = try await api.progressiveVideoSegments(bvid: bvid, cid: cid)
        } catch BilibiliAPIError.noVideo {
            _ = try await api.videoURLs(bvid: bvid, cid: cid)
        }
    }

    func play(video: BilibiliVideo) async throws {
        var detailed = try await videoDetails(bvid: video.bvid)
        detailed.requestedPage = video.requestedPage
        guard let part = detailed.parts.first(where: { $0.page == detailed.requestedPage })
                ?? detailed.parts.first else {
            throw BilibiliAPIError.invalidVideo
        }
        try play(video: detailed, part: part)
    }

    fileprivate func play(
        searchEntries: [BilibiliVideoTrackEntry],
        startingAt entry: BilibiliVideoTrackEntry
    ) async throws {
        guard searchEntries.contains(where: { $0.id == entry.id }) else {
            throw BilibiliAPIError.invalidVideo
        }

        var tracks: [Track] = []
        var startAt: Track?
        var skippedCount = 0
        for candidate in searchEntries {
            try Task.checkCancellation()
            let isStartingEntry = candidate.id == entry.id
            let playableVideo = try await playableVideo(
                candidate.video,
                resolvingSelections: isStartingEntry
            )
            try Task.checkCancellation()
            if isStartingEntry, playableVideo.selectionParts.count > 1 {
                let searchPart = candidate.video.parts.first
                let searchBVID = searchPart?.videoBVID ?? candidate.video.bvid
                let selectedPart = playableVideo.selectionParts.first(where: {
                    $0.cid == searchPart?.cid
                        && ($0.videoBVID ?? playableVideo.bvid) == searchBVID
                }) ?? playableVideo.selectionParts.first(where: {
                    $0.page == candidate.video.requestedPage
                }) ?? playableVideo.selectionParts.first

                for part in playableVideo.selectionParts {
                    let track = try Self.track(video: playableVideo, part: part)
                    guard (track.platformSong?.bilibili?.cid ?? 0) > 0 else {
                        skippedCount += 1
                        continue
                    }
                    tracks.append(track)
                    if part.id == selectedPart?.id || startAt == nil {
                        startAt = track
                    }
                }
                continue
            }
            let track = try Self.previewTrack(playableVideo)
            guard (track.platformSong?.bilibili?.cid ?? 0) > 0 else {
                skippedCount += 1
                continue
            }
            tracks.append(track)
            if candidate.id == entry.id {
                startAt = track
            }
        }

        guard let startAt else { throw BilibiliAPIError.invalidVideo }
        try Task.checkCancellation()
        PlayerService.shared.play(
            tracks: tracks,
            source: .none,
            startAt: startAt,
            honorsSourcePolicy: false
        )
        if skippedCount > 0 {
            ToastCenter.shared.show("已跳过 \(skippedCount) 个无法播放的比站结果")
        }
    }

    func addToPlayNext(video: BilibiliVideo) async throws {
        let playableVideo = try await playableVideo(video)
        let track = try Self.previewTrack(playableVideo)
        guard (track.platformSong?.bilibili?.cid ?? 0) > 0 else {
            throw BilibiliAPIError.invalidVideo
        }
        PlayerService.shared.addToPlayNext(track)
    }

    func videoDetails(bvid: String) async throws -> BilibiliVideo {
        if let cached = videoDetailCache[bvid], cached.expiresAt > Date() {
            return cached.value
        }
        let video = try await BilibiliIOSAPI.shared.video(bvid: bvid)
        cacheVideo(video)
        return video
    }

    private func cacheVideo(_ video: BilibiliVideo) {
        guard !video.selectionParts.isEmpty,
              video.selectionParts.count >= video.selectionCount else { return }
        let cached = CachedVideo(value: video, expiresAt: Date().addingTimeInterval(180))
        videoDetailCache[video.bvid] = cached
        if videoDetailCache.count > 64, let oldest = videoDetailCache.keys.first {
            videoDetailCache.removeValue(forKey: oldest)
        }
    }

    private func playableVideo(
        _ video: BilibiliVideo,
        resolvingSelections: Bool = false
    ) async throws -> BilibiliVideo {
        let selectedPart = video.parts.first(where: { $0.page == video.requestedPage })
            ?? video.parts.first
        let hasUnresolvedSelections = video.selectionCount > video.selectionParts.count
            || (resolvingSelections && video.selectionParts.count <= 1)
        guard !hasUnresolvedSelections,
              let selectedPart, selectedPart.cid > 0,
              video.playbackDuration(for: selectedPart) > 1 else {
            return try await detailedVideo(video)
        }
        return video
    }

    private func detailedVideo(_ video: BilibiliVideo) async throws -> BilibiliVideo {
        var detailed = try await videoDetails(bvid: video.bvid)
        detailed.requestedPage = video.requestedPage
        return detailed
    }

    static func previewTrack(_ video: BilibiliVideo) throws -> Track {
        let part = video.parts.first(where: { $0.page == video.requestedPage })
            ?? video.parts.first
            ?? BilibiliVideo.Part(cid: 0, page: video.requestedPage,
                                 title: video.title, duration: video.duration)
        return try track(video: video, part: part)
    }

    private static func track(video: BilibiliVideo, part: BilibiliVideo.Part) throws -> Track {
        let reference = BilibiliTrackReference(bvid: part.videoBVID ?? video.bvid, aid: part.videoAID ?? video.aid,
                                               cid: part.cid, page: part.page, partTitle: part.title)
        let id = PlatformMusicAPI.identifier(provider: .netease, kind: "bilibili-audio",
                                             value: "\(reference.bvid):\(reference.cid)")
        let name = part.title.isEmpty ? video.title : "\(video.title) · \(part.title)"
        let duration: TimeInterval
        duration = video.playbackDuration(for: part)
        let song = ProviderSong(id: id, name: name, artists: video.uploader, album: video.title,
                                coverURL: video.coverURL, duration: duration, source: .bilibili,
                                bilibili: reference)
        return try PlatformMusicAPI.shared.register(song)
    }
}

struct BilibiliView: View {
    @StateObject private var model: BilibiliViewModel
    @ObservedObject private var player = PlayerService.shared
    @ObservedObject private var accountPresentation = BilibiliAccountPresentation.shared
    @State private var query = ""
    @State private var queueingSearchVideoID: String?
    @State private var searchPlaybackRequestID = UUID()
    @State private var searchPlaybackTask: Task<Void, Never>?
    @State private var selectedPage: BilibiliPageDestination?
    @State private var selectedMatchingTrackKeys: Set<String> = []
    @State private var isBatchMatching = false
    @State private var batchMatchingProgress = ""
    private let favoritesOnly: Bool

    init(startsInFavorites: Bool = false, favoriteFolderID: Int64? = nil) {
        favoritesOnly = startsInFavorites || favoriteFolderID != nil
        _model = StateObject(wrappedValue: BilibiliViewModel(
            startsInFavorites: startsInFavorites,
            favoriteFolderID: favoriteFolderID
        ))
    }

    var body: some View {
        VStack(spacing: 12) {
            if !favoritesOnly {
                Picker("内容", selection: Binding(
                    get: { model.section },
                    set: { model.select($0); Task { await model.load(query: query) } }
                )) {
                    ForEach(BilibiliSection.allCases) { section in
                        Text(section.rawValue).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
            }

            if !favoritesOnly && model.section == .search {
                HStack {
                    TextField("搜索视频、UP 主、BV 号或粘贴链接", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { Task { await model.load(query: query) } }
                    Button("搜索") { Task { await model.load(query: query) } }
                        .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal)
                BilibiliSearchTabPicker(selection: Binding(
                    get: { model.searchTab },
                    set: { tab in
                        model.selectSearchTab(tab)
                        Task { await model.load(query: query) }
                    }
                ))
            }

                if !model.entries.isEmpty {
                    let selectedCount = model.entries.filter {
                        selectedMatchingTrackKeys.contains($0.track.identityKey)
                    }.count
                    HStack(spacing: Theme.Spacing.small) {
                        Text(selectedCount == 0 ? "选择歌曲后可批量匹配资料、封面与歌词" : "已选 \(selectedCount) 首")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if isBatchMatching {
                            ProgressView()
                                .controlSize(.small)
                            Text(batchMatchingProgress)
                                .font(.caption)
                        } else {
                            Button("批量匹配") {
                                Task { await batchMatchSelectedEntries() }
                            }
                            .disabled(selectedCount == 0)
                        }
                    }
                    .padding(.horizontal)
                }

                if let folderID = model.folderID {
                    HStack {
                        Button("返回收藏夹") {
                            model.selectFavoriteFolder(nil)
                            Task { await model.load() }
                        }
                        Spacer()
                        Text(model.folders.first(where: { $0.id == folderID })?.title ?? "")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .padding(.horizontal)
                }
                if let season = model.selectedSeason {
                    HStack {
                        Button("返回收藏夹") {
                            model.selectSeason(nil)
                            Task { await model.load() }
                        }
                        Spacer()
                        Text(season.title).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .padding(.horizontal)
                }

                if let error = model.errorMessage {
                    VStack(spacing: 10) {
                        Label("加载失败", systemImage: "wifi.exclamationmark")
                        Text(error).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("重试") { Task { await model.load(query: query) } }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.isLoading && !model.hasVisibleContent {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        if model.section == .favorites && model.folderID == nil && model.selectedSeason == nil {
                            ForEach(model.folders) { folder in
                                Button {
                                    model.selectFavoriteFolder(folder.id)
                                    Task { await model.load() }
                                } label: {
                                    Label {
                                        HStack {
                                            Text(folder.title)
                                            Spacer()
                                            Text("\(folder.count)")
                                                .foregroundStyle(.secondary)
                                        }
                                    } icon: {
                                        Image(systemName: "folder")
                                    }
                                }
                            }
                            if !model.subscribedSeasons.isEmpty {
                                Section("已收藏合集") {
                                    ForEach(model.subscribedSeasons) { season in
                                        Button {
                                            model.selectSeason(season)
                                            Task { await model.load() }
                                        } label: {
                                            Label {
                                                HStack {
                                                    VStack(alignment: .leading) {
                                                        Text(season.title)
                                                        if !season.uploader.isEmpty {
                                                            Text(season.uploader)
                                                                .font(.caption)
                                                                .foregroundStyle(.secondary)
                                                        }
                                                    }
                                                    Spacer()
                                                    Text("\(season.count)")
                                                        .foregroundStyle(.secondary)
                                                }
                                            } icon: {
                                                Image(systemName: "rectangle.stack")
                                            }
                                        }
                                    }
                                }
                            }
                            if model.hasMorePages && !model.isLoading {
                                Button("加载更多合集") { Task { await model.load(append: true) } }
                            }
                        }
                        if model.section == .search
                            && (!model.suggestions.isEmpty || model.suggestionError != nil) {
                            Section("搜索建议") {
                                ForEach(model.suggestions, id: \.self) { suggestion in
                                    Button(suggestion) {
                                        query = suggestion
                                        model.suggestions = []
                                        Task { await model.load(query: suggestion) }
                                    }
                                }
                                if let error = model.suggestionError {
                                    Text("建议暂不可用：\(error)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        if model.section == .search && model.searchTab == .creators {
                            ForEach(Array(model.creators.enumerated()), id: \.element.id) { index, creator in
                                Button {
                                    selectedPage = .creator(creator)
                                } label: {
                                    HStack(spacing: 12) {
                                        BilibiliCreatorAvatar(url: creator.avatarURL, size: 48)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(creator.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Text(creator.signature.isEmpty ? "B 站 UP 主" : creator.signature)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                            Text("粉丝 \(BilibiliMetadataFormat.count(creator.followerCount)) · 投稿 \(BilibiliMetadataFormat.count(creator.videoCount))")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .onAppear {
                                    if index == model.creators.count - 1, model.hasMorePages {
                                        Task { await model.load(query: query, append: true) }
                                    }
                                }
                            }
                        }
                        ForEach(model.entries.indices, id: \.self) { index in
                            let entry = model.entries[index]
                            let isRecommended = model.section == .recommended
                            HStack(spacing: 12) {
                                Button {
                                    selectedPage = .video(entry.video)
                                } label: {
                                    HStack(spacing: 12) {
                                        CachedAsyncImage(url: entry.video.coverURL)
                                            .frame(width: 112, height: 64)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                            .overlay(alignment: .bottomTrailing) {
                                                if entry.video.selectionCount > 1 {
                                                    Label("分P \(entry.video.selectionCount)", systemImage: "list.number")
                                                        .font(.system(size: 10, weight: .semibold))
                                                        .foregroundStyle(.white)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 3)
                                                        .background(.black.opacity(0.72), in: Capsule())
                                                        .padding(4)
                                                }
                                            }
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(entry.track.name)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(isRecommended ? Color.white : Color.primary)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                            Text(entry.video.uploader)
                                                .font(.caption)
                                                .foregroundStyle(isRecommended ? Color.white.opacity(0.78) : Color.secondary)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                .buttonStyle(.plain)
                                Button {
                                    let key = entry.track.identityKey
                                    if selectedMatchingTrackKeys.contains(key) {
                                        selectedMatchingTrackKeys.remove(key)
                                    } else {
                                        selectedMatchingTrackKeys.insert(key)
                                    }
                                } label: {
                                    Image(systemName: selectedMatchingTrackKeys.contains(entry.track.identityKey)
                                          ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isRecommended ? Color.white : Theme.accent)
                                        .frame(width: 36, height: 40)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(selectedMatchingTrackKeys.contains(entry.track.identityKey)
                                                    ? "取消选择匹配歌曲" : "选择歌曲进行匹配")
                                Button {
                                    play(entry)
                                } label: {
                                    Group {
                                        if queueingSearchVideoID == entry.id {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Image(systemName: "play.fill")
                                                .foregroundStyle(isRecommended ? Color.white : Theme.accent)
                                        }
                                    }
                                    .frame(width: 40, height: 40)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("播放：\(entry.track.name)")
                                if model.section != .search {
                                    BilibiliAddToPlayNextButton(
                                        video: entry.video,
                                        tint: isRecommended ? .white : Theme.accent
                                    )
                                }
                                BilibiliSongFavoriteButton(
                                    track: entry.track,
                                    tint: isRecommended ? .white : Theme.accent
                                )
                            }
                            .padding(isRecommended ? Theme.Spacing.small : 0)
                            .background {
                                if isRecommended {
                                    BilibiliFlowingCardBackground(variant: index)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.standard, style: .continuous))
                            .overlay {
                                if isRecommended {
                                    RoundedRectangle(cornerRadius: Theme.Radius.standard, style: .continuous)
                                        .strokeBorder(.white.opacity(0.24), lineWidth: 0.5)
                                }
                            }
                            .listRowSeparator(isRecommended ? .hidden : .visible)
                            .onAppear {
                                if index == model.entries.count - 1 {
                                    Task { await model.load(query: query, append: true) }
                                }
                            }
                        }
                        if model.hasMorePages && model.entries.isEmpty
                            && !(model.section == .favorites && model.folderID == nil
                                && model.selectedSeason == nil) {
                            Button(model.section == .search && model.searchTab == .creators
                                   ? "加载更多 UP 主" : "加载更多") {
                                Task { await model.load(query: query, append: true) }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .refreshable { await model.load(query: query) }
                    .overlay {
                        if !model.hasVisibleContent
                            && (model.section != .favorites || model.folderID != nil
                                || model.selectedSeason != nil
                                || (model.folders.isEmpty && model.subscribedSeasons.isEmpty))
                            && !model.isLoading && model.errorMessage == nil {
                            Text("暂无内容")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if player.hasCurrentTrack {
                        IOSMiniPlayerBar(presentation: .legacyOverlay)
                            .frame(height: Theme.Layout.FloatingChrome.miniPlayerHeight)
                            .padding(.horizontal, Theme.Layout.FloatingChrome.horizontalMargin)
                    }
                }
            }
            .navigationTitle("比站")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                await model.load()
            }
            .onChange(of: accountPresentation.canUseAccount) { _ in
                Task { await model.accountAvailabilityChanged() }
            }
            .task(id: query) {
                guard model.section == .search else { return }
                do { try await Task.sleep(for: .milliseconds(250)) }
                catch { return }
                await model.loadSuggestions(query)
            }
            .sheet(item: $selectedPage) { destination in
                switch destination {
                case .video(let video):
                    BilibiliVideoDetailView(video: video)
                case .creator(let creator):
                    BilibiliCreatorProfileView(creator: creator)
                }
            }
        }

    private func play(_ entry: BilibiliVideoTrackEntry) {
        guard model.section == .search else {
            Task {
                do {
                    try await BilibiliPlaybackController.shared.play(video: entry.video)
                } catch {
                    model.errorMessage = error.localizedDescription
                }
            }
            return
        }
        searchPlaybackTask?.cancel()
        let request = UUID()
        searchPlaybackRequestID = request
        queueingSearchVideoID = entry.id
        let entries = model.entries
        searchPlaybackTask = Task { @MainActor in
            defer {
                if searchPlaybackRequestID == request {
                    queueingSearchVideoID = nil
                    searchPlaybackTask = nil
                }
            }
            do {
                try await BilibiliPlaybackController.shared.play(
                    searchEntries: entries,
                    startingAt: entry
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                model.errorMessage = error.localizedDescription
            }
        }
    }

    @MainActor
    private func batchMatchSelectedEntries() async {
        guard !isBatchMatching else { return }
        let entries = model.entries.filter { selectedMatchingTrackKeys.contains($0.track.identityKey) }
        guard !entries.isEmpty else { return }
        isBatchMatching = true
        var metadataMatches = 0
        var coverMatches = 0
        var metadataMisses = 0
        var lyricMatches = 0
        var lyricMisses = 0
        var failures = 0
        defer {
            isBatchMatching = false
            batchMatchingProgress = ""
            selectedMatchingTrackKeys.subtract(entries.map(\.track.identityKey))
        }

        for (index, entry) in entries.enumerated() {
            batchMatchingProgress = "\(index + 1)/\(entries.count)"
            var track = entry.track
            do {
                if let matchedSong = try await BilibiliMetadataMatcher.match(for: track) {
                    if matchedSong.coverURL != nil { coverMatches += 1 }
                    track = try PlatformMusicAPI.shared.updateBilibiliMetadata(
                        for: track,
                        matchedSong: matchedSong
                    )
                    model.updateTrackMetadata(track)
                    player.updateTrackMetadata(track)
                    metadataMatches += 1
                } else {
                    metadataMisses += 1
                }
            } catch {
                failures += 1
            }
            do {
                _ = try await AlternativeLyricsAPI.resolve(track: track, source: .automatic)
                lyricMatches += 1
                if player.currentTrack?.id == track.id {
                    await player.selectLyricsSource(.automatic)
                }
            } catch AlternativeLyricsAPI.Failure.noMatch {
                lyricMisses += 1
            } catch {
                failures += 1
            }
        }
        ToastCenter.shared.show(
            "已匹配资料 \(metadataMatches) 首、封面 \(coverMatches) 首，未匹配 \(metadataMisses) 首；歌词 \(lyricMatches) 首，无歌词 \(lyricMisses) 首，失败 \(failures) 首"
        )
    }
}

struct BilibiliLibraryFavoritesSection: View {
    var refreshID = 0
    var insetsHeaders = true

    @ObservedObject private var presentation = BilibiliAccountPresentation.shared
    @Environment(\.openDestination) private var openDestination
    @State private var folders: [BilibiliFavoriteFolder] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var requestID = UUID()
    @State private var showingCreateFavoriteFolder = false
    @State private var newFavoriteFolderTitle = ""

    private var horizontalInset: CGFloat {
        insetsHeaders ? Theme.Layout.contentInset : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            HStack {
                SectionHeader(title: "比站收藏夹", subtitle: "\(folders.count)") {
                    openFavorites()
                }
                Button(action: startCreatingFavoriteFolder) {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .foregroundStyle(.secondary)
                .help("新建歌单")
                .accessibilityLabel("新建歌单")
            }
            .padding(.horizontal, horizontalInset)

            if !presentation.canUseAccount {
                Button(action: openAccount) {
                    Label(
                        presentation.isLoggedIn ? "比站账号已关闭，前往账号管理" : "登录比站以查看收藏夹",
                        systemImage: presentation.isLoggedIn ? "person.crop.circle" : "folder.badge.plus"
                    )
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                    .padding(.horizontal, Theme.Spacing.component)
                    .background(Color.secondary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: Theme.Radius.standard, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, horizontalInset)
            } else if isLoading && folders.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 92)
            } else if let errorMessage, folders.isEmpty {
                ErrorStateView(message: errorMessage) {
                    Task { await load() }
                }
                .frame(minHeight: 92)
                .padding(.horizontal, horizontalInset)
            } else if folders.isEmpty {
                Text("比站还没有收藏夹")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 76)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: Theme.Spacing.control) {
                        ForEach(Array(folders.enumerated()), id: \.element.id) { index, folder in
                            NavigationLink(value: Destination.bilibiliFavoriteFolder(folder.id)) {
                                folderCard(folder, index: index)
                            }
                            .buttonStyle(.interactiveCard)
                        }
                    }
                    .padding(.horizontal, horizontalInset)
                    .padding(.vertical, 2)
                }
                if let errorMessage {
                    HStack(spacing: Theme.Spacing.small) {
                        Text(errorMessage)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Button("重试") { Task { await load() } }
                            .font(Theme.Typography.caption.weight(.semibold))
                    }
                    .padding(.horizontal, horizontalInset)
                }
            }
        }
        .modifier(BilibiliAccountPresenter(presentation: presentation))
        .alert("新建歌单", isPresented: $showingCreateFavoriteFolder) {
            TextField("歌单名称", text: $newFavoriteFolderTitle)
            Button("创建") { Task { await submitFavoriteFolderCreation() } }
            Button("取消", role: .cancel) { newFavoriteFolderTitle = "" }
        } message: {
            Text("比站收藏夹")
        }
        .onAppear { Task { await load() } }
        .onChange(of: presentation.canUseAccount) { _ in
            Task { await load() }
        }
        .onChange(of: presentation.accountName) { _ in
            Task { await load() }
        }
        .onChange(of: refreshID) { _ in
            Task { await load() }
        }
    }

    private func folderCard(_ folder: BilibiliFavoriteFolder, index: Int) -> some View {
        let colors = [
            Color(red: 0.10, green: 0.57, blue: 0.86),
            Color(red: 0.40, green: 0.46, blue: 0.88),
            Color(red: 0.08, green: 0.65, blue: 0.68),
            Color(red: 0.86, green: 0.42, blue: 0.52)
        ]
        let color = colors[index % colors.count]
        return VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            RoundedRectangle(cornerRadius: Theme.Radius.standard, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.88), color.opacity(0.56)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 38, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .rotationEffect(.degrees(-8))
                        .padding(Theme.Spacing.component)
                }
                .frame(height: 90)

            Text(folder.title)
                .font(Theme.Typography.cardTitle)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text("\(folder.count) 个视频")
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 142, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityHint("打开比站收藏夹")
    }

    private func openFavorites() {
        if presentation.canUseAccount {
            openDestination(.bilibiliFavorites)
        } else {
            openAccount()
        }
    }

    private func openAccount() {
        if presentation.isLoggedIn {
            openDestination(.accountManagement)
        } else {
            presentation.showsQRLogin = true
        }
    }

    private func startCreatingFavoriteFolder() {
        guard presentation.canUseAccount else {
            openAccount()
            return
        }
        newFavoriteFolderTitle = ""
        showingCreateFavoriteFolder = true
    }

    @MainActor
    private func submitFavoriteFolderCreation() async {
        guard presentation.canUseAccount else {
            openAccount()
            return
        }
        do {
            let folder = try await BilibiliIOSAPI.shared.createFavoriteFolder(title: newFavoriteFolderTitle)
            if !folders.contains(where: { $0.id == folder.id }) {
                folders.append(folder)
            }
            newFavoriteFolderTitle = ""
            ToastCenter.shared.show(String(localized: "比站收藏夹已创建"))
        } catch {
            ToastCenter.shared.show(error.localizedDescription)
        }
    }

    @MainActor
    private func load() async {
        let request = UUID()
        requestID = request
        guard presentation.canUseAccount else {
            folders = []
            errorMessage = nil
            isLoading = false
            return
        }

        isLoading = true
        errorMessage = nil
        defer {
            if requestID == request { isLoading = false }
        }
        do {
            let loaded = try await BilibiliIOSAPI.shared.favoriteFolders()
            guard requestID == request, presentation.canUseAccount else { return }
            folders = loaded
        } catch {
            guard requestID == request else { return }
            errorMessage = error.localizedDescription
        }
    }
}

#if os(iOS)
@MainActor
final class BilibiliAccountPresentation: ObservableObject {
    static let shared = BilibiliAccountPresentation()

    @Published var showsQRLogin = false
    @Published private(set) var isLoggedIn = BilibiliIOSAPI.shared.isLoggedIn
    @Published private(set) var isEnabled: Bool
    @Published private(set) var orderIndex: Int
    @Published private(set) var accountName: String?
    @Published private(set) var accountAvatarURL: String?
    @Published var errorMessage: String?

    private static let enabledKey = "bilibili.account.enabled"
    private static let orderIndexKey = "bilibili.account.orderIndex"
    private let syncService = SyncService.shared
    private let defaults: UserDefaults

    private init() {
        let defaults = UserDefaults.standard
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        orderIndex = defaults.object(forKey: Self.orderIndexKey) == nil
            ? AccountCardEntry.accountProviders(in: AggregateMode.shared.order).count
            : defaults.integer(forKey: Self.orderIndexKey)
    }

    var boundedOrderIndex: Int {
        min(max(orderIndex, 0), AccountCardEntry.accountProviders(in: AggregateMode.shared.order).count)
    }

    var canUseAccount: Bool { isLoggedIn && isEnabled }

    func toggleEnabled() {
        isEnabled.toggle()
        defaults.set(isEnabled, forKey: Self.enabledKey)
        notifyAccountStateChanged()
    }

    func move(by offset: Int) {
        let next = min(
            max(boundedOrderIndex + offset, 0),
            AccountCardEntry.accountProviders(in: AggregateMode.shared.order).count
        )
        guard next != boundedOrderIndex else { return }
        orderIndex = next
        defaults.set(next, forKey: Self.orderIndexKey)
    }

    func refresh() async {
        guard BilibiliIOSAPI.shared.isLoggedIn else {
            isLoggedIn = false
            accountName = nil
            accountAvatarURL = nil
            return
        }
        isLoggedIn = true
        do {
            let profile = try await BilibiliIOSAPI.shared.verifiedLogin()
            accountName = profile?.nickname
            accountAvatarURL = profile?.avatarURL
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func completeLogin() async {
        AccountStore.shared.resetBilibiliFavoriteStatus()
        isEnabled = true
        defaults.set(true, forKey: Self.enabledKey)
        await refresh()
        await syncService.synchronizeNow(publishing: [.bilibiliLogin])
        notifyAccountStateChanged()
    }

    func restoreLogin(_ record: SyncRecord<SyncedBilibiliLogin>, nickname: String) async {
        do {
            try await syncService.importBilibiliLogin(record)
            AccountStore.shared.resetBilibiliFavoriteStatus()
            isLoggedIn = true
            isEnabled = true
            defaults.set(true, forKey: Self.enabledKey)
            accountName = nickname
            accountAvatarURL = nil
            await refresh()
            notifyAccountStateChanged()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func logout() async {
        do {
            try BilibiliIOSAPI.shared.logout()
            AccountStore.shared.resetBilibiliFavoriteStatus()
            isLoggedIn = false
            accountName = nil
            accountAvatarURL = nil
            await syncService.synchronizeNow(publishing: [.bilibiliLogin])
            notifyAccountStateChanged()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func notifyAccountStateChanged() {
        AccountStore.shared.objectWillChange.send()
        NowPlayingManager.shared.refreshLikeState()
    }
}

struct BilibiliAccountCard: View {
    let isLoggedIn: Bool
    let accountName: String?
    let avatarURL: String?
    var isEnabled = true

    var body: some View {
        HStack(spacing: 10) {
            MusicAccountAvatar(
                avatarURL: avatarURL,
                nickname: accountName ?? "",
                isGuest: !isLoggedIn
            )
            VStack(alignment: .leading, spacing: 4) {
                Text("比站")
                    .font(.system(size: 14, weight: .bold))
                HStack(spacing: 6) {
                    StatusDot(
                        color: isLoggedIn && isEnabled ? .green : .white.opacity(0.75),
                        help: isLoggedIn ? (isEnabled ? "已登录" : "已关闭") : "未登录",
                        accessibilityLabel: isLoggedIn
                            ? (isEnabled ? "比站已登录" : "比站已关闭")
                            : "比站未登录"
                    )
                    Text(isLoggedIn ? accountName ?? (isEnabled ? "已登录" : "已关闭") : "未登录")
                        .font(.system(size: 12))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
            if isLoggedIn {
                MusicAccountCardSwitchMark(isOn: isEnabled, size: 22)
            } else {
                Image(systemName: "qrcode")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)
            }
        }
        .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
        .padding(.horizontal, Theme.Spacing.control)
        .frame(maxWidth: .infinity, minHeight: 60)
        .foregroundStyle(.white)
        .background {
            BilibiliFlowingCardBackground()
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct BilibiliAccountManagementRows: View {
    @ObservedObject var presentation: BilibiliAccountPresentation
    var isReordering = false

    var body: some View {
        Button {
            guard !isReordering else { return }
            if presentation.isLoggedIn {
                presentation.toggleEnabled()
            } else {
                presentation.showsQRLogin = true
            }
        } label: {
            BilibiliAccountCard(
                isLoggedIn: presentation.isLoggedIn,
                accountName: presentation.accountName,
                avatarURL: presentation.accountAvatarURL,
                isEnabled: presentation.isEnabled
            )
        }
        .buttonStyle(SwitcherCardButtonStyle())
        .contextMenu {
            if presentation.isLoggedIn {
                Button(presentation.isEnabled ? "关闭账号" : "启用账号",
                       systemImage: presentation.isEnabled ? "minus" : "checkmark") {
                    presentation.toggleEnabled()
                }
            } else {
                Button("登录比站", systemImage: "person.badge.plus") {
                    presentation.showsQRLogin = true
                }
            }
            if presentation.boundedOrderIndex > 0 {
                Button("上移", systemImage: "arrow.up") { presentation.move(by: -1) }
            }
            if presentation.boundedOrderIndex < AccountCardEntry.accountProviders(in: AggregateMode.shared.order).count {
                Button("下移", systemImage: "arrow.down") { presentation.move(by: 1) }
            }
            if presentation.isLoggedIn {
                Button("切换账号", systemImage: "qrcode") {
                    presentation.showsQRLogin = true
                }
                Button("退出登录", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    Task { await presentation.logout() }
                }
            }
        }
        .accessibilityLabel(presentation.isLoggedIn
            ? "比站，\(presentation.accountName ?? "已登录")" : "比站，未登录")
        .accessibilityValue(presentation.isLoggedIn
            ? (presentation.isEnabled ? "已启用" : "已关闭") : "未登录")
        .accessibilityHint(isReordering
            ? "使用长按菜单调整顺序"
            : presentation.isLoggedIn ? "轻点启用或关闭账号" : "轻点扫码登录")
        .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .moveDisabled(true)
        .task { await presentation.refresh() }
    }
}

struct BilibiliAccountRestoreRow: View {
    @ObservedObject private var syncService = SyncService.shared
    @ObservedObject var presentation: BilibiliAccountPresentation

    private var hasRestorableLogins: Bool {
        syncService.enabled && syncService.connected && !syncService.bilibiliLogins.isEmpty
    }

    var body: some View {
        if hasRestorableLogins {
            Menu {
                ForEach(syncService.bilibiliLogins, id: \.revision) { record in
                    if let login = record.payload {
                        Button("\(login.nickname) · \(login.accountID)") {
                            Task { await presentation.restoreLogin(record, nickname: login.nickname) }
                        }
                    }
                }
            } label: {
                Label("从其他设备恢复", systemImage: "arrow.clockwise")
            }
            .modifier(AccountActionStyle())
        }
    }
}

struct BilibiliAccountPresenter: ViewModifier {
    @ObservedObject var presentation: BilibiliAccountPresentation

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $presentation.showsQRLogin) {
                BilibiliQRLoginView {
                    Task { await presentation.completeLogin() }
                }
            }
            .alert("比站账号操作失败",
                   isPresented: Binding(
                    get: { presentation.errorMessage != nil },
                    set: { if !$0 { presentation.errorMessage = nil } }
                   )) {
                Button("好", role: .cancel) { presentation.errorMessage = nil }
            } message: {
                Text(presentation.errorMessage ?? "")
            }
    }
}
#endif

struct BilibiliQRLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var qr: BilibiliQR?
    @State private var refreshID = UUID()
    @State private var forceRefresh = false
    @State private var isWaiting = false
    @State private var status = "正在获取二维码…"
    @State private var error: String?
    var isEmbedded = false
    var onLogin: () -> Void

    var body: some View {
        Group {
            if isEmbedded {
                loginContent
            } else {
                NavigationStack {
                    loginContent
                        .navigationTitle("扫码登录")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("取消") { dismiss() }
                            }
                        }
                }
            }
        }
        .task(id: refreshID) { await startLogin() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { resumePolling() }
        }
    }

    private var loginContent: some View {
        VStack(spacing: 18) {
            if let qr {
                LoginQRCodeFrame(image: Self.qrImage(qr.url.absoluteString)) {
                    EmptyView()
                }
            } else {
                ProgressView().frame(width: 244, height: 244)
            }
            Text(status).font(.callout).foregroundStyle(.secondary)
            if let error { Text(error).font(.caption).foregroundStyle(.red).multilineTextAlignment(.center) }
            Button("刷新二维码") {
                forceRefresh = true
                refreshID = UUID()
            }
                .buttonStyle(.bordered)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func startLogin() async {
        isWaiting = true
        defer { isWaiting = false }
        do {
            if forceRefresh || qr == nil { status = "正在获取二维码…" }
            let code = try await BilibiliIOSAPI.shared.qrCode(forceRefresh: forceRefresh)
            try Task.checkCancellation()
            qr = code
            forceRefresh = false
            error = nil
            status = "请使用比站 App 扫码并确认"
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(1.8))
                switch try await BilibiliIOSAPI.shared.pollQR(code.key) {
                case .waiting:
                    status = "等待扫码"
                case .scanned:
                    status = "已扫码，请在 App 中确认"
                case .expired:
                    status = "二维码已过期，请刷新"
                    return
                case .confirmed:
                    status = "登录成功"
                    onLogin()
                    if !isEmbedded { dismiss() }
                    return
                }
            }
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
            status = "登录失败"
        }
    }

    private func resumePolling() {
        guard !isWaiting else { return }
        forceRefresh = false
        refreshID = UUID()
    }

    private static func qrImage(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        guard let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

private struct BilibiliVideoDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var accountPresentation = BilibiliAccountPresentation.shared
    @State private var video: BilibiliVideo
    @State private var selectedPart: BilibiliVideo.Part?
    @State private var comments: [BilibiliComment] = []
    @State private var chapters: [BilibiliChapter] = []
    @State private var subtitles: [(String, String)] = []
    @State private var subtitleLines: [BilibiliSubtitleLine] = []
    @State private var danmaku: [BilibiliDanmaku] = []
    @State private var error: String?
    @State private var isLoading = false
    @State private var folders: [BilibiliFavoriteFolder] = []
    @State private var commentsPage = 0
    @State private var hasMoreComments = false
    @State private var commentsLoaded = false
    @State private var repliesByRoot: [Int64: [BilibiliComment]] = [:]
    @State private var replyPages: [Int64: Int] = [:]
    @State private var hasMoreRepliesByRoot: [Int64: Bool] = [:]
    @State private var expandedReplyRoots: Set<Int64> = []
    @State private var likedCommentIDs: Set<Int64> = []
    @State private var commentDraft = ""
    @State private var replyTargetID: Int64?
    @State private var replyDraft = ""
    @State private var showingNewFolder = false
    @State private var newFolderTitle = ""
    @State private var loadedExtras = false
    @State private var extrasCID: Int64?
    @State private var editableChapters: [BilibiliChapter] = []
    @State private var showsChapterEditor = false
    @State private var editingChapterID: String?
    @State private var editingChapterTitle = ""
    @State private var editingChapterStart = ""

    init(video: BilibiliVideo) { _video = State(initialValue: video) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: Theme.Spacing.control) {
                        BilibiliCreatorAvatar(url: video.uploaderAvatarURL, size: 48)
                        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                            Text(video.uploader)
                                .font(.subheadline.weight(.semibold))
                            Text(video.title)
                                .font(.headline)
                                .lineLimit(2)
                        }
                    }
                    .padding(.vertical, 4)

                    HStack(spacing: Theme.Spacing.section) {
                        Label(BilibiliMetadataFormat.count(video.playCount), systemImage: "play.fill")
                        if let publishedAt = video.publishedAt {
                            Label(BilibiliMetadataFormat.date(publishedAt), systemImage: "calendar")
                        }
                        Label(BilibiliMetadataFormat.duration(video.totalDuration), systemImage: "clock")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)

                    if let selectedPart {
                        Text("当前分 P：\(selectedPart.page). \(selectedPart.title) · \(BilibiliMetadataFormat.duration(selectedPart.duration))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if !video.description.isEmpty {
                        Text(video.description).font(.caption)
                    }
                }

                if !video.parts.isEmpty {
                    Section("分 P") {
                        ForEach(video.parts) { part in
                            Button {
                                selectedPart = part
                                Task { await play(part) }
                            } label: {
                                HStack {
                                    Text("\(part.page). \(part.title)")
                                    Spacer()
                                    if selectedPart?.id == part.id { Image(systemName: "waveform") }
                                }
                            }
                            .disabled(isLoading)
                        }
                    }
                }

                if !video.season.isEmpty {
                    Section("合集") {
                        ForEach(video.season) { part in
                            Button("\(part.page). \(part.title)") {
                                Task {
                                    do {
                                        let targetBVID = part.videoBVID ?? video.bvid
                                        let episode = try await BilibiliIOSAPI.shared.video(bvid: targetBVID)
                                        video = episode
                                        selectedPart = episode.parts.first(where: { $0.cid == part.cid })
                                        if let match = selectedPart { await play(match) }
                                    } catch { self.error = error.localizedDescription }
                                }
                            }
                        }
                    }
                }

                Section {
                    HStack {
                        Button("评论") { Task { await loadComments() } }
                        Button("章节 / 字幕") { Task { await loadExtras() } }
                        Button("弹幕") { Task { await loadDanmaku() } }
                        if accountPresentation.canUseAccount {
                            Menu("收藏") {
                                ForEach(folders) { folder in
                                    Menu(folder.title) {
                                        Button("添加到收藏夹") {
                                            Task {
                                                do {
                                                    try await BilibiliIOSAPI.shared.setFavorite(
                                                        folderID: folder.id,
                                                        aid: video.aid,
                                                        add: true
                                                    )
                                                    await refreshSongFavoriteStatus()
                                                } catch { self.error = error.localizedDescription }
                                            }
                                        }
                                        Button("从收藏夹移除", role: .destructive) {
                                            Task {
                                                do {
                                                    try await BilibiliIOSAPI.shared.setFavorite(
                                                        folderID: folder.id,
                                                        aid: video.aid,
                                                        add: false
                                                    )
                                                    await refreshSongFavoriteStatus()
                                                } catch { self.error = error.localizedDescription }
                                            }
                                        }
                                    }
                                }
                                Button("新建收藏夹…") {
                                    newFolderTitle = ""
                                    showingNewFolder = true
                                }
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                    if let error { Text(error).font(.caption).foregroundStyle(.red) }
                }

                if commentsLoaded {
                    Section("评论") {
                        if accountPresentation.canUseAccount {
                            HStack {
                                TextField("写评论…", text: $commentDraft, axis: .vertical)
                                    .lineLimit(1...4)
                                Button("发送") { Task { await sendComment() } }
                                    .disabled(commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                        ForEach(comments) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.author).font(.caption.weight(.semibold))
                                Text(item.message).font(.subheadline)
                                let isLiked = likedCommentIDs.contains(item.id)
                                let likeDelta = (isLiked ? 1 : 0) - (item.isLiked ? 1 : 0)
                                if accountPresentation.canUseAccount {
                                    Button {
                                        Task { await toggleCommentLike(item) }
                                    } label: {
                                        Label("赞 \(max(0, item.likes + likeDelta))",
                                              systemImage: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                                            .font(.caption2)
                                    }
                                    .buttonStyle(.borderless)
                                    Button("回复") {
                                        replyTargetID = replyTargetID == item.id ? nil : item.id
                                        replyDraft = ""
                                    }
                                    .font(.caption2)
                                    .buttonStyle(.borderless)
                                    if replyTargetID == item.id {
                                        HStack {
                                            TextField("回复 \(item.author)…", text: $replyDraft, axis: .vertical)
                                                .lineLimit(1...3)
                                            Button("发送") { Task { await sendComment(replyTo: item.id) } }
                                                .disabled(replyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                        }
                                    }
                                } else {
                                    Text("赞 \(item.likes)").font(.caption2).foregroundStyle(.secondary)
                                }
                                if item.replyCount > 0 {
                                    Button(expandedReplyRoots.contains(item.id)
                                           ? "收起回复" : "查看 \(item.replyCount) 条回复") {
                                        if expandedReplyRoots.contains(item.id) {
                                            expandedReplyRoots.remove(item.id)
                                        } else {
                                            expandedReplyRoots.insert(item.id)
                                            if repliesByRoot[item.id] == nil {
                                                Task { await loadReplies(for: item) }
                                            }
                                        }
                                    }
                                    .font(.caption2)
                                    .buttonStyle(.borderless)
                                }
                                if expandedReplyRoots.contains(item.id) {
                                    ForEach(repliesByRoot[item.id] ?? item.replies) { reply in
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(reply.author).font(.caption2.weight(.semibold))
                                            Text(reply.message).font(.caption)
                                        }
                                        .padding(.leading, 14)
                                    }
                                    if hasMoreRepliesByRoot[item.id] == true {
                                        Button("加载更多回复") { Task { await loadReplies(for: item) } }
                                            .font(.caption2)
                                            .buttonStyle(.borderless)
                                    }
                                }
                            }
                        }
                        if hasMoreComments {
                            Button("加载更多评论") { Task { await loadComments(append: true) } }
                        }
                    }
                }
                if !chapters.isEmpty {
                    Section("章节") {
                        ForEach(chapters) { chapter in
                            Text("\(Self.time(chapter.start)) · \(chapter.title)")
                        }
                    }
                } else if !editableChapters.isEmpty {
                    Section("章节（评论导入）") {
                        ForEach(editableChapters) { chapter in
                            Button {
                                editingChapterID = chapter.id
                                editingChapterTitle = chapter.title
                                editingChapterStart = String(format: "%.0f", chapter.start)
                                showsChapterEditor = true
                            } label: {
                                Text("\(Self.time(chapter.start)) · \(chapter.title)")
                            }
                        }
                        if !comments.isEmpty {
                            Button("重新导入评论章节") {
                                importCommentChapters()
                            }
                        }
                    }
                } else if !comments.isEmpty {
                    Section("章节") {
                        Button("从带时间点的评论导入章节") {
                            importCommentChapters()
                        }
                    }
                }
                if !subtitles.isEmpty {
                    Section("字幕") {
                        ForEach(Array(subtitles.enumerated()), id: \.offset) { _, subtitle in
                            Button(subtitle.0) {
                                Task {
                                    do { subtitleLines = try await BilibiliIOSAPI.shared.subtitleLines(url: subtitle.1) }
                                    catch { self.error = error.localizedDescription }
                                }
                            }
                        }
                    }
                }
                if !subtitleLines.isEmpty {
                    Section("字幕文本") {
                        ForEach(subtitleLines.prefix(80)) { line in
                            Text("\(Self.time(line.start))  \(line.text)")
                                .font(.caption)
                        }
                    }
                }
                if !danmaku.isEmpty {
                    Section("弹幕（\(danmaku.count) 条）") {
                        ForEach(danmaku.prefix(80)) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(Self.time(item.time))
                                    .foregroundStyle(.secondary)
                                Text(item.mode == 4 || item.mode == 5 ? "滚动" : "固定")
                                    .foregroundStyle(.secondary)
                                Text(item.text)
                                    .foregroundStyle(Self.danmakuColor(item.color))
                            }
                            .font(.caption)
                        }
                    }
                }
            }
            .overlay {
                if isLoading { ProgressView() }
            }
            .navigationTitle("视频")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .alert("新建收藏夹", isPresented: $showingNewFolder) {
                TextField("收藏夹名称", text: $newFolderTitle)
                Button("创建") { Task { await createFavoriteFolder() } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将此视频加入新收藏夹")
            }
            .sheet(isPresented: $showsChapterEditor) {
                chapterEditorSheet
            }
            .task {
                do {
                    let requestedPage = video.requestedPage
                    var refreshed = try await BilibiliIOSAPI.shared.video(bvid: video.bvid)
                    refreshed.requestedPage = requestedPage
                    video = refreshed
                    selectedPart = video.parts.first(where: { $0.page == requestedPage }) ?? video.parts.first
                    if accountPresentation.canUseAccount {
                        folders = try await BilibiliIOSAPI.shared.favoriteFolders()
                    }
                } catch { self.error = error.localizedDescription }
            }
            .safeAreaInset(edge: .bottom) {
                if PlayerService.shared.hasCurrentTrack {
                    IOSMiniPlayerBar(presentation: .legacyOverlay)
                        .frame(height: Theme.Layout.FloatingChrome.miniPlayerHeight)
                        .padding(.horizontal, Theme.Layout.FloatingChrome.horizontalMargin)
                }
            }
        }
    }

    private var chapterEditorSheet: some View {
        NavigationStack {
            Form {
                TextField("章节时间（秒）", text: $editingChapterStart)
                    .keyboardType(.numbersAndPunctuation)
                TextField("章节标题", text: $editingChapterTitle)
            }
            .navigationTitle("编辑章节")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showsChapterEditor = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: saveEditedChapter)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func saveEditedChapter() {
        guard let editingChapterID,
              let index = editableChapters.firstIndex(where: { $0.id == editingChapterID }),
              let start = TimeInterval(editingChapterStart) else {
            showsChapterEditor = false
            return
        }
        let title = editingChapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard start >= 0, !title.isEmpty else { return }
        editableChapters[index].start = start
        editableChapters[index].title = title
        editableChapters.sort { $0.start < $1.start }
        for itemIndex in editableChapters.indices {
            editableChapters[itemIndex].end = itemIndex + 1 < editableChapters.count
                ? editableChapters[itemIndex + 1].start
                : TimeInterval.greatestFiniteMagnitude
        }
        saveCommentChapters()
        showsChapterEditor = false
    }

    private func play(_ part: BilibiliVideo.Part) async {
        isLoading = true
        defer { isLoading = false }
        do {
            try BilibiliPlaybackController.shared.play(video: video, part: part)
            selectedPart = part
        } catch { self.error = error.localizedDescription }
    }

    private func loadComments(append: Bool = false) async {
        let nextPage = append ? commentsPage + 1 : 1
        do {
            let page = try await BilibiliIOSAPI.shared.comments(aid: video.aid, page: nextPage)
            let pageLikedIDs = Set(page.items.filter(\.isLiked).map(\.id))
            if append {
                let existing = Set(comments.map(\.id))
                comments.append(contentsOf: page.items.filter { !existing.contains($0.id) })
                likedCommentIDs.formUnion(pageLikedIDs)
            } else {
                comments = page.items
                likedCommentIDs = pageLikedIDs
                repliesByRoot = [:]
                replyPages = [:]
                hasMoreRepliesByRoot = [:]
                expandedReplyRoots = []
            }
            commentsPage = page.nextPage - 1
            hasMoreComments = !page.isEnd
            commentsLoaded = true
        }
        catch { self.error = error.localizedDescription }
    }

    private func loadReplies(for comment: BilibiliComment) async {
        let nextPage = (replyPages[comment.id] ?? 0) + 1
        do {
            let page = try await BilibiliIOSAPI.shared.commentReplies(
                aid: video.aid, rootID: comment.id, page: nextPage
            )
            let existing = repliesByRoot[comment.id] ?? comment.replies
            let seen = Set(existing.map(\.id))
            repliesByRoot[comment.id] = existing + page.items.filter { !seen.contains($0.id) }
            replyPages[comment.id] = page.nextPage - 1
            hasMoreRepliesByRoot[comment.id] = !page.isEnd
        } catch { self.error = error.localizedDescription }
    }

    private func toggleCommentLike(_ comment: BilibiliComment) async {
        let shouldLike = !likedCommentIDs.contains(comment.id)
        do {
            try await BilibiliIOSAPI.shared.likeComment(aid: video.aid, replyID: comment.id, liked: shouldLike)
            if shouldLike { likedCommentIDs.insert(comment.id) } else { likedCommentIDs.remove(comment.id) }
        } catch { self.error = error.localizedDescription }
    }

    private func sendComment(replyTo: Int64? = nil) async {
        do {
            let message = replyTo == nil ? commentDraft : replyDraft
            try await BilibiliIOSAPI.shared.sendComment(
                aid: video.aid, message: message, root: replyTo, parent: replyTo
            )
            if replyTo == nil {
                commentDraft = ""
            } else {
                replyDraft = ""
                replyTargetID = nil
            }
            await loadComments()
        } catch { self.error = error.localizedDescription }
    }

    private func createFavoriteFolder() async {
        do {
            let folder = try await BilibiliIOSAPI.shared.createFavoriteFolder(title: newFolderTitle)
            folders.append(folder)
            try await BilibiliIOSAPI.shared.setFavorite(folderID: folder.id, aid: video.aid, add: true)
            await refreshSongFavoriteStatus()
        } catch { self.error = error.localizedDescription }
    }

    private func refreshSongFavoriteStatus() async {
        await AccountStore.shared.refreshBilibiliFavoriteStatus(aid: video.aid, force: true)
    }

    private func loadExtras() async {
        guard let part = selectedPart ?? video.parts.first,
              !loadedExtras || extrasCID != part.cid else { return }
        do {
            chapters = []
            subtitles = []
            subtitleLines = []
            let extra = try await BilibiliIOSAPI.shared.chaptersAndSubtitles(bvid: video.bvid, cid: part.cid)
            chapters = extra.chapters
            editableChapters = BilibiliIOSAPI.savedCommentChapters(bvid: video.bvid, cid: part.cid)
            subtitles = extra.subtitles
            loadedExtras = true
            extrasCID = part.cid
        } catch { self.error = error.localizedDescription }
    }

    private func saveCommentChapters() {
        guard let part = selectedPart ?? video.parts.first else { return }
        do {
            try BilibiliIOSAPI.saveCommentChapters(editableChapters, bvid: video.bvid, cid: part.cid)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func importCommentChapters() {
        let imported = BilibiliIOSAPI.commentChapters(from: comments)
        guard !imported.isEmpty else {
            error = "未找到带时间点的章节评论"
            return
        }
        editableChapters = imported
        saveCommentChapters()
    }

    private func loadDanmaku() async {
        guard let part = selectedPart ?? video.parts.first else { return }
        do {
            danmaku = try await BilibiliIOSAPI.shared.danmaku(cid: part.cid)
        } catch { self.error = error.localizedDescription }
    }

    private static func time(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private static func danmakuColor(_ value: UInt32) -> Color {
        Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
#endif
