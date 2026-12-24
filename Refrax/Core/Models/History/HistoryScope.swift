import Foundation

/// Which spaces' browsing the Command Lens may suggest.
///
/// A space with isolated data sees only its own visits, and no other space sees them.
/// Every other space shares one pool.
nonisolated enum HistoryScope: Sendable, Equatable {
    /// Visits from every space.
    case everything

    /// Visits made in one isolated space.
    case isolated(spaceID: UUID)

    /// Visits made anywhere except in the given isolated spaces.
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

/// The isolated spaces that have been deleted.
///
/// Their visits stay in history, and only this list still tells those visits apart from the
/// shared pool's once the space itself is gone.
nonisolated enum DeletedIsolatedSpaces {
    private static let key = "History.deletedIsolatedSpaceIDs"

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
        let isolated = spaces.filter(\.dataStoreMode.usesSeparateDataStore).map(\.id)
        return .shared(excluding: DeletedIsolatedSpaces.ids.union(isolated))
    }
}
