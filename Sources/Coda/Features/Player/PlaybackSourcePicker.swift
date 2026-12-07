import SwiftUI

/// 音源优选: the platform's own tiers beside every custom source's answers
/// for the song that is playing. Picking one moves playback there at the
/// current position; the best is marked, and can be applied automatically.
struct PlaybackSourcePicker: View {
    #if os(iOS)
    private struct PluginMatch: Identifiable {
        let page: ExternalPluginSearchPage
        let track: Track
        var id: String { "\(page.pluginKind.rawValue):\(page.pluginID):\(track.id)" }
    }
    #endif

    struct TrackSourcePolicyPicker: View {
        let track: Track

        @EnvironmentObject private var player: PlayerService
        @Environment(\.dismiss) private var dismiss
        @ObservedObject private var policies = TrackSourcePolicyStore.shared
        @StateObject private var search: DownloadSourceSearch

        init(track: Track) {
            self.track = track
            _search = StateObject(wrappedValue: DownloadSourceSearch(track: track))
        }

        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        Button {
                            chooseAutomatically()
                        } label: {
                            HStack {
                                Label("自动", systemImage: "arrow.trianglehead.2.clockwise")
                                Spacer()
                                if policies.fixedSource(for: track) == nil {
                                    Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        ForEach(search.sources) { source in
                            if let failure = source.failure {
                                Text("\(source.name)：\(failure)")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            if source.isLoading && source.platforms.isEmpty {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("正在匹配 \(source.name)…").foregroundStyle(.secondary)
                                }
                            }
                            ForEach(source.platforms) { platform in
                                ForEach(platform.rows) { row in
                                    if case .found(let found)? = row.result {
                                        sourceButton(row.pin, platform: platform.name, quality: found.quality)
                                    } else if row.result == nil {
                                        HStack {
                                            Text("\(source.name) · \(platform.name) · \(AudioQualityOption.unifiedTitle(quality: CustomSourcePin.quality(token: row.pin.token)))")
                                            Spacer()
                                            ProgressView().controlSize(.small)
                                        }
                                        .font(.subheadline)
                                    }
                                }
                            }
                        }

                        if !search.isSearching && search.best == nil {
                            Text(search.sources.isEmpty ? "没有启用的自定义音源" : "没有找到匹配的自定义音源")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("可用音源")
                    } footer: {
                        Text("手动固定后，这首歌会优先使用所选音源；选择“自动”恢复默认匹配与回退。")
                    }
                }
                .pageFormRows()
                .pageFormStyle()
                .navigationTitle("切换音源")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                }
            }
            .task { await search.run() }
            .onDisappear { search.cancel() }
        }

