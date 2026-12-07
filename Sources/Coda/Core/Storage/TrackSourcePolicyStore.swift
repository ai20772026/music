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

    private struct FixedSourcePolicy: Codable {
        let canonicalIdentity: String
        let aliases: Set<String>
        let pin: CustomSourcePin
    }

    @Published private(set) var fixedProviders: [String: String] = [:]
    private let defaults: UserDefaults
    private let storageKey: String
    private var policies: [String: FixedPolicy] = [:]
    private let sourceStorageKey: String
    private var sourcePolicies: [String: FixedSourcePolicy] = [:]

    init(defaults: UserDefaults = .standard, storageKey: String = "track.source.fixedPolicies",
         sourceStorageKey: String = "track.source.fixedAudioSources") {
        self.defaults = defaults
        self.storageKey = storageKey
        self.sourceStorageKey = sourceStorageKey
        if let data = defaults.data(forKey: storageKey) {
            do {
                let saved = try JSONDecoder().decode([FixedPolicy].self, from: data)
                policies = Dictionary(saved.map { ($0.canonicalIdentity, $0) },
                                      uniquingKeysWith: { _, latest in latest })
            } catch {
                ToastCenter.shared.show("固定音源偏好读取失败：\(error.localizedDescription)")
            }
        }
        if let data = defaults.data(forKey: sourceStorageKey) {
            do {
                let saved = try JSONDecoder().decode([FixedSourcePolicy].self, from: data)
                sourcePolicies = Dictionary(saved.map { ($0.canonicalIdentity, $0) },
                                            uniquingKeysWith: { _, latest in latest })
            } catch {
                ToastCenter.shared.show("固定播放源读取失败：\(error.localizedDescription)")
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

    func fixedSource(for track: Track) -> CustomSourcePin? {
        sourcePolicy(for: track)?.pin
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

    func setFixedSource(_ pin: CustomSourcePin, for track: Track) throws {
        let canonicalIdentity = sourcePolicy(for: track)?.canonicalIdentity ?? track.identityKey
        let aliases: Set<String> = [track.identityKey]
        var updated = sourcePolicies.filter { key, existing in
            key != canonicalIdentity && existing.aliases.isDisjoint(with: aliases)
        }
        updated[canonicalIdentity] = FixedSourcePolicy(
            canonicalIdentity: canonicalIdentity,
            aliases: aliases,
            pin: pin
        )
        try persistSources(updated)
        sourcePolicies = updated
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

    func setAutomaticSource(for track: Track) throws {
        guard let canonicalIdentity = sourcePolicy(for: track)?.canonicalIdentity else { return }
        var updated = sourcePolicies
        updated.removeValue(forKey: canonicalIdentity)
        try persistSources(updated)
        sourcePolicies = updated
    }

    private func policy(for track: Track) -> FixedPolicy? {
        if let direct = policies[track.identityKey] { return direct }
        return policies.values.first { $0.aliases.contains(track.identityKey) }
    }

    private func sourcePolicy(for track: Track) -> FixedSourcePolicy? {
        if let direct = sourcePolicies[track.identityKey] { return direct }
        return sourcePolicies.values.first { $0.aliases.contains(track.identityKey) }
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

    private func persistSources(_ policies: [String: FixedSourcePolicy]) throws {
        let data = try JSONEncoder().encode(Array(policies.values))
        defaults.set(data, forKey: sourceStorageKey)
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
