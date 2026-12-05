import Combine
import Foundation

struct LocalAlbumFavorite: Codable, Hashable, Identifiable {
    let albumID: Int
    let provider: MusicProvider
    let name: String
    let artistName: String
    let coverURL: String?
    let publishTime: Int

    var id: String { "\(provider.rawValue):\(albumID)" }
}

@MainActor
final class LocalAlbumFavoritesStore: ObservableObject {
    static let shared = LocalAlbumFavoritesStore()

    @Published private(set) var albums: [LocalAlbumFavorite] = []
    @Published private(set) var loadError: String?

    private let storageURL: URL

    init(storageURL: URL = CodaPaths.applicationSupport.appendingPathComponent("local-album-favorites.json")) {
        self.storageURL = storageURL
        reload()
    }

    func reload() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            albums = []
            loadError = nil
            return
        }
        do {
            albums = try JSONDecoder().decode([LocalAlbumFavorite].self, from: Data(contentsOf: storageURL))
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    func contains(albumID: Int, provider: MusicProvider) -> Bool {
        albums.contains { $0.albumID == albumID && $0.provider == provider }
    }

    func toggle(_ album: LocalAlbumFavorite) throws {
        var updated = albums
        if let index = updated.firstIndex(where: { $0.id == album.id }) {
            updated.remove(at: index)
        } else {
            updated.insert(album, at: 0)
        }
        try save(updated)
    }

    private func save(_ updated: [LocalAlbumFavorite]) throws {
        try FileManager.default.createDirectory(
            at: storageURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try JSONEncoder().encode(updated).write(to: storageURL, options: .atomic)
        albums = updated
        loadError = nil
    }
}
