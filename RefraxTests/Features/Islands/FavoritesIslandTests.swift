import AppKit
import Foundation
import Testing
@testable import Refrax

/// The favorites are an island: the favorites that have a tab as its rows, the same in every
/// space, icons only and kept on screen until it is told otherwise.
@Suite("Favorites island", .serialized)
@MainActor
struct FavoritesIslandTests {
    /// Favorites `tab` and rebuilds the islands.
    private func favorite(_ tab: Refrax.Tab, in fixture: IslandFixture) throws {
        try #require(fixture.env.tabManager.makeFavorite(tab, in: fixture.window) != nil)
        fixture.islands.refresh()
    }

    private func favorites(_ fixture: IslandFixture) throws -> Island {
        try #require(fixture.islands.island(Island.favoritesID))
    }

    @Test
    func `A favorited tab leaves its island for the Favorites island`() throws {
        let fixture = try IslandFixture()
        let mail = fixture.tab("Mail")
        let news = fixture.tab("News")

        try favorite(mail, in: fixture)

        let island = try favorites(fixture)
        #expect(island.isFavorites)
        #expect(island.title == "Favorites")
        #expect(island.tabIDs == [mail.id])
        #expect(fixture.islands.island(holding: news.id)?.isDefault == true)
        #expect(fixture.islands.islands.count(where: { $0.allTabIDs.contains(mail.id) }) == 1)
    }

    @Test
    func `It shows icons only and stays on screen with the reveal key up`() throws {
        let fixture = try IslandFixture()
        try favorite(fixture.tab("Mail"), in: fixture)

        let island = try favorites(fixture)

        #expect(island.placement.iconsOnly)
        #expect(island.placement.isPinned)
        #expect(!fixture.canvas.floatingVisibility.isRevealed)
        #expect(fixture.islands.visibleIslands.map(\.id) == [Island.favoritesID])
    }

    @Test
    func `As an icon rail it has no header, and its options are on a favorite's menu`() throws {
        let fixture = try IslandFixture()
        let mail = fixture.tab("Mail")
        try favorite(mail, in: fixture)
        let rail = try favorites(fixture)

        #expect(!rail.hasHeader)
        #expect(fixture.islands.fullFrame(of: rail) == fixture.islands.frame(of: rail))
        let menu = try fixture.rowMenu(mail)
        #expect(menu.contains("Show Favorites with Titles"))
        #expect(menu.contains("Keep Favorites on Screen"))
        #expect(menu.contains("All Favorites"))

        fixture.islands.setIconsOnly(false, for: Island.favoritesID)
        let titled = try favorites(fixture)
        #expect(titled.hasHeader)
        #expect(fixture.islands.fullFrame(of: titled).height == fixture.islands.frame(of: titled).height + IslandGeometry.headerReserve)
    }

    @Test
    func `Under the rail it is a car of the train the File Island couples under`() throws {
        let fixture = try IslandFixture()
        let rail = CGRect(x: 8, y: 8, width: ControlIslandPlacement.railWidth, height: 300)
        fixture.window.controlIsland.railFrame = rail
        fixture.window.controlIsland.railLayoutFrame = rail
        #expect(fixture.islands.iconRails.isEmpty)

        try favorite(fixture.tab("Mail"), in: fixture)
        try favorite(fixture.tab("News"), in: fixture)

        let frame = try fixture.islands.fullFrame(of: favorites(fixture))
        #expect(abs(frame.minX - rail.minX) < 0.001)
        #expect(abs(frame.minY - (rail.maxY + FileIslandCoupling.gap)) < 0.001)
        #expect(fixture.islands.iconRails == [frame])
        #expect(FileIslandCoupling.cars(under: rail, among: fixture.islands.iconRails) == [frame])

        // Moved to the window's other side, it is no car: the File Island couples under the rail.
        fixture.islands.moveIsland(Island.favoritesID, to: CGPoint(x: fixture.bounds.maxX - 100, y: 400))
        fixture.islands.endIslandMove(keeping: Island.favoritesID)
        #expect(FileIslandCoupling.cars(under: rail, among: fixture.islands.iconRails).isEmpty)

        // Shown with titles it is no icon rail, and so no car.
        fixture.islands.setIconsOnly(false, for: Island.favoritesID)
        #expect(fixture.islands.iconRails.isEmpty)
    }

    // MARK: - Coupling under the rail

