import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsManager
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openDestination) private var openDestination
    @StateObject private var storageModel = StorageSpaceModel()
    @State private var pendingStorageDeletion: StorageItem?
    @State private var automaticCacheLimitMB: Int?
    @State private var showsDisclaimer = false
    @StateObject private var customSourcesPresentation = CustomSourcesPresentation()
    @StateObject private var fileImporter = FilePicker()
    @State private var customSourcesExpanded = false
    #if os(iOS)
    /// Edit mode for the whole Form; only the custom-source section turns it on, to reorder.
    @State private var editMode: EditMode = .inactive
    #endif

    /// iPhone presents settings in a sheet with its own stack; Mac and iPad
    /// show them in the main content column and push shared destinations.
    private enum SettingsPage: Hashable {
        case about, storage, licenses
        #if os(iOS)
        case misc
        #endif
    }

    private var usesMainColumn: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        true
        #endif
    }

    var body: some View {
        // Keep custom-source presentations on this stable container rather than
        // the Form, which may be rebuilt while the app moves to the background.
        VStack(spacing: 0) {
            settingsForm.settingsPlayerInset()
                .accessibilityIdentifier("settingsForm")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(CustomSourcesPresenter(presentation: customSourcesPresentation))
        .navigationDestination(for: SettingsPage.self) { page in
            switch page {
            case .about:
                if usesMainColumn {
                    aboutSettingsPage(licensesRoute: Destination.openSourceLicenses)
                } else {
                    aboutSettingsPage(licensesRoute: SettingsPage.licenses)
                }
            case .storage:
                storageSettingsPage
            case .licenses:
                OpenSourceLicensesView().settingsPlayerInset()
            #if os(iOS)
            case .misc:
                miscellaneousSettingsPage
            #endif
            }
        }
    }

    private var settingsForm: some View {
        Form {
            Group {
                #if os(macOS)

                AutoMixSettingsSection()
                #endif

                Section("账号") {
                    Button {
                        openDestination(.accountManagement)
                    } label: {
                        Label("账号管理", systemImage: "person.2")
                    }
                    .pageFormNavigationRow()
                }

                Section("音源") {
                    Toggle(isOn: $settings.autoPreferSource) {
                        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                            Text("播放时自动优选")
                            Text("每首歌开始播放时比较官方与自定义音源；自定义音源音质更高时自动切换，已下载歌曲不受影响")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityLabel("播放时自动优选")
                    .accessibilityHint("自定义音源提供更高音质时自动切换")
                }

                Section("播放页") {
                    Toggle(isOn: $settings.nowPlayingArtworkBackdropEnabled) {
                        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                            Text("播放页封面氛围背景")
                            Text("使用封面取色与流动背景衬托清晰封面；关闭可降低老设备负载")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityLabel("播放页封面氛围背景")
                    .accessibilityHint("关闭后使用轻量渐变背景")
                }

                Section {
                    CustomSourcesSection(
                        presentation: customSourcesPresentation,
                        isExpanded: $customSourcesExpanded
                    )
                    #if os(iOS)
                    NavigationLink {
                        PluginManagementView(kind: .musicFree)
                    } label: {
                        Label("MusicFree 插件", systemImage: "puzzlepiece.extension")
                    }
                    .pageFormNavigationRow()
                    NavigationLink {
                        PluginManagementView(kind: .myGo)
                    } label: {
                        Label("MyGo 插件", systemImage: "puzzlepiece.extension")
                    }
                    .pageFormNavigationRow()
                    #endif
                } header: {
                    #if os(iOS)
                    Text("音源与插件")
                    #else
                    Text("自定义音源")
                    #endif
                }

                #if os(macOS)
                Section("外观") {
                    Picker("主题", selection: $settings.appearance) {
                        ForEach(AppAppearance.allCases) { appearance in
                            Text(appearance.displayName).tag(appearance)
                        }
                    }
                    Toggle("桌面歌词", isOn: $settings.showDesktopLyrics)
                    if settings.showDesktopLyrics {
                        Toggle("桌面歌词水平居中", isOn: $settings.desktopLyricsCentered)
                    }
                    Text("在屏幕上悬浮显示当前歌词，可拖动调整位置")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                }
                #endif

                // On iPhone the sheet's openDestination closes settings first.
                #if os(macOS)
                Section("通用") {
                    NavigationLink(value: Destination.shortcuts) {
                        Label("快捷键", systemImage: "keyboard")
                    }
                    .pageFormNavigationRow()
                }
                #endif

                if account.provider == .netease { SyncSettingsSection() }

                Section("更多") {
                    NavigationLink(value: SettingsPage.storage) {
                        Label("存储空间", systemImage: "internaldrive")
                    }
                    .pageFormNavigationRow()
                    NavigationLink(value: SettingsPage.about) {
                        Label("关于", systemImage: "info.circle")
                    }
                    .pageFormNavigationRow()
                    #if os(iOS)
                    NavigationLink(value: SettingsPage.misc) {
                        Label("杂项", systemImage: "ellipsis.circle")
                    }
                    .pageFormNavigationRow()
                    #endif
                }
            }
            .pageFormRows()
            #if os(iOS)
            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            #endif
        }
        .pageFormStyle()
        .nativeTabBarScrolling()
        .filePickerHost(fileImporter)
        #if os(iOS)
        // Only while reordering accounts or custom sources: native grips, as in the play queue.
        .environment(\.editMode, $editMode)
        #endif
        // Leaving settings ends any reordering; the edit mode above resets with the page.
        .onDisappear { SettingsReordering.shared.target = nil }
    }

    private func aboutSettingsPage<Route: Hashable>(licensesRoute: Route) -> some View {
        Form {
            AboutSections(licensesRoute: licensesRoute, showsDisclaimer: $showsDisclaimer)
                .pageFormRows()
            #if os(iOS)
            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            #endif
        }
        .pageFormStyle()
        .nativeTabBarScrolling()
        .settingsPlayerInset()
        .navigationTitle("关于")
        .sheet(isPresented: $showsDisclaimer) { DisclaimerView() }
    }

    private var storageSettingsPage: some View {
        Form {
            StorageSpaceSections(model: storageModel, pendingDeletion: $pendingStorageDeletion,
                                 automaticLimitMB: automaticCacheLimitMB) {
                openDestination(.downloaded)
            }
            .pageFormRows()
            #if os(iOS)
            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            #endif
        }
        .pageFormStyle()
        .nativeTabBarScrolling()
        .storageSpaceHost(model: storageModel, pendingDeletion: $pendingStorageDeletion,
                          automaticLimitMB: $automaticCacheLimitMB)
        .settingsPlayerInset()
        .navigationTitle("存储空间")
    }

    #if os(iOS)
    private var miscellaneousSettingsPage: some View {
        Form {
            Section("杂项") {
                Picker("主题", selection: $settings.appearance) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.displayName).tag(appearance)
                    }
                }
                Toggle(isOn: $settings.animatedArtworkEnabled) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        Text("Apple Music 动态封面")
                        Text("歌名、歌手和专辑名用于查询；未匹配时歌名和歌手还会发送至 Apple 搜索")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel("Apple Music 动态封面")
                Toggle(isOn: $settings.keepNowPlayingAwake) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        Text("播放页常亮")
                        Text("停留在播放页时屏幕不会自动锁定")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel("播放页常亮")
                .accessibilityHint("停留在播放页时屏幕不会自动锁定")
                Toggle(isOn: $settings.mixWithOtherApps) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        Text("允许与其他应用同时播放")
                        Text("锁屏、控制中心与车载将不显示播放的歌曲")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel("允许与其他应用同时播放")
                .accessibilityHint("锁屏、控制中心与车载将不显示播放的歌曲")
                if UIDevice.current.userInterfaceIdiom == .phone {
                    Toggle(isOn: $settings.shakeToRotate) {
                        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                            Text("摇一摇切换横竖屏")
                            Text("开启系统竖排方向锁定时也可切换")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityLabel("摇一摇切换横竖屏")
                    .accessibilityHint("开启系统竖排方向锁定时也可切换")
                }
            }
            .pageFormRows()
            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .pageFormStyle()
        .nativeTabBarScrolling()
        .settingsPlayerInset()
        .navigationTitle("杂项")
    }
    #endif

}

private struct SettingsPlayerInset: ViewModifier {
    @Environment(\.compactWindowLayout) private var compactWindowLayout

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad && !compactWindowLayout {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: Theme.Layout.iPadPlayerChromeClearance)
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private extension View {
    func settingsPlayerInset() -> some View {
        modifier(SettingsPlayerInset())
    }
}
