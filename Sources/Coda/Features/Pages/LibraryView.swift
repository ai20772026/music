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
    @State private var focusedLandscapeAlbumID: String?

    var phoneLayout = PhonePageLayout()
    private var isPhone: Bool { phoneLayout.isEnabled }

    var body: some View {
        Group {
            if isPhone {
                ZStack {
                    if phoneLandscapeChrome {
                        landscapeAlbumPage
                            .transition(.opacity)
                    } else {
                        phonePage
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.32), value: phoneLandscapeChrome)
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

    private var landscapeAlbumPage: some View {
        LibraryLandscapeAlbumCarousel(
            selection: $focusedLandscapeAlbumID
        )
        .background {
            if isPhone && phoneLandscapeChrome && pageBackgroundEnabled {
                Color.clear
            } else {
                Theme.LikedMusic.background(colorScheme)
            }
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

    private struct LibraryLandscapeAlbumCarousel: View {
        @Binding var selection: String?

        @ObservedObject private var collections = AggregateCollections.shared
        @Environment(\.openDestination) private var openDestination
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var dragTranslation: CGFloat = 0

        private var albums: [CollectedItem<AlbumSummary>] { collections.albums }
        private var isLoading: Bool {
            albums.isEmpty && !collections.loadingProviders.isEmpty
        }

        private static let bannerColors = [
            Color(red: 0.98, green: 0.62, blue: 0.43),
            Color(red: 0.38, green: 0.68, blue: 0.91),
            Color(red: 0.73, green: 0.87, blue: 0.42),
            Color(red: 0.97, green: 0.68, blue: 0.32),
            Color(red: 0.58, green: 0.80, blue: 0.90)
        ]

        private var selectedIndex: Int {
            albums.firstIndex { $0.id == selection } ?? 0
        }

        private var visibleIndices: Range<Int> {
            guard !albums.isEmpty else { return 0..<0 }
            let center = Int(position.rounded())
            return max(0, center - 2)..<min(albums.count, center + 3)
        }

        private var indicatorIndices: Range<Int> {
            let count = min(7, albums.count)
            let start = min(max(0, selectedIndex - count / 2), albums.count - count)
            return start..<(start + count)
        }

        private var position: CGFloat {
            let last = CGFloat(max(0, albums.count - 1))
            let raw = CGFloat(selectedIndex) - dragTranslation / max(1, cardWidth * 0.58)
            let bounded = min(last, max(0, raw))
            return bounded + (raw - bounded) * 0.24
        }

        @State private var cardWidth: CGFloat = 300

        var body: some View {
            GeometryReader { geometry in
                let width = min(geometry.size.width * 0.58, geometry.size.height * 0.98)
                let height = min(geometry.size.height * 0.72, 270)
                let step = width * 0.58

                VStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("收藏的专辑")
                            .font(.system(size: 19, weight: .semibold))
                        Spacer()
                        Text("\(albums.count) 张")
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, Theme.Spacing.page)
                    .padding(.top, Theme.Spacing.small)

                    Spacer(minLength: 4)

                    if albums.isEmpty {
                        emptyState
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ZStack {
                            ForEach(visibleIndices, id: \.self) { index in
                                let item = albums[index]
                                let distance = CGFloat(index) - position
                                albumCard(item.shown, index: index, width: width, height: height)
                                    .rotation3DEffect(
                                        .degrees(Double(-distance * 46)),
                                        axis: (x: 0, y: 1, z: 0),
                                        perspective: 0.68
                                    )
                                    .scaleEffect(1 - min(0.14, abs(distance) * 0.07))
                                    .offset(x: distance * step, y: abs(distance) * 5)
                                    .opacity(max(0.15, 1 - abs(distance) * 0.25))
                                    .zIndex(-Double(abs(distance)))
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .highPriorityGesture(dragGesture(step: step))
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("已收藏专辑")
                        .accessibilityValue("\(selectedIndex + 1) / \(albums.count)")
                        .accessibilityAdjustableAction { direction in
                            move(to: selectedIndex + (direction == .increment ? 1 : -1))
                        }
                    }

                    if !albums.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(indicatorIndices, id: \.self) { index in
                                Button {
                                    move(to: index)
                                } label: {
                                    Circle()
                                        .fill(index == selectedIndex ? Theme.accent : Color.secondary.opacity(0.34))
                                        .frame(width: index == selectedIndex ? 9 : 7,
                                               height: index == selectedIndex ? 9 : 7)
                                        .frame(width: 16, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(index + 1) / \(albums.count)")
                                .accessibilityAddTraits(index == selectedIndex ? .isSelected : [])
                            }
                        }
                        .padding(.bottom, Theme.Spacing.small)
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .onAppear { cardWidth = width; synchronizeSelection() }
                .onChange(of: geometry.size) { _ in cardWidth = width }
                .onChange(of: albums.map(\.id)) { _ in synchronizeSelection() }
            }
            .onAppear { synchronizeSelection() }
            .background(Color.clear)
        }

        @ViewBuilder
        private var emptyState: some View {
            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                ErrorStateView(message: errorMessage, retry: retry)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                EmptyStateView(icon: "square.stack", title: "还没有收藏专辑")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }

        private func albumCard(_ album: AlbumSummary, index: Int,
                               width: CGFloat, height: CGFloat) -> some View {
            Button {
                if index == selectedIndex {
                    openDestination(.album(album.id))
                } else {
                    move(to: index)
                }
            } label: {
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Text(album.name)
                            .font(.system(size: 15, weight: .bold))
                            .lineLimit(1)
                        if !album.artistName.isEmpty {
                            Text(album.artistName)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color.black.opacity(0.88))
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .background(Self.bannerColors[index % Self.bannerColors.count])

                    CachedAsyncImage(url: album.picUrl?.resizedImageURL(768), animated: false) {
                        Theme.LikedMusic.cover
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                }
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.white.opacity(0.24), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.28), radius: 18, x: 0, y: 10)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(album.name), \(album.artistName)")
            .accessibilityHint(index == selectedIndex ? "打开专辑" : "居中显示专辑")
        }

        private func dragGesture(step: CGFloat) -> some Gesture {
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    dragTranslation = value.translation.width
                }
                .onEnded { value in
                    let projectedPages = min(3, max(-3, value.predictedEndTranslation.width / step))
                    move(to: Int((CGFloat(selectedIndex) - projectedPages).rounded()))
                }
        }

        private var errorMessage: String? { collections.failures.first?.message }

        private func retry() {
            Task {
                if let failure = collections.failures.first {
                    await collections.load(failure.provider, force: true)
                } else {
                    await collections.refresh(force: true)
                }
            }
        }

        private func move(to index: Int) {
            guard !albums.isEmpty else { return }
            let bounded = min(albums.count - 1, max(0, index))
            withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84)) {
                selection = albums[bounded].id
                dragTranslation = 0
            }
        }

        private func synchronizeSelection() {
            guard !albums.isEmpty else {
                selection = nil
                dragTranslation = 0
                return
            }
            guard let selection, albums.contains(where: { $0.id == selection }) else {
                selection = albums.first?.id
                dragTranslation = 0
                return
            }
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
