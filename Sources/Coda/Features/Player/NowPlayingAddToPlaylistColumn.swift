import SwiftUI

/// Uses the same right-hand viewport as comments and the playback queue.
struct NowPlayingAddToPlaylistColumn: View {
    let track: Track
    let onClose: () -> Void

    var body: some View {
        AddToPlaylistContent(track: track, isPlayerPanel: true, onClose: onClose)
            .accessibilityIdentifier("nowPlayingAddToPlaylist")
    }
}

/// Shared by detail-page sheets and the player's responsive side panel.
struct AddToPlaylistContent: View {
    let track: Track
    var isPlayerPanel = false
    let onClose: () -> Void
    @EnvironmentObject private var account: AccountStore
    @Environment(\.nowPlayingFlushPanelEdges) private var flushPanelEdges
    @ObservedObject private var localFavorites = LocalFavoritesStore.shared
    @State private var query = ""
    @State private var newName = ""
    @State private var showsCreate = false
    @FocusState private var isNameFocused: Bool
    @State private var isSaving = false
    @State private var included: Set<Int> = []
    #if os(iOS)
    @ObservedObject private var bilibiliAccount = BilibiliAccountPresentation.shared
    @State private var bilibiliFolders: [BilibiliFavoriteFolder] = []
    @State private var isLoadingBilibiliFolders = false
    @State private var bilibiliFolderError: String?
    #endif

    private var foreground: Color { isPlayerPanel ? .white : .primary }
    private var secondaryForeground: Color { isPlayerPanel ? .white.opacity(0.6) : .secondary }
    private var separator: Color { isPlayerPanel ? .white.opacity(0.08) : .primary.opacity(0.08) }

    #if os(iOS)
    private var isBilibiliTrack: Bool {
        track.externalPlugin == nil
            && track.platformSong?.source == .bilibili
            && track.platformSong?.bilibili != nil
    }

    private var filteredBilibiliFolders: [BilibiliFavoriteFolder] {
        bilibiliFolders.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
    }
    #else
    private var isBilibiliTrack: Bool { false }
    #endif

    private var addPanelTitle: String {
        #if os(iOS)
        if isBilibiliTrack {
            return bilibiliAccount.canUseAccount ? "添加到比站收藏夹" : "本地收藏"
        }
        #endif
        return canAddToCurrentProviderPlaylist ? "添加到歌单" : "本地收藏"
    }

    /// Songs can only be saved on their own platform.
    private var provider: MusicProvider { account.provider(for: track) }
    private var canAddToCurrentProviderPlaylist: Bool {
        #if os(iOS)
        guard track.externalPlugin == nil, track.platformSong?.source != .bilibili else { return false }
        let trackProvider = track.platformSong.flatMap { MusicProvider(rawValue: $0.source.rawValue) } ?? .netease
        return trackProvider == account.provider && account.provider.supports(.playlistTrackAddition)
        #else
        return true
        #endif
    }
    private var trackSourceName: String {
        if track.externalPlugin?.kind == .myGo { return "MyGo" }
        if track.externalPlugin?.kind == .musicFree { return "MusicFree" }
        if track.platformSong?.source == .bilibili { return "比站" }
        return track.provider.name
    }