    private let rail = CGRect(x: 600, y: 200, width: ControlIslandPlacement.railWidth, height: 300)

    /// A window with a rail away from every edge and two favorites coupled under it.
    private func coupledFixture(defaults: UserDefaults? = nil) throws -> IslandFixture {
        let fixture = try IslandFixture(defaults: defaults)
        fixture.window.controlIsland.railFrame = rail
        fixture.window.controlIsland.railLayoutFrame = rail
        try favorite(fixture.tab("Mail"), in: fixture)
        try favorite(fixture.tab("News"), in: fixture)
        return fixture
    }

    private func frame(_ fixture: IslandFixture) throws -> CGRect {
        try fixture.islands.fullFrame(of: favorites(fixture))
    }

    /// Drags the Favorites island by `translation` from where it stands, without letting go.
    private func drag(_ fixture: IslandFixture, from start: CGPoint, by translation: CGSize) {
        fixture.islands.draggedIslandID = Island.favoritesID
        fixture.islands.moveIsland(Island.favoritesID, to: CGPoint(x: start.x + translation.width, y: start.y + translation.height))
    }

    private func letGo(_ fixture: IslandFixture) {
        fixture.islands.draggedIslandID = nil
        fixture.islands.endIslandMove(keeping: Island.favoritesID)
    }

    private func isClose(_ a: CGPoint, _ b: CGPoint) -> Bool {
        abs(a.x - b.x) < 0.01 && abs(a.y - b.y) < 0.01
    }

    @Test
    func `At first it is coupled a gap under the rail, and follows the rail`() throws {
        let fixture = try coupledFixture()
        #expect(fixture.islands.favoritesAreCoupled)
        #expect(try isClose(frame(fixture).origin, CGPoint(x: rail.minX, y: rail.maxY + FileIslandCoupling.gap)))
        #expect(try isClose(#require(fixture.islands.favoritesCoupledFrame).origin, frame(fixture).origin))

        let moved = rail.offsetBy(dx: -300, dy: 60)
        fixture.window.controlIsland.railFrame = moved
        fixture.window.controlIsland.railLayoutFrame = moved
        #expect(try isClose(frame(fixture).origin, CGPoint(x: moved.minX, y: moved.maxY + FileIslandCoupling.gap)))
    }

    @Test
    func `Shown with titles and back as icons, it stays coupled under the rail`() throws {
        let fixture = try coupledFixture()
        fixture.islands.setIconsOnly(false, for: Island.favoritesID)
        fixture.islands.setIconsOnly(true, for: Island.favoritesID)
        #expect(fixture.islands.favoritesAreCoupled)
        #expect(try #require(fixture.islands.island(Island.favoritesID)).placement.railPlacement == nil)
    }

    @Test
    func `Arranged automatically beside a titled island, it keeps its frame and its coupling`() throws {
        let fixture = try coupledFixture()
        _ = fixture.tab("Loose")
        fixture.islands.refresh()
        let titled = try #require(fixture.islands.islands.first { !$0.placement.iconsOnly })
        if !titled.placement.isPinned {
            fixture.islands.togglePin(titled.id)
        }
        #expect(fixture.islands.visibleIslands.contains { $0.id == titled.id })
        fixture.islands.arrangeAutomatically()
        let arranged = try frame(fixture)
        #expect(!arranged.isEmpty)
        #expect(fixture.islands.frame(of: titled).width > 0)
        fixture.islands.useFreePlacement(keepingArrangement: true)
        #expect(fixture.islands.favoritesAreCoupled)
        #expect(try frame(fixture) == arranged)
    }

    @Test
    func `Coupled, it resists a short pull, then pops free under the pointer`() throws {
        let fixture = try coupledFixture()
        let home = try frame(fixture).origin

        drag(fixture, from: home, by: CGSize(width: -20, height: 10))
        #expect(fixture.islands.favoritesAreCoupled, "a short pull leaves it coupled")
        #expect(abs(fixture.islands.favoritesPull.width + 20 * FileIslandCoupling.resistance) < 0.01)
        #expect(abs(fixture.islands.favoritesPull.height - 10 * FileIslandCoupling.resistance) < 0.01)
        #expect(try isClose(frame(fixture).origin, CGPoint(x: home.x - 20 * FileIslandCoupling.resistance, y: home.y + 10 * FileIslandCoupling.resistance)))

        letGo(fixture)
        #expect(fixture.islands.favoritesPull == .zero)
        #expect(fixture.islands.favoritesAreCoupled)
        #expect(try isClose(frame(fixture).origin, home), "let go, it springs back")

        drag(fixture, from: home, by: CGSize(width: -120, height: 90))
        #expect(!fixture.islands.favoritesAreCoupled, "past the break distance it is free")
        #expect(fixture.islands.favoritesPull == .zero)
        #expect(try isClose(frame(fixture).origin, CGPoint(x: home.x - 120, y: home.y + 90)))
        #expect(!fixture.islands.favoritesCoupleOnRelease)
    }

