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
    @ObservedObject private var accounts = MusicAccountManager.shared
    @ObservedObject private var localTracks = LocalFavoritesStore.shared
    @ObservedObject private var localAlbums = LocalAlbumFavoritesStore.shared
    #if os(iOS)
    @ObservedObject private var bilibiliAccount = BilibiliAccountPresentation.shared
    #endif
    @Environment(\.openDestination) private var openDestination
    @State private var showsProfileEditor = false
    @State private var isExporting = false
    @State private var exportDocument: FavoritesTextDocument?
    private var phoneLayout = PhonePageLayout()

    private var signedInProviders: [MusicProvider] {
        let providers = Set(accounts.accounts.map(\.provider))
        return AppPlatformRegistry.musicProviders(intersecting: Array(providers))
    }

    var body: some View {
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                AppTabRootTitleHeader(pageGapBelow: Theme.Spacing.section + 8)
                profileCard
                accountCard
                libraryActions
                PlayerClearanceSpacer()
            }
            .padding(.horizontal, phoneLayout.contentInset)
            .pageHeaderTopPadding(phoneLayout.contentInset)
            .appTabRootTitleLift(pageTopPadding: phoneLayout.contentInset)
            // Preserve the scroll extent reduced by the negative title lift.
            .padding(.bottom, phoneLayout.isEnabled ? AppTabRootTitleHeader.barOverlap : 0)
        }
        .appTabRootNavigationTitle(String(localized: "我的"))
        .sheet(isPresented: $showsProfileEditor) {
            LocalProfileEditor(name: $localName, avatar: $localAvatar, avatarPhoto: $localAvatarPhoto)
        }
        .fileExporter(isPresented: $isExporting, document: exportDocument, contentType: .plainText,
                      defaultFilename: "Coda-本地收藏") { result in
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
        Button { showsProfileEditor = true } label: {
            HStack(spacing: Theme.Spacing.component) {
                LocalProfileAvatar(data: localAvatarPhoto, symbol: localAvatar, size: 64)
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text(localName.isEmpty ? "本地账号" : localName)
                        .font(Theme.Typography.detailTitle)
                        .foregroundStyle(.primary)
                    Text("编辑头像与名称")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(Theme.Spacing.component)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("localProfileCard")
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
            let hasLoggedInAccount = !signedInProviders.isEmpty || bilibiliAccount.isLoggedIn
            #else
            let hasLoggedInAccount = !signedInProviders.isEmpty
            #endif
            if !hasLoggedInAccount {
                Text("尚未登录音乐平台账号")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Theme.Spacing.small)
            } else {
                ForEach(signedInProviders) { provider in
                    HStack(spacing: Theme.Spacing.control) {
                        PlatformMark(provider: provider, size: 26)
                        Text(provider.name)
                            .font(Theme.Typography.body)
                        Spacer()
                        Text("已登录")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, Theme.Spacing.tight)
                }
                #if os(iOS)
                if bilibiliAccount.isLoggedIn {
                    HStack(spacing: Theme.Spacing.control) {
                        Image(systemName: "play.rectangle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(Color(red: 0.92, green: 0.22, blue: 0.42))
                            .frame(width: 26)
                        Text("哔哩哔哩")
                            .font(Theme.Typography.body)
                        Spacer()
                        Text("已登录")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, Theme.Spacing.tight)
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
    #if os(iOS)
    @State private var selectedPhoto: PhotosPickerItem?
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
