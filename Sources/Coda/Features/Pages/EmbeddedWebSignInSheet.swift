import Combine
import Foundation
import SwiftUI
import WebKit

enum EmbeddedWebCookieHeader {
    static func make(
        cookies: [HTTPCookie],
        for url: URL,
        until requiredNames: [String],
        now: Date = Date()
    ) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        let path = url.path.isEmpty ? "/" : url.path
        let matching = cookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            let domainMatches: Bool
            if domain.hasPrefix(".") {
                let root = String(domain.dropFirst())
                domainMatches = host == root || host.hasSuffix("." + root)
            } else {
                domainMatches = host == domain
            }
            let cookiePath = cookie.path.isEmpty ? "/" : cookie.path
            let pathMatches = path == cookiePath
                || (path.hasPrefix(cookiePath)
                    && (cookiePath.hasSuffix("/") || path.dropFirst(cookiePath.count).hasPrefix("/")))
            let secureMatches = !cookie.isSecure || url.scheme?.lowercased() == "https"
            let unexpired = cookie.expiresDate.map { $0 > now } ?? true
            return domainMatches && pathMatches && secureMatches && unexpired && !cookie.value.isEmpty
        }
        guard !requiredNames.isEmpty,
              requiredNames.allSatisfy({ required in matching.contains { $0.name == required } }) else {
            return nil
        }
        return matching
            .sorted { $0.path.count > $1.path.count }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
    }
}

@MainActor
private final class EmbeddedWebLoginSession: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false

    let webView: WKWebView
    private let dataStore: WKWebsiteDataStore

    init(url: URL, userAgent: String?) {
        let dataStore = WKWebsiteDataStore.nonPersistent()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        self.dataStore = dataStore
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        if let userAgent, !userAgent.isEmpty {
            webView.customUserAgent = userAgent
        }
        webView.load(URLRequest(url: url))
    }

    func cookieHeader(for url: URL, until requiredNames: [String]) async -> String? {
        await withCheckedContinuation { continuation in
            dataStore.httpCookieStore.getAllCookies { cookies in
                continuation.resume(
                    returning: EmbeddedWebCookieHeader.make(
                        cookies: cookies,
                        for: url,
                        until: requiredNames
                    )
                )
            }
        }
    }

    func clear() {
        dataStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast,
            completionHandler: {}
        )
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        updateNavigationState(webView)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        updateNavigationState(webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        updateNavigationState(webView)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url,
              url.scheme?.lowercased() == "https" || url.absoluteString == "about:blank" else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard navigationAction.targetFrame == nil,
              let url = navigationAction.request.url,
              url.scheme?.lowercased() == "https" else { return nil }
        webView.load(navigationAction.request)
        return nil
    }

    private func updateNavigationState(_ webView: WKWebView) {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }
}

private struct EmbeddedWebLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: EmbeddedWebLoginSession
    @State private var status = String(localized: "请在网页中完成登录，检测到登录状态后会自动继续")
    @State private var didFinish = false

    let title: String
    let notice: String
    let cookiesOf: URL
    let until: [String]
    let onComplete: (String) -> Void
    let onCancel: (String?) -> Void

    init(
        title: String,
        url: URL,
        cookiesOf: URL,
        until: [String],
        userAgent: String? = nil,
        notice: String,
        onComplete: @escaping (String) -> Void,
        onCancel: @escaping (String?) -> Void
    ) {
        self.title = title
        self.cookiesOf = cookiesOf
        self.until = until
        self.notice = notice
        self.onComplete = onComplete
        self.onCancel = onCancel
        _session = StateObject(wrappedValue: EmbeddedWebLoginSession(url: url, userAgent: userAgent))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text(notice)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Spacing.control)

                WebLoginBrowser(session: session)

                HStack(spacing: Theme.Spacing.control) {
                    Button {
                        session.webView.goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(!session.canGoBack)
                    .accessibilityLabel("后退")

                    Button {
                        session.webView.goForward()
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(!session.canGoForward)
                    .accessibilityLabel("前进")

                    Text(status)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(Theme.Spacing.control)
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { finish(cancelMessage: nil) }
                }
            }
        }
        .frame(minWidth: 360, minHeight: 480)
        .task {
            let deadline = ContinuousClock.now.advanced(by: .seconds(270))
            while !Task.isCancelled, ContinuousClock.now < deadline {
                if let cookie = await session.cookieHeader(for: cookiesOf, until: until) {
                    didFinish = true
                    onComplete(cookie)
                    dismiss()
                    return
                }
                do { try await Task.sleep(for: .milliseconds(400)) }
                catch { return }
            }
            guard !Task.isCancelled, !didFinish else { return }
            status = String(localized: "网页登录超时，请重试")
            finish(cancelMessage: status)
        }
        .onDisappear {
            session.clear()
            if !didFinish { finish(cancelMessage: String(localized: "网页登录已取消")) }
        }
    }

    private func finish(cancelMessage: String?) {
        guard !didFinish else { return }
        didFinish = true
        onCancel(cancelMessage)
        dismiss()
    }
}

#if os(iOS)
private struct WebLoginBrowser: UIViewRepresentable {
    let session: EmbeddedWebLoginSession
    func makeUIView(context: Context) -> WKWebView { session.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
#elseif os(macOS)
private struct WebLoginBrowser: NSViewRepresentable {
    let session: EmbeddedWebLoginSession
    func makeNSView(context: Context) -> WKWebView { session.webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
#endif

struct EmbeddedWebSignInSheet: View {
    let request: EmbeddedWebSignInRequest
    let onComplete: (String) -> Void
    let onCancel: (String?) -> Void

    var body: some View {
        EmbeddedWebLoginView(
            title: String(localized: "登录插件：\(request.pluginName)"),
            url: request.url,
            cookiesOf: request.cookiesOf,
            until: request.until,
            userAgent: request.userAgent,
            notice: String(localized: "此网页使用独立临时会话。登录后，只会将 \(request.cookiesOf.host ?? "") 的 Cookie 提供给插件 \(request.pluginName)。"),
            onComplete: onComplete,
            onCancel: onCancel
        )
    }
}

struct PlatformWebLoginConfiguration {
    let provider: MusicProvider
    let url: URL
    let cookiesOf: URL
    let until: [String]

    var title: String { String(localized: "登录\(provider.name)") }

    static func configuration(for provider: MusicProvider) -> PlatformWebLoginConfiguration? {
        let page: String
        let cookiePage: String
        let required: [String]
        switch provider {
        case .netease:
            page = "https://music.163.com/"
            cookiePage = page
            required = ["MUSIC_U"]
        case .qq:
            page = "https://y.qq.com/"
            cookiePage = page
            required = ["qqmusic_key"]
        case .qishui:
            page = "https://music.douyin.com/"
            cookiePage = page
            required = ["sessionid"]
        case .kugou, .bodian, .migu:
            return nil
        }
        guard let url = URL(string: page), let cookiesOf = URL(string: cookiePage) else { return nil }
        return PlatformWebLoginConfiguration(
            provider: provider,
            url: url,
            cookiesOf: cookiesOf,
            until: required
        )
    }
}

struct PlatformEmbeddedWebLoginSheet: View {
    let configuration: PlatformWebLoginConfiguration
    let onComplete: (String) -> Void
    let onCancel: (String?) -> Void

    var body: some View {
        EmbeddedWebLoginView(
            title: configuration.title,
            url: configuration.url,
            cookiesOf: configuration.cookiesOf,
            until: configuration.until,
            notice: String(localized: "登录状态会在本机验证，网页关闭后清除临时会话。"),
            onComplete: onComplete,
            onCancel: onCancel
        )
    }
}
