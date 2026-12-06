import Foundation

struct AppPlatform: Hashable, Identifiable {
    enum Source: Hashable {
        case music(MusicProvider)
        case bilibili
        case plugin(ExternalPluginKind, String)
    }

    let source: Source
    let name: String

    var id: String {
        switch source {
        case .music(let provider): "music:\(provider.rawValue)"
        case .bilibili: "bilibili"
        case .plugin(let kind, let pluginID): "plugin:\(kind.rawValue):\(pluginID)"
        }
    }

    var provider: MusicProvider? {
        guard case .music(let provider) = source else { return nil }
        return provider
    }
}

@MainActor
enum AppPlatformRegistry {
    static func all() -> [AppPlatform] {
        let configuredOrder = AggregateMode.shared.order
        let providers = configuredOrder + MusicProvider.allCases.filter { !configuredOrder.contains($0) }
        var result = providers.map { AppPlatform(source: .music($0), name: $0.name) }

        #if os(iOS)
        result.append(AppPlatform(source: .bilibili, name: "哔哩哔哩"))
        for kind in ExternalPluginKind.allCases {
            let store = ExternalPluginRegistry.store(for: kind)
            result += store.plugins
                .filter(\.isEnabled)
                .map { AppPlatform(source: .plugin(kind, $0.id), name: $0.name) }
        }
        #endif

        var seen = Set<String>()
        return result.filter { seen.insert($0.id).inserted }
    }

    static func musicProviders(intersecting providers: [MusicProvider]) -> [MusicProvider] {
        let included = Set(providers)
        return all().compactMap(\.provider).filter(included.contains)
    }
}
