import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct MyView: View {
    @AppStorage("localProfile.name") private var localName = "本地账号"
    @AppStorage("localProfile.avatar") private var localAvatar = "person.crop.circle.fill"
    @AppStorage("localProfile.avatarPhoto") private var localAvatarPhoto = Data()
    @AppStorage("localProfile.pageArtworkData") private var localPageArtworkData = Data()
    @AppStorage("localProfile.pageArtworkEnabled") private var isLocalPageArtworkEnabled = false
    @AppStorage("localProfile.pageArtworkAccentHex") private var localPageArtworkAccentHex = ""
    @AppStorage(Theme.pageBackgroundEnabledKey) private var pageBackgroundEnabled = false
    @AppStorage(Theme.pageBackgroundColorHexKey) private var pageBackgroundColorHex = "EC4949"
    @ObservedObject private var accounts = MusicAccountManager.shared
    @ObservedObject private var aggregate = AggregateMode.shared
    @ObservedObject private var localTracks = LocalFavoritesStore.shared
    @ObservedObject private var localAlbums = LocalAlbumFavoritesStore.shared
    @EnvironmentObject private var account: AccountStore
    #if os(iOS)
    @ObservedObject private var bilibiliAccount = BilibiliAccountPresentation.shared
    #endif
    @Environment(\.openDestination) private var openDestination
    @State private var showsProfileEditor = false
    @State private var isExporting = false
    @State private var exportDocument: FavoritesTextDocument?
    @StateObject private var lxmcFilePicker = FilePicker()
    @State private var isImportingLXMC = false
    @State private var pageArtworkTopInset: CGFloat?
    private var phoneLayout = PhonePageLayout()

    private var signedInProviders: [MusicProvider] {
        let providers = Set(accounts.accounts.map(\.provider))
        return AppPlatformRegistry.musicProviders(intersecting: Array(providers))
    }

    private var signedInAccounts: [MusicAccount] {
        signedInProviders.compactMap { provider in
            let candidates = accounts.accounts.filter { $0.provider == provider }
            return candidates.first(where: { aggregate.isUsing($0) }) ?? candidates.first
        }
    }

    var body: some View {
        let pageArtwork = isLocalPageArtworkEnabled ? localPageArtwork : nil
        GeometryReader { geometry in
            let contentTop = geometry.frame(in: .global).minY
            let artworkTopInset = pageArtworkTopInset ?? max(0, contentTop)
            let artworkHeight = pageArtwork.map { geometry.size.width / $0.aspectRatio } ?? 0
            ScenePreservingScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                    if let pageArtwork {
                        localPageArtworkHeader(
                            image: pageArtwork.image,
                            height: artworkHeight + artworkTopInset
                        )
                        .padding(.horizontal, -phoneLayout.contentInset)
                        .offset(y: -artworkTopInset)
                        .padding(.bottom, -artworkTopInset)
                    }
                    profileCard
                    accountCard
                    libraryActions
                    PlayerClearanceSpacer()
                }
                .padding(.horizontal, phoneLayout.contentInset)
                .pageHeaderTopPadding(0)
            }
            .onAppear {
                pageArtworkTopInset = max(0, geometry.frame(in: .global).minY)
                migratePageArtworkTheme()
            }
            .onChange(of: geometry.size) { _ in
                pageArtworkTopInset = max(0, geometry.frame(in: .global).minY)
            }
        }
        .sheet(isPresented: $showsProfileEditor) {
            LocalProfileEditor(
                name: $localName,
                avatar: $localAvatar,
                avatarPhoto: $localAvatarPhoto,
                pageArtworkData: $localPageArtworkData,
                pageArtworkEnabled: $isLocalPageArtworkEnabled,
                pageArtworkAccentHex: $localPageArtworkAccentHex,
                pageBackgroundEnabled: $pageBackgroundEnabled,
                pageBackgroundColorHex: $pageBackgroundColorHex
            )
        }
        .filePickerHost(lxmcFilePicker)
        .fileExporter(isPresented: $isExporting, document: exportDocument, contentType: .plainText,
                      defaultFilename: "合欢乐-本地收藏") { result in
            switch result {
            case .success:
                ToastCenter.shared.show("本地收藏已导出")
            case .failure(let error):
                ToastCenter.shared.show("导出本地收藏失败：\(error.localizedDescription)")
            }
        }
        #if os(iOS)
        .task { await bilibiliAccount.refresh() }
        #endif
    }

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            Button { showsProfileEditor = true } label: {
                HStack(spacing: Theme.Spacing.component) {
                    LocalProfileAvatar(data: localAvatarPhoto, symbol: localAvatar, size: 64)
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        Text(localName.isEmpty ? "本地账号" : localName)
                            .font(Theme.Typography.detailTitle)
                            .foregroundStyle(.primary)
                        Text("编辑头像、名称和页面照片")
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("localProfileCard")

        }
        .padding(Theme.Spacing.component)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
    }

    private func localPageArtworkHeader(image: Image, height: CGFloat) -> some View {
        GeometryReader { geometry in
            image
                .resizable()
                .scaledToFill()
                .frame(width: geometry.size.width, height: height)
                .clipped()
                .mask(alignment: .bottom) {
                    VStack(spacing: 0) {
                        Color.black
                            .frame(height: height * 0.58)
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black.opacity(0.35), location: 0.52),
                                .init(color: .clear, location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: height * 0.42)
                    }
                }
        }
        .frame(height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @MainActor
    private func migratePageArtworkTheme() {
        guard !localPageArtworkData.isEmpty,
              UserDefaults.standard.persistentDomain(
                forName: Bundle.main.bundleIdentifier ?? ""
              )?[Theme.pageBackgroundEnabledKey] == nil else { return }
        if let image = PlatformImage(data: localPageArtworkData) {
            let accentHex = localPageArtworkAccentHex.isEmpty
                ? ArtworkPalette.extract(from: image, cacheKey: "local-profile-page-migration").accentHex
                : localPageArtworkAccentHex
            localPageArtworkAccentHex = accentHex
            pageBackgroundColorHex = accentHex
        }
        pageBackgroundEnabled = true
    }

    private var localPageArtwork: (image: Image, aspectRatio: CGFloat)? {
        guard let image = PlatformImage(data: localPageArtworkData),
              image.size.width > 0, image.size.height > 0 else { return nil }
        return (Image(platformImage: image), image.size.width / image.size.height)
    }

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            HStack {
                Text("已登录的平台")
                    .font(Theme.Typography.sectionTitle)
                Spacer()
                NavigationLink(value: Destination.accountManagement) {
                    Text("管理")
                        .font(Theme.Typography.secondary.weight(.medium))
                }
            }

            #if os(iOS)
            let hasLoggedInAccount = !signedInAccounts.isEmpty || bilibiliAccount.isLoggedIn
            #else
            let hasLoggedInAccount = !signedInAccounts.isEmpty
            #endif
            if !hasLoggedInAccount {
                Text("尚未登录音乐平台账号")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Theme.Spacing.small)
            } else {
                ForEach(signedInAccounts, id: \.id) { account in
                    SwitcherCard(
                        identity: AccountCardIdentity(account),
                        isOn: aggregate.isUsing(account)
                    )
                }
                #if os(iOS)
                if bilibiliAccount.isLoggedIn {
                    BilibiliAccountCard(
                        isLoggedIn: true,
                        accountName: bilibiliAccount.accountName,
                        isEnabled: bilibiliAccount.isEnabled
                    )
                }
                #endif
            }
        }
        .padding(Theme.Spacing.component)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
    }

    private var libraryActions: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            actionRow("本地收藏", icon: "bookmark", destination: .localFavorites)
            Divider().padding(.leading, 48)
            actionRow("本地收藏专辑", icon: "square.stack", destination: .localAlbumFavorites)
            Divider().padding(.leading, 48)
            #endif
            actionRow("下载", icon: "arrow.down.circle", destination: .downloaded)
            Divider().padding(.leading, 48)
            actionRow("最近播放", icon: "clock", destination: .recents)
            Divider().padding(.leading, 48)
            Button(action: beginLXMCImport) {
                Label("导入洛雪歌单", systemImage: "square.and.arrow.down")
                    .font(Theme.Typography.body)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isImportingLXMC)
            .accessibilityIdentifier("importLXMCPlaylist")
            Divider().padding(.leading, 48)
            Button {
                exportDocument = FavoritesTextDocument(text: favoritesExportText)
                isExporting = true
            } label: {
                Label("导出本地收藏", systemImage: "square.and.arrow.up")
                    .font(Theme.Typography.body)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(localTracks.tracks.isEmpty && localAlbums.albums.isEmpty)
            .accessibilityIdentifier("exportLocalFavorites")
            Divider().padding(.leading, 48)
            Button {
                openDestination(.sidebar(.settings))
            } label: {
                Label("设置", systemImage: "gearshape")
                    .font(Theme.Typography.body)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Theme.Spacing.component)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
    }

    private func beginLXMCImport() {
        guard !isImportingLXMC else { return }
        let provider = account.provider
        guard AccountStore.hasSession(provider) else {
            ToastCenter.shared.show("导入洛雪歌单前请先登录音乐平台账号")
            return
        }
        guard provider.supports(.playlistCreation), provider.supports(.playlistTrackAddition) else {
            ToastCenter.shared.show("当前音乐平台不支持创建歌单或添加歌曲")
            return
        }
        lxmcFilePicker.present([.lxmc, .json, .data], asCopy: true) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task { await importLXMC(from: url) }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    ToastCenter.shared.show("打开文件失败：\(error.localizedDescription)")
                }
            }
        }
    }

    @MainActor
    private func importLXMC(from url: URL) async {
        guard !isImportingLXMC else { return }
        isImportingLXMC = true
        defer { isImportingLXMC = false }
        let hasSecurityScope = url.startAccessingSecurityScopedResource()
        defer {
            if hasSecurityScope { url.stopAccessingSecurityScopedResource() }
        }

        do {
            let contents = try LXMCPlaylistArchive.decodeContents(fileAt: url)
            let provider = account.provider
            guard provider.supports(.playlistCreation), provider.supports(.playlistTrackAddition) else {
                ToastCenter.shared.show("当前音乐平台不支持创建歌单或添加歌曲")
                return
            }
            let name = importedPlaylistName(contents.name, from: url)
            let createdPlaylistID = try await MusicProviderContext.scope(provider) {
                try await NeteaseAPI.createPlaylist(name: name, isPrivate: false)
            }
            guard let playlistID = createdPlaylistID else {
                throw MyViewLXMCImportError.playlistCreationFailed
            }

            await account.refreshLibrary(force: true)
            ToastCenter.shared.show("歌单已创建，开始匹配 \(contents.tracks.count) 首歌曲")
            let summary = try await LXMCPlaylistImporter.add(
                contents.tracks,
                playlistID: playlistID,
                provider: provider,
                existingTrackIDs: []
            ) { completed, total in
                if completed == total || completed.isMultiple(of: 10) {
                    ToastCenter.shared.show("正在匹配歌曲：\(completed)/\(total)")
                }
            }
            ToastCenter.shared.show(
                "导入完成：匹配 \(summary.matched) 首，新增 \(summary.added) 首，未匹配 \(summary.unmatched) 首（搜索失败 \(summary.searchFailures) 首）"
            )
        } catch {
            ToastCenter.shared.show("导入失败：\(error.localizedDescription)")
        }
    }

    private func importedPlaylistName(_ name: String?, from url: URL) -> String {
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let stem = url.deletingPathExtension().lastPathComponent
        let prefix = "lx_list_part_"
        let fallback = stem.hasPrefix(prefix) ? String(stem.dropFirst(prefix.count)) : stem
        return fallback.isEmpty ? "导入的洛雪歌单" : fallback
    }

    private var favoritesExportText: String {
        let songs = localTracks.tracks.map { "\($0.name)\t\($0.artistNames)" }
        let albums = localAlbums.albums.map { "\($0.name)\t\($0.artistName)" }
        return (["本地收藏歌曲", "歌名\t作者"] + songs + ["", "本地收藏专辑", "专辑\t作者"] + albums)
            .joined(separator: "\n")
    }

    private func actionRow(_ title: LocalizedStringKey, icon: String, destination: Destination) -> some View {
        NavigationLink(value: destination) {
            Label(title, systemImage: icon)
                .font(Theme.Typography.body)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private enum MyViewLXMCImportError: LocalizedError {
    case playlistCreationFailed

    var errorDescription: String? {
        switch self {
        case .playlistCreationFailed: return "平台未返回新歌单编号"
        }
    }
}

private struct FavoritesTextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    let text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let value = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        text = value
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

private struct LocalProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var name: String
    @Binding var avatar: String
    @Binding var avatarPhoto: Data
    @Binding var pageArtworkData: Data
    @Binding var pageArtworkEnabled: Bool
    @Binding var pageArtworkAccentHex: String
    @Binding var pageBackgroundEnabled: Bool
    @Binding var pageBackgroundColorHex: String
    #if os(iOS)
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var selectedPageArtwork: PhotosPickerItem?
    #endif

    private let avatars = [
        "person.crop.circle.fill", "person.fill", "face.smiling.fill", "music.note",
        "headphones", "sparkles", "cat.fill", "pawprint.fill",
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("头像") {
                    LocalProfileAvatar(data: avatarPhoto, symbol: avatar, size: 72)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Spacing.small)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 56))], spacing: 16) {
                        ForEach(avatars, id: \.self) { symbol in
                            Button {
                                avatar = symbol
                                avatarPhoto = Data()
                            } label: {
                                Image(systemName: symbol)
                                    .font(.system(size: 27))
                                    .foregroundStyle(avatarPhoto.isEmpty && avatar == symbol
                                                     ? AnyShapeStyle(Theme.accent)
                                                     : AnyShapeStyle(.secondary))
                                    .frame(width: 52, height: 52)
                                    .background(avatarPhoto.isEmpty && avatar == symbol ? Theme.accent.opacity(0.12) : .clear, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("选择头像")
                            .accessibilityAddTraits(avatarPhoto.isEmpty && avatar == symbol ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, Theme.Spacing.small)
                    #if os(iOS)
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        Label("从相册选择照片", systemImage: "photo")
                    }
                    .onChange(of: selectedPhoto) { item in
                        guard let item else { return }
                        Task { await importPhoto(item) }
                    }
                    if !avatarPhoto.isEmpty {
                        Button("移除照片", role: .destructive) { avatarPhoto = Data() }
                    }
                    #endif
                }
                Section("名称") {
                    TextField("本地账号", text: $name)
                }
                #if os(iOS)
                Section("页面照片") {
                    Toggle("显示页面照片背景", isOn: $pageArtworkEnabled)
                        .disabled(pageArtworkData.isEmpty)
                        .accessibilityIdentifier("localPageArtworkToggle")
                        .onChange(of: pageArtworkEnabled) { enabled in
                            guard enabled, !pageArtworkData.isEmpty else { return }
                            if !pageArtworkAccentHex.isEmpty {
                                pageBackgroundColorHex = pageArtworkAccentHex
                            }
                            pageBackgroundEnabled = true
                        }

                    PhotosPicker(selection: $selectedPageArtwork, matching: .images) {
                        Label(pageArtworkData.isEmpty ? "选择页面照片" : "更换页面照片", systemImage: "photo")
                    }
                    .onChange(of: selectedPageArtwork) { item in
                        guard let item else { return }
                        Task { await importPageArtwork(item) }
                    }
                    .accessibilityIdentifier("selectLocalPageArtwork")

                    if !pageArtworkData.isEmpty {
                        Button("移除页面照片", systemImage: "trash", role: .destructive) {
                            pageArtworkEnabled = false
                            pageArtworkData = Data()
                            pageArtworkAccentHex = ""
                            pageBackgroundEnabled = false
                            pageBackgroundColorHex = "EC4949"
                        }
                        .accessibilityIdentifier("removeLocalPageArtwork")
                    }
                }
                #endif
            }
            .navigationTitle("编辑本地账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

#if os(iOS)
    @MainActor
    private func importPageArtwork(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data),
                  let optimizedData = Self.optimizedPageArtworkData(image) else {
                ToastCenter.shared.show("无法读取所选页面照片")
                return
            }
            let palette = ArtworkPalette.extract(
                from: image,
                cacheKey: "local-profile-page-\(UUID().uuidString)"
            )
            pageArtworkData = optimizedData
            pageArtworkAccentHex = palette.accentHex
            pageBackgroundColorHex = palette.accentHex
            pageArtworkEnabled = true
            pageBackgroundEnabled = true
            selectedPageArtwork = nil
        } catch {
            ToastCenter.shared.show("导入页面照片失败：\(error.localizedDescription)")
        }
    }

    private static func optimizedPageArtworkData(_ image: UIImage) -> Data? {
        let maximumSide: CGFloat = 1800
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(1, maximumSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.88)
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data),
                  let thumbnail = Self.thumbnailData(image) else {
                ToastCenter.shared.show("无法读取所选照片")
                return
            }
            avatarPhoto = thumbnail
        } catch {
            ToastCenter.shared.show("导入头像失败：\(error.localizedDescription)")
        }
    }

    private static func thumbnailData(_ image: UIImage) -> Data? {
        let side: CGFloat = 512
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = max(side / image.size.width, side / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let rect = CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2,
                          width: size.width, height: size.height)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        return renderer.image { _ in image.draw(in: rect) }.jpegData(compressionQuality: 0.82)
    }
#endif

}

private struct LocalProfileAvatar: View {
    let data: Data
    let symbol: String
    let size: CGFloat

    var body: some View {
        Group {
            #if os(iOS)
            if let image = UIImage(data: data) {
                photo(Image(uiImage: image))
            } else {
                fallback
            }
            #elseif os(macOS)
            if let image = NSImage(data: data) {
                photo(Image(nsImage: image))
            } else {
                fallback
            }
            #else
            fallback
            #endif
        }
        .frame(width: size, height: size)
        .background(Theme.accent.opacity(0.12), in: Circle())
        .clipShape(Circle())
    }

    private var fallback: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.58, weight: .regular))
            .foregroundStyle(Theme.accent)
    }

    private func photo(_ image: Image) -> some View {
        image.resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipped()
    }
}
