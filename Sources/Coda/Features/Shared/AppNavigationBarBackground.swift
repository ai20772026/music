import SwiftUI

#if os(iOS)
import UIKit

private struct TransparentNavigationContainerBackgroundProbe: UIViewControllerRepresentable {
    private func makeUIViewController(context: Context) -> ProbeController {
        ProbeController()
    }

    private func updateUIViewController(_ controller: ProbeController, context: Context) {
        controller.clearContainerBackgrounds()
    }

    @MainActor
    private final class ProbeController: UIViewController {
        override func loadView() {
            let view = UIView()
            view.backgroundColor = .clear
            view.isOpaque = false
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
            self.view = view
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            clearContainerBackgrounds()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            clearContainerBackgrounds()
        }

        func clearContainerBackgrounds() {
            var ancestor: UIViewController? = self
            while let controller = ancestor {
                if let view = controller.viewIfLoaded {
                    if view.backgroundColor != .clear { view.backgroundColor = .clear }
                    if view.isOpaque { view.isOpaque = false }
                }
                ancestor = controller.parent
            }
        }
    }
}

struct TransparentPageNavigationBackground: ViewModifier {
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        let instrumentedContent = content.background {
            TransparentNavigationContainerBackgroundProbe()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        if #available(iOS 18.0, *) {
            instrumentedContent
                .containerBackground(.clear, for: .navigation)
                .scrollContentBackground(enabled ? .hidden : .automatic)
        } else if enabled {
            instrumentedContent.scrollContentBackground(.hidden)
        } else {
            instrumentedContent
        }
    }
}

#else
struct TransparentPageNavigationBackground: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View { content }
}
#endif

@MainActor
final class AppChromeScrollState: ObservableObject {
    static let shared = AppChromeScrollState()

    @Published private(set) var opacityProgress: CGFloat = 0

    private init() {}

    func update(contentOffset: CGFloat) {
        let progress = min(max(contentOffset / 72, 0), 1)
        guard abs(progress - opacityProgress) > 0.01 else { return }
        opacityProgress = progress
    }
}

/// The active page supplies its color to the transparent navigation bar.
struct AppPageBackgroundKey: PreferenceKey {
    static var defaultValue: Color?
    static func reduce(value: inout Color?, nextValue: () -> Color?) {
        value = nextValue() ?? value
    }
}

/// A tab root's in-page title. Its page lays out below the navigation bar,
/// so the bar's bottom edge is the page's own top edge.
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

    /// Set on a phone tab root; `AppTabRootTitleHeader` draws it.
    var appTabRootTitle: String? {
        get { self[AppTabRootTitleKey.self] }
        set { self[AppTabRootTitleKey.self] = newValue }
    }
}

/// The large title of a phone tab root, placed first in its scrolling content.
/// UIKit's large title always sits below a full empty bar row; this one
/// starts inside that row so the gap under the status bar is smaller, and
/// the navigation bar stays free of a second title as it scrolls away.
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
                        Color.clear
                            .frame(width: 1, height: 1)
                            .accessibilityHidden(true)
                    }
                }
            }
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
    @State private var pageBackground: Color?
    var phoneLayout = PhonePageLayout()
    @Environment(\.phoneLandscapeChrome) private var phoneLandscapeChrome
    #if os(macOS)
    @ObservedObject private var player = PlayerChromeState.shared
    #endif
    func body(content: Content) -> some View {
        Group {
            #if os(iOS)
            if #available(iOS 26.0, *), phoneLayout.isEnabled, !phoneLandscapeChrome {
                content
                    .toolbarRole(.navigationStack)
                    .toolbar(.visible, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
                    .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            } else {
                content
                    .toolbarRole(.navigationStack)
                    .toolbar(phoneLayout.isEnabled && !phoneLandscapeChrome ? .visible : .hidden, for: .navigationBar)
                    .compatHiddenNavigationBarBackground()
                    .modifier(PhoneNavigationBackground(backgroundColor: pageBackground))
            }
            #else
            content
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
        }
        .onPreferenceChange(AppPageBackgroundKey.self) { pageBackground = $0 }
    }
}

#if os(iOS)
/// Use system material on iOS 26 and a blurred translucent bar on older
/// systems while UIKit retains layout, titles, scroll edges and back gestures.
private struct PhoneNavigationBackground: ViewModifier {
    let backgroundColor: Color?
    var phoneLayout = PhonePageLayout()
    @ViewBuilder
    func body(content: Content) -> some View {
        if phoneLayout.isEnabled {
            content.background(LegacyPhoneNavigationBackground(backgroundColor: backgroundColor))
        } else { content }
    }
}

/// Apply the compatible material to the existing bar, including its status-bar extension.
private struct LegacyPhoneNavigationBackground: UIViewControllerRepresentable {
    let backgroundColor: Color?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject private var scrollState = AppChromeScrollState.shared

    func makeUIViewController(context: Context) -> NavigationBackgroundController {
        NavigationBackgroundController()
    }

    func updateUIViewController(_ controller: NavigationBackgroundController, context: Context) {
        controller.pageBackground = backgroundColor.map { UIColor($0) }
        controller.dark = colorScheme == .dark
        controller.reduceTransparency = reduceTransparency
        controller.opacityProgress = scrollState.opacityProgress
        controller.applyAppearance()
    }
}

private final class NavigationBackgroundController: UIViewController {
    var pageBackground: UIColor?
    var dark = false
    var reduceTransparency = false
    var opacityProgress: CGFloat = 0
    private var cachedHighlight: (dark: Bool, image: UIImage)?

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
            appearance.backgroundEffect = UIBlurEffect(style: dark
                ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight)
            appearance.backgroundColor = (dark ? UIColor.black : .white)
                .withAlphaComponent(GlassSurfaceStyle.faceOpacity(dark: dark) + 0.08 * opacityProgress)
            appearance.backgroundImage = faceHighlight()
            appearance.shadowColor = .clear
        }
        bar.standardAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        bar.compactAppearance = appearance
        bar.compactScrollEdgeAppearance = appearance
    }

    private func faceHighlight() -> UIImage {
        if let cachedHighlight, cachedHighlight.dark == dark { return cachedHighlight.image }
        let size = CGSize(width: 2, height: 128)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let colors = [UIColor.white.withAlphaComponent(dark ? 0.07 : 0.18).cgColor,
                          UIColor.white.withAlphaComponent(0.01).cgColor,
                          UIColor.black.withAlphaComponent(dark ? 0.06 : 0.02).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors as CFArray, locations: [0, 0.5, 1]) {
                renderer.cgContext.drawLinearGradient(gradient, start: .zero,
                    end: CGPoint(x: 0, y: size.height), options: [])
            }
        }.resizableImage(withCapInsets: .zero, resizingMode: .stretch)
        cachedHighlight = (dark, image)
        return image
    }
}

#endif
