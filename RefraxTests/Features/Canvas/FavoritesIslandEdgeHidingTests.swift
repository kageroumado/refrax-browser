import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import Refrax

/// Hide Favorites at the Edge: standing under the control rail, the Favorites island leaves
/// and returns with it, as one train. Off, as it is at first, it stays as the rail hides.
@Suite("Favorites island edge hiding", .serialized)
@MainActor
struct FavoritesIslandEdgeHidingTests {
    private let rail = CGRect(x: 8, y: 8, width: ControlIslandPlacement.railWidth, height: 300)

    /// A window whose rail is snapped to the left edge and hides there, with one favorite.
    private func makeFixture(railHides: Bool = true) throws -> (IslandFixture, Refrax.Tab) {
        let fixture = try IslandFixture()
        let controls = fixture.window.controlIsland
        controls.placement = ControlIslandPlacement(x: 0, y: 0)
        controls.configuration.setHidesAtEdge(railHides)
        controls.railFrame = rail
        controls.railLayoutFrame = rail
        let mail = fixture.tab("Mail")
        try #require(fixture.env.tabManager.makeFavorite(mail, in: fixture.window) != nil)
        fixture.islands.refresh()
        return (fixture, mail)
    }

    /// Sends the rail past its edge, as the pointer staying away does.
    private func hideRail(_ fixture: IslandFixture) {
        fixture.window.controlIsland.hideAtEdge()
        fixture.window.controlIsland.railFrame = .zero
    }