    @Test
    func `Dropped free it stays where it was put, islands that are away make room, and the place is kept`() throws {
        let fixture = try coupledFixture()
        _ = fixture.tab("Page")
        let tabs = try #require(fixture.islands.island(fixture.space.id))
        #expect(!fixture.islands.visibleIslands.contains { $0.id == tabs.id }, "the loose tabs' island is away")
        let hidden = fixture.islands.fullFrame(of: tabs)
        let spot = CGPoint(x: hidden.minX + 40, y: hidden.minY + 30)
        let home = try frame(fixture).origin

        drag(fixture, from: home, by: CGSize(width: spot.x - home.x, height: spot.y - home.y))
        letGo(fixture)
        #expect(!fixture.islands.favoritesAreCoupled)
        #expect(try isClose(frame(fixture).origin, spot), "no island on screen is in its way")

        // The rail moving does not take a free Favorites island along.
        let moved = rail.offsetBy(dx: 200, dy: 100)
        fixture.window.controlIsland.railFrame = moved
        fixture.window.controlIsland.railLayoutFrame = moved
        #expect(try isClose(frame(fixture).origin, spot))

        // The island that was away made room for it, so the two are apart when it shows.
        fixture.canvas.toggleFloatingTabs()
        let shown = try #require(fixture.islands.island(fixture.space.id))
        #expect(fixture.islands.visibleIslands.contains { $0.id == shown.id })
        #expect(try !frame(fixture).intersects(fixture.islands.fullFrame(of: shown)))
        #expect(try isClose(frame(fixture).origin, spot))
        fixture.canvas.toggleFloatingTabs()
        #expect(try isClose(frame(fixture).origin, spot))

        let next = try IslandFixture(defaults: fixture.defaults)
        next.window.controlIsland.railFrame = moved
        next.window.controlIsland.railLayoutFrame = moved
        try favorite(next.tab("Chat"), in: next)
        try favorite(next.tab("Maps"), in: next)
        #expect(!next.islands.favoritesAreCoupled)
        #expect(try isClose(next.islands.fullFrame(of: favorites(next)).origin, spot), "the next window finds it there")
    }

    @Test
    func `Dragged back to the seam under the rail it shows the coupling and couples on release`() throws {
        let fixture = try coupledFixture()
        let home = try frame(fixture).origin
        drag(fixture, from: home, by: CGSize(width: 300, height: 200))
        letGo(fixture)
        #expect(!fixture.islands.favoritesAreCoupled)
        let free = try frame(fixture).origin

        // Beside the rail it only stands there.
        drag(fixture, from: free, by: CGSize(width: rail.maxX + 20 - free.x, height: rail.minY - free.y))
        #expect(!fixture.islands.favoritesCoupleOnRelease)

        // Near the seam, a little off, it would couple.
        drag(fixture, from: free, by: CGSize(width: home.x - 6 - free.x, height: home.y + 14 - free.y))
        #expect(fixture.islands.favoritesCoupleOnRelease)
        #expect(try isClose(#require(fixture.islands.favoritesCoupledFrame).origin, home), "the preview is where it will settle")

        letGo(fixture)
        #expect(fixture.islands.favoritesAreCoupled)
        #expect(!fixture.islands.favoritesCoupleOnRelease)
        #expect(try isClose(frame(fixture).origin, home))

        let next = try IslandFixture(defaults: fixture.defaults)
        next.window.controlIsland.railFrame = rail
        next.window.controlIsland.railLayoutFrame = rail
        try favorite(next.tab("Chat"), in: next)
        #expect(next.islands.favoritesAreCoupled, "coupled again for the next window")
    }

