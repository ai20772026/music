import Foundation
import Testing
@testable import CodaCore

@MainActor @Suite struct SearchHistoryTests {
    @Test func submittedSearchesPersistAndMoveToTheFront() throws {
        let suiteName = "search-history-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let history = SearchHistoryStore(defaults: defaults, storageKey: "history")
        history.record("  Alpha  ")
        history.record("Beta")
        history.record("alpha")
        history.record("   ")

        #expect(history.queries == ["alpha", "Beta"])
        #expect(SearchHistoryStore(defaults: defaults, storageKey: "history").queries == ["alpha", "Beta"])
    }
}
