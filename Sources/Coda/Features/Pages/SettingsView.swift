import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsManager
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openDestination) private var openDestination
    @AppStorage("localProfile.pageArtworkData") private var pageArtworkData = Data()
    @AppStorage(Theme.pageBackgroundEnabledKey) private var pageBackgroundEnabled = false
    @AppStorage(Theme.pageBackgroundColorHexKey) private var pageBackgroundColorHex = "EC4949"
    @AppStorage(Theme.customForegroundEnabledKey) private var customForegroundEnabled = false
    @AppStorage(Theme.customForegroundColorHexKey) private var customForegroundColorHex = "EC4949"
    #if os(iOS)
    @AppStorage(Theme.nowPlayingArtworkBottomFadeEnabledKey) private var artworkBottomFadeEnabled = true
    @AppStorage(Theme.nowPlayingArtworkBottomFadeIntensityKey) private var artworkBottomFadeIntensity = 0.22
    @AppStorage(Theme.nowPlayingArtworkBottomFadeBlurKey) private var artworkBottomFadeBlur = 32.0
    @AppStorage(Theme.nowPlayingArtworkBottomFadeLengthKey) private var artworkBottomFadeLength = 0.45
    @AppStorage(Theme.nowPlayingArtworkDispersionEnabledKey) private var artworkDispersionEnabled = false
    @AppStorage(Theme.nowPlayingArtworkDispersionIntensityKey) private var artworkDispersionIntensity = 1.0
    #endif
    @StateObject private var customSourcesPresentation = CustomSourcesPresentation()
    @StateObject private var fileImporter = FilePicker()
    @State private var customSourcesExpanded = false
    #if os(iOS)
    /// Edit mode for the whole Form; only the custom-source section turns it on, to reorder.
    @State private var editMode: EditMode = .inactive
    #endif

    var body: some View {
        // Keep custom-source presentations on this stable container rather than
        // the Form, which may be rebuilt while the app moves to the background.
        VStack(spacing: 0) {
            settingsForm.settingsPlayerInset()
                .accessibilityIdentifier("settingsForm")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(CustomSourcesPresenter(presentation: customSourcesPresentation))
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

                    #if os(iOS)
                    Toggle("封面底部柔光渐变", isOn: $artworkBottomFadeEnabled)
                    if artworkBottomFadeEnabled {
                        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                            HStack {
                                Text("渐变强度")
                                Spacer()
                                Text("\(Int((artworkBottomFadeIntensity * 100).rounded()))%")
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $artworkBottomFadeIntensity, in: 0.03...0.55)

                            HStack {
                                Text("模糊程度")
                                Spacer()
                                Text("\(Int(artworkBottomFadeBlur.rounded())) pt")
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $artworkBottomFadeBlur, in: 0...48, step: 1)

                            HStack {
                                Text("过渡范围")
                                Spacer()
                                Text("\(Int((artworkBottomFadeLength * 100).rounded()))%")
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $artworkBottomFadeLength, in: 0.12...0.65)
                        }
                        .font(Theme.Typography.secondary)
                        .padding(.vertical, Theme.Spacing.tight)

                        Toggle("折射与色散效果", isOn: $artworkDispersionEnabled)
                        if artworkDispersionEnabled {
                            HStack {
                                Text("色散强度")
                                    .font(Theme.Typography.secondary)
                                Spacer()
                                Text("\(Int((artworkDispersionIntensity * 100).rounded()))%")
                                    .font(Theme.Typography.secondary)
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $artworkDispersionIntensity, in: 0...1.5)
                        }
                    }
                    #endif
                }

                Section("个性化") {
                    Toggle("图片流体页面背景", isOn: $pageBackgroundEnabled)
                        .disabled(pageArtworkData.isEmpty)
                        .accessibilityHint("使用本地账户页面照片的主色生成流体页面背景")
                    if pageArtworkData.isEmpty {
                        Text("请先在“我的”页的本地账号编辑中选择页面照片")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    } else if pageBackgroundEnabled {
                        ColorPicker("应用页面颜色", selection: pageBackgroundColor, supportsOpacity: false)
                        Text("以此颜色为基调生成平台账户卡片风格的流体背景")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }

                    Toggle("自定义文字和图标颜色", isOn: $customForegroundEnabled)
                    if customForegroundEnabled {
                        ColorPicker("文字和图标颜色", selection: customForegroundColor, supportsOpacity: false)
                    }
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
                    NavigationLink(value: Destination.settingsStorage) {
                        Label("存储空间", systemImage: "internaldrive")
                    }
                    .pageFormNavigationRow()
                    NavigationLink(value: Destination.settingsAbout) {
                        Label("关于", systemImage: "info.circle")
                    }
                    .pageFormNavigationRow()
                    #if os(iOS)
                    NavigationLink(value: Destination.settingsMiscellaneous) {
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

    private var pageBackgroundColor: Binding<Color> {
        Binding(
            get: { Theme.color(fromHex: pageBackgroundColorHex) ?? Theme.accent },
            set: { pageBackgroundColorHex = Theme.hex(from: $0) }
        )
    }

    private var customForegroundColor: Binding<Color> {
        Binding(
            get: { Theme.color(fromHex: customForegroundColorHex) ?? Theme.accent },
            set: { customForegroundColorHex = Theme.hex(from: $0) }
        )
    }

}

@MainActor
struct StorageSettingsPage: View {
    @Environment(\.openDestination) private var openDestination
    @StateObject private var model = StorageSpaceModel()
    @State private var pendingDeletion: StorageItem?
    @State private var automaticLimitMB: Int?

    var body: some View {
        Form {
            StorageSpaceSections(model: model, pendingDeletion: $pendingDeletion,
                                 automaticLimitMB: automaticLimitMB) {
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
        .storageSpaceHost(model: model, pendingDeletion: $pendingDeletion,
                          automaticLimitMB: $automaticLimitMB)
        .settingsPlayerInset()
        .navigationTitle("存储空间")
    }
}

struct AboutSettingsPage: View {
    @State private var showsDisclaimer = false

    var body: some View {
        Form {
            AboutSections(licensesRoute: Destination.openSourceLicenses, showsDisclaimer: $showsDisclaimer)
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
}

#if os(iOS)
struct MiscellaneousSettingsPage: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        Form {
            Section("杂项") {
                Picker("主题", selection: $settings.appearance) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.displayName).tag(appearance)
                    }
                }
                Toggle(isOn: $settings.animatedArtworkEnabled) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        Text("动态封面")
                        Text("播放页查询 Apple Music、artwork.m8tec.top 和 Tidal；歌名、歌手及专辑名会发送给这些服务匹配动态封面")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel("动态封面")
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
}
#endif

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
