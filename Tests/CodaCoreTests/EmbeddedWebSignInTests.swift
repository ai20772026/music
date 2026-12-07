import Foundation
import Testing
@testable import CodaCore

@Suite("Embedded web sign-in")
struct EmbeddedWebSignInTests {
    @Test func cookieHeaderIncludesOnlyCookiesSentToRequestedAddress() throws {
        let cookies = [
            try #require(HTTPCookie(properties: [
                .domain: ".example.com", .path: "/", .name: "session", .value: "signed-in", .secure: "TRUE",
            ])),
            try #require(HTTPCookie(properties: [
                .domain: ".example.com", .path: "/private", .name: "private", .value: "not-sent",
            ])),
            try #require(HTTPCookie(properties: [
                .domain: "other.example.com", .path: "/", .name: "other", .value: "not-sent",
            ])),
        ]

        let header = EmbeddedWebCookieHeader.make(
            cookies: cookies,
            for: try #require(URL(string: "https://api.example.com/")),
            until: ["session"]
        )

        #expect(header == "session=signed-in")
        #expect(EmbeddedWebCookieHeader.make(
            cookies: cookies,
            for: try #require(URL(string: "https://api.example.com/private")),
            until: ["missing"]
        ) == nil)
    }

    @Test @MainActor func myGoWebSignInReturnsOnlyTheRequestedCookieHeader() async throws {
        let pluginID = "mygo-web-sign-in-\(UUID().uuidString)"
        let plugin = ExternalPlugin(
            id: pluginID,
            name: "Web Login Test",
            version: nil,
            author: nil,
            sourceURL: nil,
            script: """
            export async function signIn() {
              return await host.webSignIn({
                url: "https://login.example.com/",
                cookiesOf: "https://api.example.com/",
                until: ["session"],
                userAgent: "Test Browser"
              });
            }
            """,
            manifest: try JSONDecoder().decode(
                MyGoPluginManifest.self,
                from: Data(#"{"id":"web-login-test","permissions":{"network":["api.example.com"]}}"#.utf8)
            ),
            settings: [],
            settingValues: [:],
            isEnabled: true,
            importedAt: Date()
        )
        let runtime = try ExternalPluginRuntime(plugin: plugin)
        let observer = NotificationCenter.default.addObserver(
            forName: .externalPluginWebSignInRequested,
            object: nil,
            queue: .main
        ) { notification in
            guard let request = notification.object as? EmbeddedWebSignInRequest,
                  request.pluginID == pluginID else { return }
            #expect(request.url.absoluteString == "https://login.example.com/")
            #expect(request.cookiesOf.absoluteString == "https://api.example.com/")
            #expect(request.until == ["session"])
            runtime.completeWebSignIn(requestID: request.id, cookie: "session=private", error: nil)
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
            runtime.close()
        }

        let result = try await runtime.invoke("signIn", arguments: [], timeout: 3)
        #expect(result == #"{"cookie":"session=private"}"#)
    }

    @Test func webLoginConfigurationOnlyEnablesCookieBackedPlatforms() {
        #expect(PlatformWebLoginConfiguration.configuration(for: .netease)?.until == ["MUSIC_U"])
        #expect(PlatformWebLoginConfiguration.configuration(for: .qq)?.until == ["qqmusic_key"])
        #expect(PlatformWebLoginConfiguration.configuration(for: .qishui)?.until == ["sessionid"])
        #expect(PlatformWebLoginConfiguration.configuration(for: .kugou) == nil)
        #expect(PlatformWebLoginConfiguration.configuration(for: .bodian) == nil)
    }
}
