import Combine
import Foundation

@MainActor
final class LocalFavoritesStore: ObservableObject {
    static let shared = LocalFavoritesStore()

    @Published private(set) var tracks: [Track] = []
    @Published private(set) var loadError: String?

    private let storageURL: URL

    init(storageURL: URL = CodaPaths.applicationSupport.appendingPathComponent("local-favorites.json")) {
        self.storageURL = storageURL
        reload()
    }

    func reload() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            tracks = []
            loadError = nil
            return
        }
        do {
            tracks = try JSONDecoder().decode([Track].self, from: Data(contentsOf: storageURL))
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    func contains(_ track: Track) -> Bool {
        let key = Self.identityKey(for: track)
        return tracks.contains { Self.identityKey(for: $0) == key }
    }

    func toggle(_ track: Track) throws {
        var updated = tracks
        if let index = updated.firstIndex(where: { Self.identityKey(for: $0) == Self.identityKey(for: track) }) {
            updated.remove(at: index)
        } else {
            updated.insert(track, at: 0)
        }
        try save(updated)
    }

    func add(_ track: Track) throws {
        try add(contentsOf: [track])
    }

    func add(contentsOf additions: [Track]) throws {
        guard !additions.isEmpty else { return }
        var updated = tracks
        var existingIndices: [String: Int] = [:]
        for (index, track) in updated.enumerated() where existingIndices[Self.identityKey(for: track)] == nil {
            existingIndices[Self.identityKey(for: track)] = index
        }

        var imported: [Track] = []
        var importedIndices: [String: Int] = [:]
        for track in additions {
            let key = Self.identityKey(for: track)
            if let index = existingIndices[key] {
                updated[index] = track
            } else if let index = importedIndices[key] {
                imported[index] = track
            } else {
                importedIndices[key] = imported.count
                imported.append(track)
            }
        }
        try save(imported + updated)
    }

    func remove(_ track: Track) throws {
        let key = Self.identityKey(for: track)
        try save(tracks.filter { Self.identityKey(for: $0) != key })
    }

    private func save(_ updated: [Track]) throws {
        try FileManager.default.createDirectory(
            at: storageURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try JSONEncoder().encode(updated).write(to: storageURL, options: .atomic)
        tracks = updated
        loadError = nil
    }

    private static func identityKey(for track: Track) -> String {
        track.identityKey
    }
}