    private func favoritesFrame(_ fixture: IslandFixture) throws -> CGRect {
        try fixture.islands.fullFrame(of: #require(fixture.islands.island(Island.favoritesID)))
    }

    private func menuAction(_ id: String, in fixture: IslandFixture) throws -> MenuAction {
        let island = try #require(fixture.islands.island(Island.favoritesID))
        let actions = FavoritesIslandMenu(island: island, islands: fixture.islands, windowState: fixture.window).actions()
        return try #require(actions.first { $0.id == id })
    }

    @Test
    func `at first the favorites stay on screen as the rail hides`() throws {
        let (fixture, _) = try makeFixture()
        #expect(!fixture.window.controlIsland.configuration.favoritesHideAtEdge)
        #expect(fixture.islands.favoritesCar != nil, "they stand under the rail")

        hideRail(fixture)
        #expect(fixture.window.controlIsland.isHiddenAtEdge)
        #expect(!fixture.islands.favoritesHideWithRail)
        #expect(!fixture.islands.favoritesAreAway)
        #expect(try fixture.islands.hitFrames.contains(favoritesFrame(fixture)))
        #expect(try fixture.islands.favoritesCar == favoritesFrame(fixture), "and stay under its resting place")
    }

    @Test
    func `turned on, the favorites under the rail leave and return with it`() throws {
        let (fixture, _) = try makeFixture()
        let controls = fixture.window.controlIsland
        try menuAction("favorites.hideAtEdge", in: fixture).execute()
        #expect(controls.configuration.favoritesHideAtEdge)
        #expect(try menuAction("favorites.hideAtEdge", in: fixture).state == .on)
        #expect(fixture.islands.favoritesHideWithRail)
        #expect(!fixture.islands.favoritesAreAway, "the rail is on screen, and so are they")

        hideRail(fixture)
        #expect(fixture.islands.favoritesAreAway)
        #expect(try !fixture.islands.hitFrames.contains(favoritesFrame(fixture)), "away, they take no clicks")
        #expect(try fixture.islands.iconRails == [favoritesFrame(fixture)], "their place in the train is kept for the File Island under them")

        controls.revealAtEdge(.pointer)
        #expect(!fixture.islands.favoritesAreAway)
        #expect(try fixture.islands.hitFrames.contains(favoritesFrame(fixture)))

        hideRail(fixture)
        try menuAction("favorites.hideAtEdge", in: fixture).execute()
        #expect(!controls.configuration.favoritesHideAtEdge)
        #expect(!fixture.islands.favoritesAreAway, "turned off, they come back and stay")
    }

    @Test
    func `the reveal brings hidden favorites back with the other islands`() throws {
        let (fixture, _) = try makeFixture()
        fixture.islands.setFavoritesHideAtEdge(true)
        hideRail(fixture)
        #expect(fixture.islands.favoritesAreAway)

        fixture.canvas.toggleFloatingTabs()
        #expect(fixture.islands.isRevealed)
        #expect(!fixture.islands.favoritesAreAway)

        fixture.canvas.toggleFloatingTabs()
        #expect(fixture.islands.favoritesAreAway)
    }

    @Test
    func `with a rail that does not hide, the favorites stay`() throws {
        let (fixture, _) = try makeFixture(railHides: false)
        fixture.islands.setFavoritesHideAtEdge(true)
        #expect(!fixture.islands.favoritesHideWithRail)
        #expect(!fixture.islands.favoritesAreAway)
    }

    @Test
    func `moved from under the rail the favorites never hide, and Reset Favorites Position brings them back`() throws {
        let (fixture, _) = try makeFixture()
        fixture.islands.setFavoritesHideAtEdge(true)
        let home = try favoritesFrame(fixture)

        fixture.islands.moveIsland(Island.favoritesID, to: CGPoint(x: fixture.bounds.maxX - 100, y: 400))
        fixture.islands.endIslandMove(keeping: Island.favoritesID)
        #expect(fixture.islands.favoritesCar == nil)
        #expect(try !menuAction("favorites.hideAtEdge", in: fixture).isEnabled, "the toggle is for favorites under the rail")
        hideRail(fixture)
        #expect(!fixture.islands.favoritesHideWithRail)
        #expect(!fixture.islands.favoritesAreAway)

        try menuAction("favorites.resetPosition", in: fixture).execute()
        let back = try favoritesFrame(fixture)
        #expect(abs(back.minX - home.minX) < 0.001 && abs(back.minY - home.minY) < 0.001)
        #expect(try #require(fixture.islands.island(Island.favoritesID)).placement.railPlacement == nil)
        #expect(try menuAction("favorites.hideAtEdge", in: fixture).isEnabled)
        #expect(fixture.islands.favoritesAreAway, "under the hidden rail again, they are away with it")
    }

    @Test
    func `the reset place is kept for the next window`() throws {
        let (fixture, _) = try makeFixture()
        fixture.islands.moveIsland(Island.favoritesID, to: CGPoint(x: fixture.bounds.maxX - 100, y: 400))
        fixture.islands.endIslandMove(keeping: Island.favoritesID)
        let key = IslandController.favoritesPlacementKey
        let moved = try JSONDecoder().decode(IslandPlacement.self, from: #require(fixture.defaults.data(forKey: key)))
        #expect(moved.railPlacement != nil)

        fixture.islands.resetFavoritesPosition()
        let reset = try JSONDecoder().decode(IslandPlacement.self, from: #require(fixture.defaults.data(forKey: key)))
        #expect(reset.railPlacement == nil)
        #expect(reset.iconsOnly && reset.isPinned, "its shape is kept")
    }

    @Test
    func `the island's own menu holds its setup, then All Favorites; its rows' menus hold the same`() throws {
        let (fixture, mail) = try makeFixture()
        let island = try #require(fixture.islands.island(Island.favoritesID))
        let own = FavoritesIslandMenu(island: island, islands: fixture.islands, windowState: fixture.window).tree().outline
        #expect(own == [
            "Show Favorites with Titles", "Keep Favorites on Screen", "Hide Favorites at the Edge", "Reset Favorites Position", "——",
            "All Favorites",
        ])
        let row = try fixture.rowMenu(mail)
        for title in own where title != "——" {
            #expect(row.contains(title), "\(title) is on a favorite's menu too")
        }
    }

    @Test
    func `the choice survives a relaunch`() throws {
        let suite = "FavoritesIslandEdgeHidingTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!ControlIslandConfiguration(defaults: defaults).favoritesHideAtEdge)

        ControlIslandConfiguration(defaults: defaults).setFavoritesHideAtEdge(true)
        #expect(ControlIslandConfiguration(defaults: defaults).favoritesHideAtEdge)
        #expect(!ControlIslandConfiguration(defaults: defaults).hidesAtEdge, "the rail's own choice is its own")
    }

    @Test
    func `the pointer near hiding favorites keeps the rail awake, with or without a File Island`() {
        let state = ControlIslandState(defaults: nil, configuration: ControlIslandConfiguration(defaults: nil))
        state.hitRegions = [rail]
        let favorites = CGRect(x: rail.minX, y: rail.maxY + FileIslandCoupling.gap, width: rail.width, height: 400)
        let nearFavorites = CGPoint(x: rail.midX, y: favorites.maxY - 10)

        _ = state.tracksPointer(CGPoint(x: 900, y: 900))
        _ = state.tracksPointer(nearFavorites)
        #expect(state.isQuiet)
        #expect(state.companionFrames.isEmpty)

        state.favoritesCompanionFrame = favorites
        _ = state.tracksPointer(nearFavorites)
        #expect(!state.isQuiet)

        let files = CGRect(x: rail.minX, y: favorites.maxY + FileIslandCoupling.gap, width: rail.width, height: 100)
        state.companionFrame = files
        #expect(state.companionFrames == [favorites, files])
    }
}
