import SwiftUI

/// The active page supplies the same color to its system bar and window safe areas.
struct AppPageBackgroundKey: PreferenceKey {
    static var defaultValue: Color?
    static func reduce(value: inout Color?, nextValue: () -> Color?) {
        value = nextValue() ?? value
    }
}

private struct AppMainTitleBoundsKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>?
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

private struct AppMainTitleHiddenKey: PreferenceKey {
    static var defaultValue: Bool?
    static func reduce(value: inout Bool?, nextValue: () -> Bool?) {
        value = nextValue() ?? value
    }
}

private struct AppMainTitleHiddenEnvironmentKey: EnvironmentKey {
    static let defaultValue = false
}

/// A tab root's in-page title. Its page lays out below the navigation bar,
/// so the bar's bottom edge is the page's own top edge.
private struct AppTabRootTitleBoundsKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>?
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

private struct AppTabRootTitleKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

private struct PhoneLandscapeChromeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// A turned iPhone: pages drop their navigation bar for `LandscapeChromeBar`.
    var phoneLandscapeChrome: Bool {
        get { self[PhoneLandscapeChromeKey.self] }
        set { self[PhoneLandscapeChromeKey.self] = newValue }
    }

    var appMainTitleHidden: Bool {
        get { self[AppMainTitleHiddenEnvironmentKey.self] }
        set { self[AppMainTitleHiddenEnvironmentKey.self] = newValue }
    }

    /// Set on a phone tab root; `AppTabRootTitleHeader` draws it.
    var appTabRootTitle: String? {
        get { self[AppTabRootTitleKey.self] }
        set { self[AppTabRootTitleKey.self] = newValue }
    }
}

/// The large title of a phone tab root, placed first in its scrolling content.
/// UIKit's large title always sits below a full empty bar row; this one
/// starts inside that row so the gap under the status bar is smaller, and
/// the bar shows the inline title once it scrolls away, as UIKit's does.
/// Renders nothing where the system large title is used.
/// The stack holding it lifts itself with `appTabRootTitleLift`; the header
/// can't, since a view's laid-out height can't go below zero.
struct AppTabRootTitleHeader: View {
    /// Space the page already puts between the title and the next row.
    var pageGapBelow: CGFloat = 0
    @Environment(\.appTabRootTitle) private var title
    private var phoneLayout = PhonePageLayout()

    init(pageGapBelow: CGFloat = 0) {
        self.pageGapBelow = pageGapBelow
    }

    /// How far the title reaches up into the 44pt bar row.
    static let barOverlap: CGFloat = 36
    /// Every tab keeps the same gap under its title.
    static let gapBelow: CGFloat = 12

    var body: some View {
        if let title {
            Text(title)
                .font(Theme.Typography.pageTitle)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
                .anchorPreference(key: AppTabRootTitleBoundsKey.self, value: .bounds) { $0 }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, phoneLayout.contentInset)
                .padding(.bottom, Self.gapBelow - pageGapBelow)
                .allowsHitTesting(false)
        }
    }
}

/// Lifts the stack whose first row is `AppTabRootTitleHeader` so the title
/// starts inside the navigation bar row.
private struct AppTabRootTitleLift: ViewModifier {
    let pageTopPadding: CGFloat
    @Environment(\.appTabRootTitle) private var title

    func body(content: Content) -> some View {
        content.padding(.top, title == nil ? 0 : -(AppTabRootTitleHeader.barOverlap + pageTopPadding))
    }
}

extension View {
    /// Apply outside the stack's own top padding, passed as `pageTopPadding`.
    func appTabRootTitleLift(pageTopPadding: CGFloat = 0) -> some View {
        modifier(AppTabRootTitleLift(pageTopPadding: pageTopPadding))
    }
}

extension View {
    /// Every main tab shares title sizing and the same native toolbar host.
    func appRootNavigationTitle(_ title: String) -> some View {
        modifier(AppRootNavigationTitle(title: title, tabRoot: false))
    }

    /// A tab's first page. On the phone its large title is drawn by
    /// `AppTabRootTitleHeader`, which the page puts first in its content.
    func appTabRootNavigationTitle(_ title: String) -> some View {
        modifier(AppRootNavigationTitle(title: title, tabRoot: true))
    }

    /// Mark the title itself, rather than the cover or the entire header, so
    /// wrapping, Dynamic Type and different header layouts share one boundary.
    func appMainTitle() -> some View {
        anchorPreference(key: AppMainTitleBoundsKey.self, value: .bounds) { $0 }
    }

    @ViewBuilder
    func appNavigationBarBackground() -> some View {
        modifier(AppNavigationBarBackground())
    }
}