    @Test
    func `The File Island rides under coupled favorites, and under the rail when they are dragged away`() throws {
        let fixture = try coupledFixture()
        let home = try frame(fixture)
        #expect(FileIslandCoupling.cars(under: rail, among: fixture.islands.iconRails) == [home])

        drag(fixture, from: home.origin, by: CGSize(width: 300, height: 200))
        letGo(fixture)
        #expect(FileIslandCoupling.cars(under: rail, among: fixture.islands.iconRails).isEmpty)

        let free = try frame(fixture).origin
        drag(fixture, from: free, by: CGSize(width: home.minX - free.x, height: home.minY - free.y))
        letGo(fixture)
        #expect(try FileIslandCoupling.cars(under: rail, among: fixture.islands.iconRails) == [frame(fixture)])
    }

    // MARK: - The grip

    @Test
    func `As the last car or alone it ends in a grip, a control row under its rows`() throws {
        let fixture = try coupledFixture()
        let island = try favorites(fixture)
        #expect(fixture.islands.showsFavoritesGrip)
        let rows = IslandGeometry(iconsOnly: true).contentHeight(rows: island.rows.count)
        #expect(fixture.islands.geometry(for: island).gripHeight == ControlIslandPlacement.rowHeight)
        #expect(try frame(fixture).height == rows + ControlIslandPlacement.rowHeight)

        // Free, away from the rail, it keeps it, whatever the File Island does.
        let home = try frame(fixture).origin
        drag(fixture, from: home, by: CGSize(width: 300, height: 200))
        letGo(fixture)
        fixture.window.fileIsland.ridesTrain = true
        #expect(fixture.islands.showsFavoritesGrip)

        // With titles it has a header to move it by, and no grip.
        fixture.islands.setIconsOnly(false, for: Island.favoritesID)
        #expect(!fixture.islands.showsFavoritesGrip)
        #expect(try fixture.islands.geometry(for: favorites(fixture)).gripHeight == 0)
    }

    @Test
    func `With the File Island coupled under it, it is in the middle of the train and has no grip`() throws {
        let fixture = try coupledFixture()
        let island = try favorites(fixture)
        let last = try frame(fixture)

        fixture.window.fileIsland.ridesTrain = true
        #expect(!fixture.islands.showsFavoritesGrip)
        let middle = try frame(fixture)
        #expect(isClose(middle.origin, last.origin), "its top stays under the rail")
        #expect(middle.height == IslandGeometry(iconsOnly: true).contentHeight(rows: island.rows.count))
        #expect(FileIslandCoupling.cars(under: rail, among: fixture.islands.iconRails) == [middle], "the File Island follows its shorter end")

        fixture.window.fileIsland.ridesTrain = false
        #expect(fixture.islands.showsFavoritesGrip, "the File Island gone, it is the last car again")
        #expect(try frame(fixture).height == last.height)
    }

    @Test
    func `The grip rests with the rail's glass and returns with the pointer near the island`() throws {
        let fixture = try coupledFixture()
        let controls = fixture.window.controlIsland
        controls.hitRegions = [rail]
        #expect(!fixture.islands.favoritesGripRests)

        _ = controls.tracksPointer(CGPoint(x: 1_300, y: 900))
        #expect(controls.isQuiet)
        #expect(fixture.islands.favoritesGripRests)

        fixture.islands.setHovered(Island.favoritesID, true)
        #expect(!fixture.islands.favoritesGripRests)
    }

    @Test
    func `There is no Favorites island while no favorite has a tab`() throws {
        let fixture = try IslandFixture()
        _ = fixture.tab("Mail")

        #expect(fixture.islands.island(Island.favoritesID) == nil)
    }

    @Test
    func `Another space shows the same rows in the same place`() async throws {
        let fixture = try IslandFixture()
        let mail = fixture.tab("Mail")
        try favorite(mail, in: fixture)
        fixture.islands.togglePin(Island.favoritesID)
        let here = try favorites(fixture)

        let other = fixture.env.makeSpace(name: "Other")
        await fixture.env.spaceManager.switchToSpace(other, for: fixture.window)
        fixture.islands.refresh()

        let there = try favorites(fixture)
        #expect(there.tabIDs == [mail.id])
        #expect(there.placement == here.placement)
        #expect(!there.placement.isPinned)
    }

    @Test
    func `Its place is kept for the next window`() throws {
        let first = try IslandFixture()
        try favorite(first.tab("Mail"), in: first)
        first.islands.setIconsOnly(false, for: Island.favoritesID)

        let second = try IslandFixture(defaults: first.defaults)
        try favorite(second.tab("Chat"), in: second)

        #expect(try !favorites(second).placement.iconsOnly)
    }

