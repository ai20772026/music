import Foundation
import Testing
@testable import CodaCore

@Suite("Track source policies")
@MainActor
struct TrackSourcePolicyStoreTests {
    @Test func fixedTrackPersistsAcrossStoreInstancesAndCanBeReset() throws {
        let suiteName = "TrackSourcePolicyStoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let original = track(id: 42, source: .netease)
        let selected = track(id: 7, source: .qq)
        let first = TrackSourcePolicyStore(defaults: defaults)
        try first.setFixed(.qq, for: original, to: selected)

        let restored = TrackSourcePolicyStore(defaults: defaults)
        #expect(restored.fixedProvider(for: original) == .qq)
        #expect(restored.preferredTrack(for: original) == selected)
        #expect(restored.preferredTrack(for: selected) == selected)

        restored.setAutomatic(for: original)
        #expect(restored.fixedProvider(for: original) == nil)
        #expect(restored.preferredTrack(for: selected) == nil)
    }

    @Test func rejectsTrackFromAnotherProvider() throws {
        let suiteName = "TrackSourcePolicyStoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let original = track(id: 42, source: .netease)
        let wrongProvider = track(id: 7, source: .qq)
        let store = TrackSourcePolicyStore(defaults: defaults)

        #expect(throws: TrackSourcePolicyError.providerMismatch) {
            try store.setFixed(.kugou, for: original, to: wrongProvider)
        }
    }

    @Test func fixedAudioSourcePersistsAndCanBeReset() throws {
        let suiteName = "TrackSourcePolicyStoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let original = track(id: 42, source: .netease)
        let pin = CustomSourcePin(sourceID: "source-a", sourceName: "音源甲", platform: "wy", token: "flac")

        try TrackSourcePolicyStore(defaults: defaults).setFixedSource(pin, for: original)

        let restored = TrackSourcePolicyStore(defaults: defaults)
        #expect(restored.fixedSource(for: original) == pin)
        try restored.setAutomaticSource(for: original)
        #expect(restored.fixedSource(for: original) == nil)
    }

    private func track(id: Int, source: ProviderSongSource) -> Track {
        let song = ProviderSong(id: id, name: "song", artists: "artist", album: "album",
                                coverURL: nil, duration: 60, source: source)
        return Track(id: id, song: song,
                     artists: [ArtistRef(id: 1, name: "artist")],
                     album: AlbumRef(id: 1, name: "album", picUrl: nil))
    }
}