private struct AppRootNavigationTitle: ViewModifier {
    let title: String
    let tabRoot: Bool
    #if os(iOS)
    var phoneLayout = PhonePageLayout()
    @Environment(\.phoneLandscapeChrome) private var phoneLandscapeChrome
    @Environment(\.appMainTitleHidden) private var mainTitleHidden
    private var drawsTitle: Bool { tabRoot && phoneLayout.isEnabled && !phoneLandscapeChrome }
    #endif
    #if os(macOS)
    @ObservedObject private var player = PlayerChromeState.shared
    #endif
    @Environment(\.compactWindowLayout) private var compactWindowLayout

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            // Still named for pushed pages' back buttons.
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(drawsTitle ? .inline : .large)
            .environment(\.appTabRootTitle, drawsTitle ? title : nil)
            .toolbar {
                if drawsTitle {
                    ToolbarItem(placement: .principal) {
                        Text(title)
                            .font(.headline)
                            .opacity(mainTitleHidden ? 1 : 0)
                            .animation(.easeInOut(duration: 0.2), value: mainTitleHidden)
                            .accessibilityHidden(!mainTitleHidden)
                    }
                }
            }
            // While the title shows under the bar, the bar draws nothing over
            // it, like UIKit's large-title scroll edge; one API for every release.
            .toolbarBackground(phoneLayout.isEnabled ? .hidden : .automatic,
                               for: .navigationBar)
            #else
            .navigationTitle(compactWindowLayout ? "" : title)
            .toolbar {
                // AppKit's editor-style title moves leading when actions appear.
                // Use the standard principal item for every compact root tab.
                if compactWindowLayout && !player.showNowPlaying {
                    ToolbarItem(placement: .principal) {
                        Text(title)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            #endif
    }
}

private struct AppNavigationBarBackground: ViewModifier {
    @State private var mainTitleHidden: Bool?
    @State private var pageBackground: Color?
    var phoneLayout = PhonePageLayout()
    @Environment(\.phoneLandscapeChrome) private var phoneLandscapeChrome
    #if os(macOS)
    @ObservedObject private var player = PlayerChromeState.shared
    #endif
    func body(content: Content) -> some View {
        titleTracking(content)
            #if os(iOS)
            .toolbarRole(.navigationStack)
            .toolbar(phoneLayout.isEnabled && !phoneLandscapeChrome ? .visible : .hidden, for: .navigationBar)
            .toolbarBackground(phoneLayout.isEnabled ? .hidden : .automatic, for: .navigationBar)
            .modifier(PhoneNavigationBackground(backgroundColor: pageBackground))
            #else
            // MainWindowConfigurator controls NSToolbar visibility. Hiding the
            // SwiftUI window toolbar also removes the native window buttons
            // from a hidden-titlebar window on current macOS releases.
            .toolbar {
                if phoneLayout.isEnabled && player.showNowPlaying {
                    ToolbarItem(placement: .principal) {
                        Color.clear
                            .frame(width: 1, height: 1)
                            .accessibilityHidden(true)
                    }
                }
            }
            #endif
            .onPreferenceChange(AppPageBackgroundKey.self) { pageBackground = $0 }
    }

    private func titleTracking(_ content: Content) -> some View {
        content
            .environment(\.appMainTitleHidden, mainTitleHidden ?? false)
            .backgroundPreferenceValue(AppMainTitleBoundsKey.self) { anchor in
                GeometryReader { viewport in
                    Color.clear.preference(key: AppMainTitleHiddenKey.self,
                        value: anchor.map { viewport[$0].maxY <= viewport.safeAreaInsets.top })
                }
            }
            .backgroundPreferenceValue(AppTabRootTitleBoundsKey.self) { anchor in
                GeometryReader { viewport in
                    Color.clear.preference(key: AppMainTitleHiddenKey.self,
                        value: anchor.map { viewport[$0].maxY <= 0 })
                }
            }
            .onPreferenceChange(AppMainTitleHiddenKey.self) { mainTitleHidden = $0 }
            // A retained parent page must not consume a pushed page's title.
            .transformPreference(AppMainTitleBoundsKey.self) { $0 = nil }
            .transformPreference(AppTabRootTitleBoundsKey.self) { $0 = nil }
            .transformPreference(AppMainTitleHiddenKey.self) { $0 = nil }
    }
}

#if os(iOS)
/// Keep the system bar transparent on older releases; UIKit still owns layout,
/// titles, buttons, scroll-edge transitions and the back gesture.
private struct PhoneNavigationBackground: ViewModifier {
    let backgroundColor: Color?
    var phoneLayout = PhonePageLayout()
    @ViewBuilder
    func body(content: Content) -> some View {
        if phoneLayout.isEnabled {
            if #available(iOS 26.0, *) { content }
            else { content.background(LegacyPhoneNavigationBackground(backgroundColor: backgroundColor)) }
        } else { content }
    }
}

/// Clear the existing navigation bar, including its status-bar extension.
private struct LegacyPhoneNavigationBackground: UIViewControllerRepresentable {
    let backgroundColor: Color?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func makeUIViewController(context: Context) -> NavigationBackgroundController {
        NavigationBackgroundController()
    }

    func updateUIViewController(_ controller: NavigationBackgroundController, context: Context) {
        controller.pageBackground = backgroundColor.map { UIColor($0) }
        controller.reduceTransparency = reduceTransparency
        controller.applyAppearance()
    }
}

private final class NavigationBackgroundController: UIViewController {
    var pageBackground: UIColor?
    var reduceTransparency = false

    override func loadView() {
        view = UIView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyAppearance()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyAppearance()
    }

    func applyAppearance() {
        // Updates can arrive while a retained tab is off screen. Its next
        // appearance will apply its own environment without recoloring another tab.
        guard isViewLoaded, view.window != nil,
              let bar = navigationController?.navigationBar else { return }
        let appearance = UINavigationBarAppearance()
        if reduceTransparency {
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = pageBackground ?? .systemBackground
        } else {
            appearance.configureWithTransparentBackground()
        }
        appearance.shadowColor = .clear
        bar.standardAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        bar.compactAppearance = appearance
        bar.compactScrollEdgeAppearance = appearance
    }
}

#endif