        private func sourceButton(_ pin: CustomSourcePin, platform: String, quality: AudioQuality) -> some View {
            Button {
                do {
                    try policies.setFixedSource(pin, for: track)
                    player.play(tracks: [track], source: .none)
                    dismiss()
                } catch {
                    ToastCenter.shared.show(error.localizedDescription)
                }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pin.sourceName)
                            .font(.body.weight(.medium))
                        Text("\(platform) · \(AudioQualityOption.unifiedTitle(quality: quality))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if policies.fixedSource(for: track) == pin {
                        Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                    }
                }
            }
            .buttonStyle(.plain)
        }

        private func chooseAutomatically() {
            do {
                try policies.setAutomaticSource(for: track)
                player.play(tracks: [track], source: .none)
                dismiss()
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    let track: Track
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var settings = SettingsManager.shared
    @StateObject private var search: DownloadSourceSearch
    @State private var official: [AudioQualityOption] = []
    @State private var officialState = OfficialState.loading
    #if os(iOS)
    @State private var pluginMatches: [PluginMatch] = []
    @State private var pluginErrors: [String] = []
    @State private var isLoadingPluginMatches = false
    #endif
    @Environment(\.dismiss) private var dismiss

    private enum OfficialState: Equatable { case loading, loaded, failed(String) }

    private enum Best: Equatable {
        case official(AudioQuality)
        case custom(CustomSourcePin, AudioQuality)
    }

    init(track: Track) {
        self.track = track
        _search = StateObject(wrappedValue: DownloadSourceSearch(track: track))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.name).font(.headline).lineLimit(2)
                        Text(currentDescription).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .padding(.vertical, 2)
                }
                Section {
                    Toggle("播放时自动优选", isOn: $settings.autoPreferSource)
                    Button { if let best { apply(best) } } label: {
                        SourceOptionLabel(title: String(localized: "切换到最佳音源"), detail: bestDescription,
                                          isLoading: isComparing, isAvailable: best != nil && !isPlaying(best))
                    }
                    .buttonStyle(.plain)
                    .disabled(best == nil || isComparing || isPlaying(best))
                } header: {
                    Text("自动优选")
                } footer: {
                    Text("开启后，每首歌开始播放时比对官方音源与自定义音源，自定义音源能提供更高音质时自动切换；已下载的歌曲不受影响。")
                }
                if track.externalPlugin == nil, track.platformSong?.source != .bilibili {
                    officialSection
                }
                CustomSourceSections(search: search, bestPin: bestPin, currentPin: currentPin) { pin, _ in
                    choose(.custom(pin))
                }
                #if os(iOS)
                pluginSection
                #endif
            }
            .pageFormRows()
            .pageFormStyle()
            .navigationTitle("音源优选")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { reload() } label: { Label("重新查询", systemImage: "arrow.clockwise") }
                        .disabled(isRefreshing)
                        .help("重新查询")
                }
            }
            .disabled(player.isSwitchingAudioQuality)
            .overlay {
                if player.isSwitchingAudioQuality {
                    ProgressView("正在切换音源…")
                        .padding(16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 560, minHeight: 560, idealHeight: 680)
        #endif
        .task { reload() }
        .onDisappear { search.cancel() }
        .onChange(of: player.currentTrack) { currentTrack in
            if !isSameTrack(currentTrack, track) { dismiss() }
        }
    }

    // MARK: - Official

    @ViewBuilder
    private var officialSection: some View {
        Section {
            switch officialState {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在获取音质…").foregroundStyle(.secondary)
                }
            case .failed(let reason):
                Text(reason).font(.callout).foregroundStyle(.secondary)
            case .loaded:
                if official.isEmpty {
                    Text("官方音源暂无可播放音质").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(official) { option in
                    Button { choose(.official(option.quality)) } label: {
                        SourceOptionLabel(title: option.title, detail: "",
                                          isBest: best == .official(option.quality),
                                          isCurrent: isCurrentOfficial(option.quality))
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("官方音源 · \(track.provider.name)")
        }
    }

    #if os(iOS)
    private var pluginSection: some View {
        Section {
            if isLoadingPluginMatches {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在搜索插件音源…").foregroundStyle(.secondary)
                }
            }
            ForEach(pluginMatches) { match in
                Button {
                    guard isCurrentTrack else { return }
                    player.continueCurrent(as: match.track)
                    dismiss()
                } label: {
                    SourceOptionLabel(title: match.page.source,
                                      detail: "\(match.track.name) · \(match.track.artistNames)")
                }
                .buttonStyle(.plain)
            }
            if !pluginErrors.isEmpty {
                Text(pluginErrors.joined(separator: "；"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !isLoadingPluginMatches && pluginMatches.isEmpty && pluginErrors.isEmpty {
                Text("没有找到匹配的插件歌曲")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("插件音源")
        } footer: {
            Text("仅显示与当前歌曲匹配的插件版本")
        }
    }

    private func loadPluginMatches() async {
        let keyword = [track.name, track.artists.first?.name ?? ""]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: " ")
        guard !keyword.isEmpty else { return }
        isLoadingPluginMatches = true
        pluginMatches = []
        pluginErrors = []
        defer { isLoadingPluginMatches = false }

        let musicFree = await ExternalPluginRegistry.musicFree.searchSongs(keyword, limit: 30, offset: 0)
        guard !Task.isCancelled else { return }
        let myGo = await ExternalPluginRegistry.myGo.searchSongs(keyword, limit: 30, offset: 0)
        guard !Task.isCancelled else { return }
        let pages = musicFree + myGo
        pluginErrors = pages.compactMap(\.error)

        var seen = Set<String>()
        pluginMatches = pages.flatMap { page in
            page.tracks.compactMap { candidate in
                guard matchesPluginTrack(candidate) else { return nil }
                let match = PluginMatch(page: page, track: candidate)
                return seen.insert(match.id).inserted ? match : nil
            }
        }
    }

    private func matchesPluginTrack(_ candidate: Track) -> Bool {
        if let sourceIdentity = SearchIdentity.song(track),
           let candidateIdentity = SearchIdentity.song(candidate) {
            return sourceIdentity.matches(candidateIdentity)
        }
        let sourceTitle = track.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let candidateTitle = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sourceArtists = Set(track.artists.map {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }.filter { !$0.isEmpty })
        let candidateArtists = Set(candidate.artists.map {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }.filter { !$0.isEmpty })
        guard !sourceTitle.isEmpty, sourceTitle == candidateTitle,
              !sourceArtists.isEmpty, !sourceArtists.isDisjoint(with: candidateArtists) else { return false }
        return track.durationMS == 0 || candidate.durationMS == 0
            || abs(track.durationMS - candidate.durationMS) <= 3_000
    }
    #endif

    private func loadOfficial() async {
        officialState = .loading
        official = []
        guard track.externalPlugin == nil, track.platformSong?.source != .bilibili else {
            officialState = .loaded
            return
        }
        guard DownloadManager.shared.network.connected else {
            officialState = .failed(String(localized: "没有网络连接"))
            return
        }
        do {
            let options = AudioQualityOption.unified(try await NeteaseAPI.songAudioQualityOptions(id: track.id))
            guard !Task.isCancelled else { return }
            official = options
            officialState = .loaded
        } catch {
            guard !Task.isCancelled else { return }
            officialState = .failed(PlaybackFailure.describe(error))
        }
    }

    // MARK: - Current and best

    private var isCurrentTrack: Bool { isSameTrack(player.currentTrack, track) }

    private func isSameTrack(_ lhs: Track?, _ rhs: Track) -> Bool {
        guard let lhs else { return false }
        return lhs.identityKey == rhs.identityKey && lhs.isCloud == rhs.isCloud
    }

    private var currentPin: CustomSourcePin? {
        guard isCurrentTrack, player.currentUnblockSourceID == .custom,
              let pinned = player.pinnedSource, pinned.trackID == track.id else { return nil }
        return pinned.pin
    }

    /// The served tier; a restored song that has not loaded yet still shows the badge's tier.
    private var servedQuality: AudioQuality? {
        if let served = player.servedQuality.flatMap(AudioQuality.init(rawValue:)) { return served }
        if case .quality(let level)? = player.audioQualityBadgeState { return AudioQuality(rawValue: level) }
        return nil
    }

    private func isCurrentOfficial(_ quality: AudioQuality) -> Bool {
        guard isCurrentTrack, player.currentUnblockSourceID == nil, !player.playsDownloadedCopy, let servedQuality else { return false }
        return DownloadSourceSearch.rank(servedQuality) == DownloadSourceSearch.rank(quality)
    }

    private var currentDescription: String {
        guard isCurrentTrack else { return "" }
        let quality = servedQuality.map { AudioQualityOption.unifiedTitle(quality: $0) } ?? String(localized: "未知音质")
        if player.playsDownloadedCopy { return String(localized: "当前：已下载的文件 · \(quality)") }
        if let pin = currentPin {
            return String(localized: "当前：\(pin.sourceName) · \(CustomSourcePin.platformName(pin.platform)) · \(quality)")
        }
        if let reference = track.externalPlugin {
            return String(localized: "当前：\(reference.sourceName) · \(quality)")
        }
        if let source = player.currentUnblockSourceID {
            return String(localized: "当前：\(source.displayName) · \(quality)")
        }
        return String(localized: "当前：官方音源 · \(quality)")
    }

    private var isComparing: Bool {
        search.isSearching || officialState == .loading
    }

    private var isRefreshing: Bool {
        #if os(iOS)
        isComparing || isLoadingPluginMatches
        #else
        isComparing
        #endif
    }

    /// The highest tier on offer; the platform's own stream wins a tie.
    private var best: Best? {
        guard !isComparing else { return nil }
        let officialBest = official.max { DownloadSourceSearch.rank($0.quality) < DownloadSourceSearch.rank($1.quality) }
        let custom = search.best
        switch (officialBest, custom) {
        case let (o?, c?):
            return DownloadSourceSearch.rank(c.found.quality) > DownloadSourceSearch.rank(o.quality)
                ? .custom(c.pin, c.found.quality) : .official(o.quality)
        case let (o?, nil): return .official(o.quality)
        case let (nil, c?): return .custom(c.pin, c.found.quality)
        case (nil, nil): return nil
        }
    }

    private var bestPin: CustomSourcePin? {
        if case .custom(let pin, _)? = best { return pin }
        return nil
    }

    private var bestDescription: String {
        if isComparing { return String(localized: "正在比对官方音源与自定义音源…") }
        switch best {
        case .official(let quality)?:
            return String(localized: "官方音源 · \(AudioQualityOption.unifiedTitle(quality: quality))")
        case .custom(let pin, let quality)?:
            return String(localized: "\(pin.sourceName) · \(CustomSourcePin.platformName(pin.platform)) · \(AudioQualityOption.unifiedTitle(quality: quality))")
        case nil:
            return String(localized: "没有可用的音源")
        }
    }

    private func isPlaying(_ best: Best?) -> Bool {
        switch best {
        case .official(let quality)?: return isCurrentOfficial(quality)
        case .custom(let pin, _)?: return currentPin == pin
        case nil: return false
        }
    }

    // MARK: - Actions

    private func reload() {
        search.start()
        Task { await loadOfficial() }
        #if os(iOS)
        Task { await loadPluginMatches() }
        #endif
    }

    private func apply(_ best: Best) {
        switch best {
        case .official(let quality): choose(.official(quality))
        case .custom(let pin, _): choose(.custom(pin))
        }
    }

    private func choose(_ choice: PlaybackSourceChoice) {
        guard isCurrentTrack else { return }
        Task { await player.switchSource(to: choice) }
    }
}
