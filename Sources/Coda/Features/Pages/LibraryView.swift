import SwiftUI

// The same library page is used by phone tabs and compact windows.

struct LibraryView: View {
    @AppStorage(Theme.pageBackgroundEnabledKey) private var pageBackgroundEnabled = false
    @AppStorage(Theme.pageBackgroundColorHexKey) private var pageBackgroundColorHex = "EC4949"
    @Binding var showLogin: Bool
    @Environment(\.openDestination) private var openDestination
    @EnvironmentObject private var account: AccountStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.phoneLandscapeChrome) private var phoneLandscapeChrome
    @ObservedObject private var aggregate = AggregateMode.shared

    var phoneLayout = PhonePageLayout()
    private var isPhone: Bool { phoneLayout.isEnabled }

    var body: some View {
        Group {
            if isPhone {
                phonePage
            } else {
                tabletPage
            }
        }
        .textCase(nil)
        .background {
            if isPhone && phoneLandscapeChrome && pageBackgroundEnabled {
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
        .appTabRootNavigationTitle(String(localized: "音乐库"))
        .panelRefresh(key: "ios-library:\(account.sessionRevision):\(account.libraryRevision):\(SidebarResources.playbackRevision)") { force in
            async let saved: Void = AggregateCollections.shared.refresh(force: force)
            await refresh(force: force)
            await saved
        }
    }

    private func refresh(force: Bool) async {
        if account.provider.supports(.profileStatistics), account.authenticatedAccountID != nil {
            if isPhone { await account.refreshSublists(force: force) }
            return
        }
        await account.refreshLibrary(force: force)
        if account.provider.supports(.collectionArtists) { await account.refreshSublists(force: force) }
    }

    private var phonePage: some View {
        ProfileDetailPage(pageBackgroundColor: pageBackgroundEnabled
            ? Theme.color(fromHex: pageBackgroundColorHex) ?? Theme.accent
            : nil) {
            // Its own stack, so the title can lift it; same spacing as the page's.
            VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                // The section spacing, then the account header's top padding.
                AppTabRootTitleHeader(pageGapBelow: Theme.Spacing.section + Theme.Spacing.component)
                if account.provider.supports(.accountSync) { SyncedLoginButtons() }
                accountHeader
                    .padding(.horizontal, phoneLayout.contentInset)
                    .padding(.top, Theme.Spacing.component)
                if !aggregate.providers.isEmpty { AggregateLibrarySections() }
                PlayerClearanceSpacer()
            }
            .appTabRootTitleLift()
        }
    }

    private var tabletPage: some View {
        List {
            Section {
                if account.provider.supports(.accountSync) { SyncedLoginButtons() }
                accountHeader
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 16, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if !aggregate.providers.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: Theme.Spacing.section) { AggregateLibrarySections() }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }

            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(pageBackgroundEnabled ? .hidden : .automatic)
        .listRowBackground(pageBackgroundEnabled ? Color.clear : nil)
    }

    private var accountHeader: some View {
        LibraryAccountHeader(
            entries: LibraryAccountEntry.enabled,
            loginProvider: account.provider,
            hasCloud: aggregate.hasCloud,
            onLogin: { showLogin = true },
            onCloud: { openPhoneShortcut(.cloud) },
            onRecents: { openPhoneShortcut(.recents, requiresLogin: false) },
            onDownloads: { openPhoneShortcut(.downloaded, requiresLogin: false) },
            showsRecents: false,
            showsDownloads: false
        ) {
            profileMoreActions
        }
    }

    private func openPhoneShortcut(_ destination: Destination, requiresLogin: Bool = true) {
        if requiresLogin && !account.hasAuthCookie {
            showLogin = true
        } else {
            openDestination(destination)
        }
    }

    @ViewBuilder
    private var profileMoreActions: some View {
        #if os(iOS)
        Button { openPhoneShortcut(.bilibili, requiresLogin: false) } label: {
            Text("比站")
        }
        #endif
        Button { openDestination(.accountManagement) } label: {
            Label("账号管理", systemImage: "person.2")
        }
        if !aggregate.providers.isEmpty {
            Button { openPhoneShortcut(.collections, requiresLogin: false) } label: {
                Label("我的收藏", systemImage: "star")
            }
        }
        if account.provider.supports(.playRanking), isPhone {
            Button { openPhoneShortcut(.playRanking) } label: {
                Label("播放排行", systemImage: "chart.bar")
            }
        }
    }
}
