import Combine
import Foundation

@MainActor
final class TrackSourcePolicyStore: ObservableObject {
    static let shared = TrackSourcePolicyStore()

    private struct FixedPolicy: Codable {
        let canonicalIdentity: String
        let aliases: Set<String>
        let provider: MusicProvider
        let track: Track
    }

    @Published private(set) var fixedProviders: [String: String] = [:]
    private let defaults: UserDefaults
    private let storageKey: String
    private var policies: [String: FixedPolicy] = [:]

    init(defaults: UserDefaults = .standard, storageKey: String = "track.source.fixedPolicies") {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey) {
            do {
                let saved = try JSONDecoder().decode([FixedPolicy].self, from: data)
                policies = Dictionary(saved.map { ($0.canonicalIdentity, $0) },
                                      uniquingKeysWith: { _, latest in latest })
            } catch {
                ToastCenter.shared.show("固定音源偏好读取失败：\(error.localizedDescription)")
            }
        }
        refreshFixedProviders()
    }

    func fixedProvider(for track: Track) -> MusicProvider? {
        policy(for: track)?.provider
    }

    func preferredTrack(for track: Track) -> Track? {
        policy(for: track)?.track
    }

    func setFixed(_ provider: MusicProvider, for track: Track, to selectedTrack: Track) throws {
        guard selectedTrack.provider == provider else {
            throw TrackSourcePolicyError.providerMismatch
        }
        let canonicalIdentity = policy(for: track)?.canonicalIdentity ?? track.identityKey
        let aliases: Set<String> = [track.identityKey, selectedTrack.identityKey]
        var updated = policies.filter { key, existing in
            key != canonicalIdentity && existing.aliases.isDisjoint(with: aliases)
        }
        let policy = FixedPolicy(
            canonicalIdentity: canonicalIdentity,
            aliases: aliases,
            provider: provider,
            track: selectedTrack
        )
        updated[canonicalIdentity] = policy
        try persist(updated)
        policies = updated
        refreshFixedProviders()
    }

    func setAutomatic(for track: Track) {
        guard let canonicalIdentity = policy(for: track)?.canonicalIdentity else { return }
        var updated = policies
        updated.removeValue(forKey: canonicalIdentity)
        do {
            try persist(updated)
            policies = updated
            refreshFixedProviders()
        } catch {
            ToastCenter.shared.show(error.localizedDescription)
        }
    }

    private func policy(for track: Track) -> FixedPolicy? {
        if let direct = policies[track.identityKey] { return direct }
        return policies.values.first { $0.aliases.contains(track.identityKey) }
    }

    private func refreshFixedProviders() {
        fixedProviders = policies.values.reduce(into: [:]) { result, policy in
            for identity in policy.aliases {
                result[identity] = policy.provider.rawValue
            }
        }
    }

    private func persist(_ policies: [String: FixedPolicy]) throws {
        let data = try JSONEncoder().encode(Array(policies.values))
        defaults.set(data, forKey: storageKey)
    }
}

enum TrackSourcePolicyError: LocalizedError, Equatable {
    case providerMismatch

    var errorDescription: String? {
        switch self {
        case .providerMismatch: String(localized: "所选歌曲与音源平台不匹配")
        }
    }
}
