import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsManager
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openDestination) private var openDestination
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("localProfile.pageArtworkData") private var pageArtworkData = Data()
    @AppStorage(Theme.pageBackgroundEnabledKey) private var pageBackgroundEnabled = false
    @AppStorage(Theme.pageBackgroundColorHexKey) private var pageBackgroundColorHex = "EC4949"
    @AppStorage(Theme.customForegroundEnabledKey) private var customForegroundEnabled = false
    @AppStorage(Theme.customForegroundColorHexKey) private var customForegroundColorHex = "EC4949"
    @AppStorage(DownloadManager.maximumConcurrentDownloadsKey) private var maximumConcurrentDownloads = 3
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
        .background {
            if pageBackgroundEnabled {
                GeometryReader { geometry in
                    ZStack {
                        Theme.LikedMusic.background(colorScheme)
                        FlowingPaletteArtwork(
                            palette: ArtworkPalette.flowingColors(fromHex: pageBackgroundColorHex),
                            paletteKey: "profile-\(pageBackgroundColorHex)",
                            variant: 0,
                            size: geometry.size,
                            showsBaseGradient: false,
                            isPageBackground: true
                        )
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                }
                .ignoresSafeArea()
            }
        }
        .preference(key: AppPageBackgroundKey.self,
                    value: pageBackgroundEnabled ? Theme.color(fromHex: pageBackgroundColorHex) : nil)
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

                Section("播放规则") {
                    LabeledContent("当前状态", value: "暂不启用")
                    Text("使用项目默认逻辑。")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                }

                Section("下载") {
                    Stepper(value: $maximumConcurrentDownloads, in: 1...6) {
                        HStack {
                            Text("同时下载任务")
                            Spacer()
                            Text("\(maximumConcurrentDownloads)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .onChange(of: maximumConcurrentDownloads) { value in
                        DownloadManager.shared.setMaximumConcurrentDownloads(value)
                    }
                    Text("移动网络下为避免过度使用流量，同时只下载一首")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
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

                Section("支持项目") {
                    NavigationLink {
                        DonationSettingsPage()
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                                Text("请维护者喝杯咖啡")
                                Text("您的支持是持续更新的动力。")
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "cup.and.saucer")
                        }
                    }
                    .pageFormNavigationRow()
                    .accessibilityIdentifier("settingsSponsor")
                }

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
            .pageFormRows(background: pageBackgroundEnabled ? Color.clear : nil)
            #if os(iOS)
            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            #endif
        }
        .pageFormStyle()
        .scrollContentBackground(pageBackgroundEnabled ? .hidden : .automatic)
        .listRowBackground(pageBackgroundEnabled ? Color.clear : nil)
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

struct DonationSettingsPage: View {
    @State private var alipayQR: PlatformImage?
    @State private var wechatQR: PlatformImage?
    @State private var didLoadQRs = false

    var body: some View {
        Form {
            Group {
                Section("捐赠性质") {
                    declarationText("本项目捐赠为自愿支持，属于无偿感谢，不是商品交易、技术服务合同，也不构成购买授权。无论是否捐赠，所有人都有权按照项目开源许可协议获取、使用本项目。捐赠不会解锁专属功能、下载通道、优先支持或任何特权。")
                }

                Section("版权与许可") {
                    declarationText("项目著作权归对应权利人所有，使用、修改、分发规则以仓库 LICENSE 为准。如需要商业授权、商用许可，须另行与作者签署独立协议，捐赠不替代商业授权。")
                }

                Section("无担保与支持承诺") {
                    declarationText("软件按“现状”提供，不承诺无缺陷、稳定可用、持续更新、修复 bug、提供技术答疑。作者没有义务向捐赠者提供优先维护、定制开发等服务。")
                }

                Section("支付与退款") {
                    declarationText("捐赠通过第三方支付渠道完成，支付流程、资金风控、退款规则优先适用支付平台规则。作者不保证无条件退款；如确有重复支付、误付，可联系协商酌情处理，但不构成法定退款承诺。")
                }

                Section("第三方内容风险") {
                    declarationText("本项目只是空壳，没有内置任何第三方数据和接口，使用者应当自行核验第三方数据和接口的版权与合规；捐赠声明不免除使用者自身合规责任。")
                }

                Section {
                    declarationText("本声明仅为风险公示，不替代项目开源许可证。")
                }

                Section("自愿支持") {
                    Text("请使用支付宝或微信扫码。打赏完全自愿，不影响您获取、使用本项目，也不会获得任何额外权益。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    donationQRCode(title: "支付宝", image: alipayQR)
                    donationQRCode(title: "微信支付", image: wechatQR)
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
        .settingsPlayerInset()
        .navigationTitle("自愿打赏捐赠声明")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear(perform: loadQRs)
    }

    private func declarationText(_ text: String) -> some View {
        Text(text)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private func donationQRCode(title: String, image: PlatformImage?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 360)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("\(title)收款二维码")
                    .frame(maxWidth: .infinity)
            } else if didLoadQRs {
                Label("\(title)二维码图片未能加载", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 8)
    }

    private func loadQRs() {
        guard !didLoadQRs else { return }
        alipayQR = Self.loadQR(named: "IMG_9250")
        wechatQR = Self.loadQR(named: "IMG_9248")
        didLoadQRs = true
    }

    private static func loadQR(named name: String) -> PlatformImage? {
        let bundle = Bundle.main.url(forResource: "Coda_CodaCore", withExtension: "bundle")
            .flatMap(Bundle.init(url:)) ?? .module
        guard let url = bundle.url(
            forResource: name,
            withExtension: "JPG",
            subdirectory: "DonationResources"
        ) else { return nil }
        #if os(iOS)
        return UIImage(contentsOfFile: url.path)
        #else
        return NSImage(contentsOf: url)
        #endif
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