    @Test
    func `A step down from a favorite reaches the next favorite`() throws {
        let fixture = try IslandFixture()
        let mail = fixture.tab("Mail")
        let chat = fixture.tab("Chat")
        try favorite(mail, in: fixture)
        try favorite(chat, in: fixture)

        fixture.env.tabManager.setActiveTab(mail, in: fixture.window)
        fixture.islands.refresh()

        #expect(fixture.islands.currentTab?.id == mail.id)
        #expect(fixture.islands.destination(toward: .down)?.id == chat.id)
    }

    @Test
    func `A row put on the Favorites island becomes a favorite at that place`() throws {
        let fixture = try IslandFixture()
        let mail = fixture.tab("Mail")
        let chat = fixture.tab("Chat")
        let docs = fixture.tab("Docs")
        try favorite(mail, in: fixture)
        try favorite(chat, in: fixture)

        fixture.edit { fixture.islands.moveTab(docs.id, to: 1, in: Island.favoritesID) }

        #expect(docs.isFavorite)
        #expect(try favorites(fixture).tabIDs == [mail.id, docs.id, chat.id])
        #expect(fixture.env.bookmarksManager.liveFavorites.compactMap(\.tab?.id) == [mail.id, docs.id, chat.id])
    }

    @Test
    func `A favorite dragged within the island takes its new place`() throws {
        let fixture = try IslandFixture()
        let mail = fixture.tab("Mail")
        let chat = fixture.tab("Chat")
        let docs = fixture.tab("Docs")
        for tab in [mail, chat, docs] {
            try favorite(tab, in: fixture)
        }

        fixture.edit { fixture.islands.moveTab(docs.id, to: 0, in: Island.favoritesID) }

        #expect(try favorites(fixture).tabIDs == [docs.id, mail.id, chat.id])
    }

    @Test
    func `A favorite put on another island leaves the favorites for this space`() throws {
        let fixture = try IslandFixture()
        let mail = fixture.tab("Mail")
        let news = fixture.tab("News")
        try favorite(mail, in: fixture)

        fixture.edit { fixture.islands.moveTab(mail.id, toEndOf: fixture.space.id) }

        #expect(!mail.isFavorite)
        #expect(mail.space?.id == fixture.space.id)
        #expect(fixture.islands.island(Island.favoritesID) == nil)
        #expect(fixture.islands.island(holding: mail.id)?.tabIDs.contains(news.id) == true)
    }

    @Test
    func `A favorite joins no tab as a pane, and no tab joins it`() throws {
        let fixture = try IslandFixture()
        let mail = fixture.tab("Mail")
        let news = fixture.tab("News")
        try favorite(mail, in: fixture)

        #expect(!fixture.islands.canJoin(mail.id, with: news.id))
        #expect(!fixture.islands.canJoin(news.id, with: mail.id))
    }

    @Test
    func `Its rows are chosen one at a time`() throws {
        let fixture = try IslandFixture()
        let mail = fixture.tab("Mail")
        let chat = fixture.tab("Chat")
        try favorite(mail, in: fixture)
        try favorite(chat, in: fixture)

        fixture.islands.select(mail.id, extending: false, toggling: true)
        fixture.islands.select(chat.id, extending: true, toggling: false)

        #expect(fixture.islands.selectedTabIDs.isEmpty)
    }

    @Test
    func `A favorite's row menu has the favorite's verbs, with the way home once it has left`() throws {
        let fixture = try IslandFixture()
        let mail = fixture.tab("Mail")
        try favorite(mail, in: fixture)

        let atHome = try fixture.rowMenu(mail)
        #expect(atHome.contains("Remove from Favorites"))
        #expect(!atHome.contains("Go to Home"))
        for absent in ["Open as Card", "Archive Tab", "Move to Island ▸", "Remove from Island", "New Island with This Tab"] {
            #expect(!atHome.contains { $0.hasPrefix(absent) }, "\(absent) is no verb of a favorite")
        }

        mail.activePage.url = try #require(URL(string: "https://elsewhere.test/inbox"))
        let away = try fixture.rowMenu(mail)
        #expect(away.contains("Go to Home"))
        #expect(away.contains("Set Current Page as Home"))
    }
}
