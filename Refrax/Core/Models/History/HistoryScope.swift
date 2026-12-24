import Foundation

/// Which spaces' browsing the Command Lens may suggest.
///
/// A space with isolated data sees only its own browsing, and no other space sees it. The
/// spaces with shared data have one pool. A private space sees that pool and its own closed
/// tabs and downloads, which no other space sees.
nonisolated enum HistoryScope: Sendable, Equatable {
    /// Visits from every space.
    case everything

    /// Visits made in one isolated space.
    case isolated(spaceID: UUID)

    /// Visits made anywhere except in the given spaces.
    case shared(excluding: Set<UUID>)

    /// Whether browsing recorded in a space belongs to this scope.
    ///
    /// - Parameter spaceID: The space the browsing was recorded in, or `nil` for favorites
    ///   and imported history, which belong to the shared pool.
    func contains(_ spaceID: UUID?) -> Bool {
        switch self {
        case .everything:
            true
        case let .isolated(id):
            spaceID == id
        case let .shared(excluded):
            spaceID.map { !excluded.contains($0) } ?? true
        }
    }
}

/// The isolated and private spaces that have been deleted.
///
/// What was browsed in them can outlast them, and only this list still tells it apart from the
/// shared pool once the space itself is gone.
nonisolated enum DeletedUnsharedSpaces {
    private static let key = "History.deletedUnsharedSpaceIDs"

    static var ids: Set<UUID> {
        Set((UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:)))
    }

    static func insert(_ spaceID: UUID) {
        UserDefaults.standard.set(ids.union([spaceID]).map(\.uuidString), forKey: key)
    }
}

extension BrowserState {
    /// The browsing that may be suggested while a space is active.
    func historyScope(for space: Space?) -> HistoryScope {
        if let space, space.dataStoreMode.usesSeparateDataStore {
            return .isolated(spaceID: space.id)
        }
        let unshared = spaces.filter { !$0.dataStoreMode.isGlobal && $0.id != space?.id }.map(\.id)
        return .shared(excluding: DeletedUnsharedSpaces.ids.union(unshared))
    }
}
