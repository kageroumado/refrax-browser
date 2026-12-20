import SwiftUI

/// The Favorites island's own options: how it shows, whether it stays on screen, hiding at the
/// edge with the control rail, its place, and the way to all favorites. They are on a
/// right-click of the island's empty glass, and on its rows' menus, since most of an icon rail
/// is rows.
@MainActor
struct FavoritesIslandMenu {
    let island: Island
    let islands: IslandController
    let windowState: WindowState

    static let edgeHidingTitle = "Hide Favorites at the Edge"
    static let resetPositionTitle = "Reset Favorites Position"

    func actions() -> [MenuAction] {
        let islands = islands
        let id = island.id
        let windowState = windowState
        let hidesAtEdge = windowState.controlIsland.configuration.favoritesHideAtEdge
        let allFavorites = MenuAction("favorites.all", "All Favorites", symbol: "star", group: .island) { windowState.showDetailTray(.favorites) }
        // Docked in the sidebar the favorites have no shape or place of their own to choose.
        if islands.usesSidebar {
            return [allFavorites]
        }
        return [
            MenuAction(
                "favorites.titles", island.placement.iconsOnly ? "Show Favorites with Titles" : "Show Favorites as Icons",
                symbol: island.placement.iconsOnly ? "list.bullet" : "square.grid.2x2", group: .island,
            ) { islands.toggleIconsOnly(id) },
            MenuAction(
                "favorites.keep", "Keep Favorites on Screen", symbol: "eye", group: .island,
                state: island.placement.isPinned ? .on : .off,
            ) { islands.togglePin(id) },
            // The favorites hide with the control rail, so only where they stand under it.
            MenuAction(
                "favorites.hideAtEdge", Self.edgeHidingTitle, symbol: "sidebar.left", group: .island,
                isEnabled: islands.favoritesCar != nil, state: hidesAtEdge ? .on : .off,
            ) { islands.setFavoritesHideAtEdge(!hidesAtEdge) },
            MenuAction("favorites.resetPosition", Self.resetPositionTitle, symbol: "arrow.counterclockwise", group: .island) {
                islands.resetFavoritesPosition()
            },
            allFavorites,
        ]
    }

    /// The island's own menu: its setup, then the way to all favorites.
    func tree() -> MenuTree {
        let actions = actions()
        return MenuTree(sections: [
            MenuTree.Section(nodes: actions.dropLast().map { .action($0) }),
            MenuTree.Section(nodes: actions.suffix(1).map { .action($0) }),
        ].filter { !$0.nodes.isEmpty })
    }
}

/// The Favorites island's menu, built in its own body so the island is not redrawn with what
/// the menu reads.
struct FavoritesIslandContextMenu: View {
    let island: Island

    @Environment(IslandController.self) private var islands
    @Environment(WindowState.self) private var windowState

    var body: some View {
        MenuTreeView(tree: FavoritesIslandMenu(island: island, islands: islands, windowState: windowState).tree())
    }
}
