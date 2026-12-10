import Foundation

/// Keep app-managed path and service names stable across the release bundle-ID change.
/// The OS may still isolate iOS containers and default Keychain groups by app identity.
enum CodaIdentity {
    static let releaseBundleIdentifier = "com.hhlz.hhy"
    static let developmentBundleIdentifier = "wow.caicai.coda.dev"
    private static let releaseStorageNamespace = "wow.caicai.coda"

    static func namespace(for bundleIdentifier: String?) -> String {
        bundleIdentifier == developmentBundleIdentifier ? developmentBundleIdentifier : releaseStorageNamespace
    }

    static var namespace: String { namespace(for: Bundle.main.bundleIdentifier) }
    static var syncDirectoryName: String { namespace == developmentBundleIdentifier ? "Coda Dev" : "Coda" }
    static func keychainService(_ purpose: String) -> String { namespace + "." + purpose }
    static var releaseRepository: String {
        Bundle.main.object(forInfoDictionaryKey: "CodaReleaseRepository") as? String ?? "aiaiai2077/Hehuanyue"
    }
}