    private var playlists: [PlaylistSummary] {
        account.createdPlaylists(on: provider).filter {
            query.isEmpty || $0.name.localizedStandardContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            HStack {
                Text(addPanelTitle)
                    .font(Theme.Typography.sectionTitle.weight(.bold))
                Spacer()
                Button {
                    isNameFocused = false
                    onClose()
                } label: {
                    actionIcon("PlaylistClose", size: 22)
                        .frame(width: 36, height: 36)
                        .modifier(PlaylistControlSurface(isPlayerPanel: isPlayerPanel,
                            playerFill: .white.opacity(0.08), shape: Circle(), interactive: true))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlaylistCreationButtonStyle())
                .accessibilityLabel("关闭添加歌单")
                .disabled(isSaving)
            }

            if isBilibiliTrack {
                #if os(iOS)
                bilibiliFavoriteFolderPicker
                #endif
            } else if canAddToCurrentProviderPlaylist {
                collectionSearchBar(placeholder: "搜索歌单")
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        creationRow
                        Divider().overlay(separator)
                        ForEach(playlists) { playlist in
                            playlistRow(playlist)
                            Divider().overlay(separator)
                        }
                        if playlists.isEmpty {
                            Text(query.isEmpty ? "还没有创建歌单" : "没有找到匹配的歌单")
                                .foregroundStyle(secondaryForeground)
                                .frame(maxWidth: .infinity, minHeight: 100)
                        }
                    }
                }
                #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
                #endif
            } else {
                VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                    Text("\(trackSourceName)歌曲不能加入当前音乐平台歌单，可保存到本机的本地收藏夹。")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(secondaryForeground)
                    Button(action: toggleLocalFavorite) {
                        Label(localFavorites.contains(track) ? "从本地收藏夹移除" : "添加到本地收藏夹",
                              systemImage: localFavorites.contains(track) ? "bookmark.fill" : "bookmark")
                            .font(Theme.Typography.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .foregroundStyle(Theme.accent)
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(foreground)
        .padding(.horizontal, isPlayerPanel && flushPanelEdges ? 0 : Theme.Layout.contentInset)
        .padding(.top, isPlayerPanel && flushPanelEdges ? 0 : Theme.Spacing.component)
        .padding(.bottom, isPlayerPanel && flushPanelEdges ? 0 : Theme.Spacing.small)
        #if os(iOS)
        .modifier(PlayerPanelKeyboardInset(enabled: isPlayerPanel))
        #endif
        .disabled(isSaving)
        .overlay { if isSaving { ProgressView().tint(foreground) } }
        #if os(iOS)
        .task(
            id: "\(track.id):\(account.sessionRevision):\(account.bilibiliFavoriteStatusRevision):\(bilibiliAccount.canUseAccount):\(bilibiliAccount.accountName ?? "")"
        ) {
            if isBilibiliTrack { await loadBilibiliFavoriteFolders() }
            else if canAddToCurrentProviderPlaylist { await loadMembership() }
        }
        #else
        .task(id: account.authenticatedAccountID) {
            if canAddToCurrentProviderPlaylist { await loadMembership() }
        }
        #endif
        .onDisappear { isNameFocused = false }
    }

    #if os(iOS)
    @ViewBuilder
    private var bilibiliFavoriteFolderPicker: some View {
        collectionSearchBar(placeholder: "搜索收藏夹")
        if !bilibiliAccount.canUseAccount {
            VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                Text("请先登录并启用比站账号，再选择收藏夹。")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(secondaryForeground)
                Button(action: toggleLocalFavorite) {
                    Label(localFavorites.contains(track) ? "从本地收藏夹移除" : "添加到本地收藏夹",
                          systemImage: localFavorites.contains(track) ? "bookmark.fill" : "bookmark")
                        .font(Theme.Typography.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(Theme.accent)
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
        } else if isLoadingBilibiliFolders {
            ProgressView().tint(foreground)
                .frame(maxWidth: .infinity, minHeight: 100)
        } else if let bilibiliFolderError {
            ErrorStateView(message: bilibiliFolderError) {
                Task { await loadBilibiliFavoriteFolders() }
            }
        } else if filteredBilibiliFolders.isEmpty {
            Text(query.isEmpty ? "没有可用的比站收藏夹" : "没有找到匹配的收藏夹")
                .font(Theme.Typography.secondary)
                .foregroundStyle(secondaryForeground)
                .frame(maxWidth: .infinity, minHeight: 100)
        } else {
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(filteredBilibiliFolders) { folder in
                        bilibiliFolderRow(folder)
                        Divider().overlay(separator)
                    }
                }
            }
        }
    }
    #endif

    private func collectionSearchBar(placeholder: String) -> some View {
        HStack(spacing: Theme.Spacing.control) {
            Image(systemName: "magnifyingglass")
            TextField(placeholder, text: $query)
                .textFieldStyle(.plain)
                #if os(iOS)
                .submitLabel(.search)
                #endif
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("清除搜索")
            }
        }
        .foregroundStyle(secondaryForeground)
        .padding(Theme.Spacing.control)
        .modifier(PlaylistControlSurface(isPlayerPanel: isPlayerPanel,
            playerFill: .black.opacity(0.18), shape: Capsule()))
    }

    #if os(iOS)
    private func bilibiliFolderRow(_ folder: BilibiliFavoriteFolder) -> some View {
        Button {
            addBilibiliTrack(to: folder)
        } label: {
            HStack(spacing: Theme.Spacing.component) {
                Image(systemName: "folder.fill")
                    .font(.title3)
                    .foregroundStyle(foreground)
                    .frame(width: 48, height: 48)
                    .background(foreground.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text(folder.title)
                        .font(Theme.Typography.body.weight(.semibold))
                    Text("\(folder.count) 个视频")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(secondaryForeground)
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(foreground)
            }
            .padding(.vertical, Theme.Spacing.control)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(foreground)
        .accessibilityLabel("添加到比站收藏夹「\(folder.title)」")
    }

    @MainActor
    private func loadBilibiliFavoriteFolders() async {
        guard isBilibiliTrack else { return }
        guard bilibiliAccount.canUseAccount else {
            bilibiliFolders = []
            bilibiliFolderError = nil
            isLoadingBilibiliFolders = false
            return
        }
        isLoadingBilibiliFolders = true
        bilibiliFolderError = nil
        defer { isLoadingBilibiliFolders = false }
        do {
            let folders = try await BilibiliIOSAPI.shared.favoriteFolders()
            guard !Task.isCancelled, bilibiliAccount.canUseAccount else { return }
            bilibiliFolders = folders
        } catch {
            guard !Task.isCancelled else { return }
            bilibiliFolderError = error.localizedDescription
        }
    }

    private func addBilibiliTrack(to folder: BilibiliFavoriteFolder) {
        guard let reference = track.platformSong?.bilibili,
              bilibiliAccount.canUseAccount,
              !isSaving else { return }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            do {
                try await BilibiliIOSAPI.shared.setFavorite(
                    folderID: folder.id,
                    aid: reference.aid,
                    add: true
                )
                await AccountStore.shared.refreshBilibiliFavoriteStatus(aid: reference.aid, force: true)
                ToastCenter.shared.show("已添加到比站收藏夹「\(folder.title)」")
                onClose()
            } catch {
                ToastCenter.shared.show("比站收藏失败：\(error.localizedDescription)")
            }
        }
    }
    #endif

    private func toggleLocalFavorite() {
        let wasSaved = localFavorites.contains(track)
        do {
            try localFavorites.toggle(track)
            ToastCenter.shared.show(wasSaved ? "已从本地收藏夹移除" : "已添加到本地收藏夹")
            onClose()
        } catch {
            ToastCenter.shared.show(error.localizedDescription)
        }
    }

    private var creationRow: some View {
        HStack(spacing: Theme.Spacing.component) {
            Button {
                if !showsCreate { newName = "" }
                showsCreate = true
                isNameFocused = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 25, weight: .medium))
                    .frame(width: 48, height: 48)
                    .modifier(PlaylistControlSurface(isPlayerPanel: isPlayerPanel,
                        playerFill: Theme.accent.opacity(0.13),
                        shape: RoundedRectangle(cornerRadius: 10), interactive: true))
            }
            .accessibilityLabel("新建歌单")
            if showsCreate {
                TextField("歌单名称", text: $newName)
                    .foregroundStyle(foreground)
                    .tint(foreground)
                    .font(Theme.Typography.body.weight(.semibold))
                    .textFieldStyle(.plain)
                    .focused($isNameFocused)
                    #if os(iOS)
                    .submitLabel(.done)
                    #endif
                    .onSubmit { save() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("newPlaylistName")
                    .onAppear { isNameFocused = true }
                Button {
                    isNameFocused = false
                    showsCreate = false
                    newName = ""
                } label: {
                    actionIcon("PlaylistClose", size: 24)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("取消新建歌单")
                Button { save() } label: {
                    actionIcon("PlaylistConfirm", size: 24)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("创建并收藏")
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                Button {
                    newName = ""
                    showsCreate = true
                } label: {
                    Text("新建歌单并收藏")
                        .font(Theme.Typography.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .contentShape(Rectangle())
                }
            }
        }
        .foregroundStyle(Theme.accent)
        .buttonStyle(PlaylistCreationButtonStyle())
        .padding(.vertical, Theme.Spacing.control)
    }

    // PlainButtonStyle fades disabled labels on iPadOS 16. Keep all creation
    // actions on the same accent while the empty-name guard disables submission.
    private struct PlaylistCreationButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(Theme.accent)
                .opacity(configuration.isPressed ? 0.65 : 1)
        }
    }

    private func actionIcon(_ name: String, size: CGFloat) -> some View {
        Image(name)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(foreground)
    }

    private func playlistRow(_ playlist: PlaylistSummary) -> some View {
        let contains = included.contains(playlist.id)
        return Button {
            if contains {
                ToastCenter.shared.show("歌单已包含这首歌")
                onClose()
            } else {
                save(to: playlist)
            }
        } label: {
            HStack(spacing: Theme.Spacing.component) {
                PlaylistArtwork(playlist: playlist, pixelSize: 120, animated: false)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text(playlist.name).font(Theme.Typography.body.weight(.semibold))
                    Text("\(playlist.trackCount) 首" + (contains ? " · 已包含这首歌" : ""))
                        .font(Theme.Typography.secondary).foregroundStyle(secondaryForeground)
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                if contains {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 25, weight: .regular))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 44, height: 44)
                }
            }
            .padding(.vertical, Theme.Spacing.control)
            .contentShape(Rectangle())
        }
        .accessibilityValue(contains ? "已包含这首歌" : "未收藏")
    }

    private func loadMembership() async {
        included = []
        let scope = account.offlineScope
        for playlist in account.createdPlaylists(on: provider) {
            guard !Task.isCancelled, account.offlineScope == scope else { return }
            if let scope, let snapshot = await PlaylistSnapshotStore.shared.load(id: playlist.id, scope: scope),
               snapshot.detail.trackIds.contains(where: { $0.id == track.id }) {
                included.insert(playlist.id)
            }
            if let detail = try? await NeteaseAPI.playlistDetail(id: playlist.id).playlist {
                guard !Task.isCancelled, account.offlineScope == scope else { return }
                if detail.trackIds.contains(where: { $0.id == track.id }) { included.insert(playlist.id) }
                else { included.remove(playlist.id) }
            }
        }
    }

    private func save(to playlist: PlaylistSummary? = nil) {
        guard !isSaving else { return }
        guard account.isLoggedIn(on: provider) else {
            ToastCenter.shared.show("登录后即可收藏歌曲")
            return
        }
        let name = playlist?.name ?? newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            ToastCenter.shared.show("请输入歌单名称")
            return
        }
        isNameFocused = false
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            do {
                let id: Int
                if let playlist { id = playlist.id }
                else {
                    guard let created = try await MusicProviderContext.scope(provider, {
                        try await NeteaseAPI.createPlaylist(name: name, isPrivate: false)
                    }) else {
                        ToastCenter.shared.show("收藏失败：未能创建歌单")
                        return
                    }
                    id = created
                }
                try await NeteaseAPI.playlistTracks(op: "add", playlistID: id, trackIDs: [track.id])
                ToastCenter.shared.show("已收藏到「\(name)」")
                onClose()
                await account.refreshLibrary()
            } catch {
                ToastCenter.shared.show("收藏失败：\(error.localizedDescription)")
                await account.refreshLibrary()
            }
        }
    }
}


/// Player controls retain their original fills over the artwork backdrop.
/// Standalone sheets use the app's shared glass surfaces.
private struct PlaylistControlSurface<S: Shape>: ViewModifier {
    let isPlayerPanel: Bool
    let playerFill: Color
    let shape: S
    var interactive = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPlayerPanel {
            content.background(playerFill, in: shape)
        } else {
            content.compatGlass(interactive: interactive, in: shape)
        }
    }
}
