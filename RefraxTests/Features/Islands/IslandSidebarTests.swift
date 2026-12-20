import CoreGraphics
import Foundation
import Testing
@testable import Refrax

@MainActor
struct IslandSidebarTests {
    /// The sidebar as the window lays it out: the full height at the leading edge, its
    /// islands' column under the address field.
    private let sidebar = CGRect(x: 0, y: 0, width: TabLayoutPreference.defaultWidth, height: 1_080)
    private let column = CGRect(x: 0, y: 120, width: TabLayoutPreference.defaultWidth, height: 800)

    private func sidebarFixture() throws -> IslandFixture {
        let fixture = try IslandFixture(layout: .sidebar)
        fixture.islands.updateSidebar(frame: sidebar, viewport: column)
        return fixture
    }

    // MARK: - Layout

    @Test
    func `The column stacks each island under its header and scrolls them together`() {
        let first = UUID()
        let second = UUID()
        let items = [
            IslandSidebarLayout.Item(id: first, headerReserve: 30, rowsHeight: 100),
            IslandSidebarLayout.Item(id: second, headerReserve: 30, rowsHeight: 50),
        ]
        let inset = IslandSidebarLayout.inset
        let gap = IslandSidebarLayout.islandGap
        let layout = IslandSidebarLayout(items: items, viewport: column, scroll: 0)
        #expect(layout.frames[first] == CGRect(x: 0, y: column.minY + inset + 30, width: column.width, height: 100))
        #expect(layout.frames[second] == CGRect(x: 0, y: column.minY + inset + 30 + 100 + gap + 30, width: column.width, height: 50))
        #expect(layout.contentHeight == inset + 30 + 100 + gap + 30 + 50 + inset)

        let scrolled = IslandSidebarLayout(items: items, viewport: column, scroll: 40)
        #expect(scrolled.frames[first]?.minY == column.minY + inset + 30 - 40)
        #expect(scrolled.contentHeight == layout.contentHeight)
    }

    // MARK: - Preference

    @Test
    func `The layout, width and hidden state come back on the next launch`() throws {
        let defaults = try #require(UserDefaults(suiteName: "TabLayoutPreferenceTests.\(UUID().uuidString)"))
        let preference = TabLayoutPreference(defaults: defaults)
        #expect(preference.layout == .islands)
        preference.setLayout(.sidebar)
        preference.setSidebarWidth(1_000)
        preference.setSidebarHidden(true)

        let relaunched = TabLayoutPreference(defaults: defaults)
        #expect(relaunched.layout == .sidebar)
        #expect(relaunched.sidebarWidth == TabLayoutPreference.widthRange.upperBound)
        #expect(relaunched.isSidebarHidden)
    }

    @Test
    func `A width mid-drag is kept only once the drag ends`() throws {
        let defaults = try #require(UserDefaults(suiteName: "TabLayoutPreferenceTests.\(UUID().uuidString)"))
        let preference = TabLayoutPreference(defaults: defaults)
        preference.setSidebarWidth(300, persisting: false)
        #expect(preference.sidebarWidth == 300)
        #expect(TabLayoutPreference(defaults: defaults).sidebarWidth == TabLayoutPreference.defaultWidth)
        preference.setSidebarWidth(300)
        #expect(TabLayoutPreference(defaults: defaults).sidebarWidth == 300)
    }

    // MARK: - Controller

    @Test
    func `The docked sidebar takes its width from the page and gives it back when put away`() throws {
        let fixture = try sidebarFixture()
        _ = fixture.tab("One")
        let islands = fixture.islands
        #expect(islands.showsSidebar)
        #expect(islands.navigationInset == TabLayoutPreference.defaultWidth)
        #expect(islands.hitFrames == [sidebar])
        #expect(islands.floatingIslands.isEmpty)

        islands.toggleSidebar()
        #expect(!islands.showsSidebar)
        #expect(islands.navigationInset == 0)
        #expect(islands.hitFrames.isEmpty)
        #expect(fixture.layoutPreference.isSidebarHidden)

        islands.toggleSidebar()
        #expect(islands.showsSidebar)
        #expect(islands.navigationInset == TabLayoutPreference.defaultWidth)
    }

    @Test
    func `Islands stand one under another in the column, each with its header`() throws {
        let fixture = try sidebarFixture()
        let group = try fixture.env.groupManager.createGroup(in: fixture.space, name: "Trip")
        let loose = fixture.tab("Loose")
        let grouped = fixture.tab("Grouped", group: group)
        let islands = fixture.islands
        let looseIsland = try #require(islands.island(holding: loose.id))
        let groupIsland = try #require(islands.island(holding: grouped.id))
        let shown = islands.visibleIslands
        #expect(shown.map(\.id).contains(looseIsland.id))
        #expect(shown.map(\.id).contains(groupIsland.id))

        for island in shown {
            let frame = islands.frame(of: island)
            #expect(frame.minX == column.minX)
            #expect(frame.width == column.width)
            #expect(islands.showsHeader(of: island.id))
            #expect(islands.fullFrame(of: island).minY == frame.minY - IslandGeometry.sidebarHeaderHeight)
        }
        let frames = shown.map { islands.fullFrame(of: $0) }
        for (index, frame) in frames.enumerated().dropFirst() {
            #expect(frame.minY >= frames[index - 1].maxY)
        }
    }

    @Test
    func `Rows scrolled out of the column have no frame and take no drops`() throws {
        let fixture = try sidebarFixture()
        let tabs = (0 ..< 40).map { fixture.tab("Tab \($0)") }
        let islands = fixture.islands
        let island = try #require(islands.island(holding: tabs[0].id))
        let top = try #require(island.tabIDs.first)
        let bottom = try #require(island.tabIDs.last)
        #expect(islands.windowRowFrame(of: top, in: island) != nil)
        #expect(islands.windowRowFrame(of: bottom, in: island) == nil)

        let frame = islands.frame(of: island)
        #expect(frame.maxY > column.maxY)
        #expect(islands.dropTarget(at: CGPoint(x: frame.midX, y: column.maxY + 20)) == nil)
        #expect(islands.dropTarget(at: CGPoint(x: frame.midX, y: frame.minY + 10)) != nil)

        islands.sidebarScroll = islands.sidebarLayout.contentHeight - column.height
        #expect(islands.windowRowFrame(of: bottom, in: island) != nil)
        #expect(islands.windowRowFrame(of: top, in: island) == nil)
    }

    @Test
    func `The sidebar shows every island with titles and keeps its floating placement for later`() throws {
        let fixture = try IslandFixture()
        let tab = fixture.tab("One")
        let islands = fixture.islands
        let id = try #require(islands.island(holding: tab.id)).id
        islands.togglePin(id)
        islands.setIconsOnly(true, for: id)
        let saved = try #require(islands.island(holding: tab.id)).placement
        #expect(saved.isPinned)
        #expect(saved.iconsOnly)

        fixture.layoutPreference.setLayout(.sidebar)
        islands.updateSidebar(frame: sidebar, viewport: column)
        islands.refresh()
        let docked = try #require(islands.island(holding: tab.id))
        #expect(!docked.placement.iconsOnly)
        #expect(islands.geometry(for: docked).width == column.width)
        islands.togglePin(id)
        islands.setIconsOnly(false, for: id)
        islands.moveIsland(id, to: CGPoint(x: 600, y: 600))

        fixture.layoutPreference.setLayout(.islands)
        islands.refresh()
        let floating = try #require(islands.island(holding: tab.id))
        #expect(floating.placement == saved)
    }

    @Test
    func `A popover opened from the sidebar keeps it over the page until the last one closes`() throws {
        let fixture = try sidebarFixture()
        _ = fixture.tab("One")
        let islands = fixture.islands
        islands.toggleSidebar()
        #expect(!islands.showsSidebar)

        islands.setSidebarPresentation("pageOptions", isPresented: true)
        islands.setSidebarPresentation("siteCookies", isPresented: true)
        #expect(islands.showsSidebar)
        #expect(!islands.sidebarIsDocked)
        #expect(islands.navigationInset == 0)

        islands.setSidebarPresentation("pageOptions", isPresented: false)
        #expect(islands.showsSidebar)
        islands.setSidebarPresentation("siteCookies", isPresented: false)
        #expect(!islands.showsSidebar)
    }

    @Test
    func `Putting the sidebar away ends a reveal latched open`() throws {
        let fixture = try sidebarFixture()
        _ = fixture.tab("One")
        fixture.canvas.toggleFloatingTabs()
        #expect(fixture.canvas.floatingVisibility.isLatched)
        fixture.islands.toggleSidebar()
        #expect(!fixture.canvas.floatingVisibility.isLatched)
        #expect(!fixture.islands.showsSidebar)
    }

    @Test
    func `A row let go on a header, a gap or the column's empty end joins an island`() throws {
        let fixture = try sidebarFixture()
        let group = try fixture.env.groupManager.createGroup(in: fixture.space, name: "Trip")
        _ = fixture.tab("Loose")
        _ = fixture.tab("Grouped", group: group)
        let islands = fixture.islands
        let shown = islands.visibleIslands.filter { !$0.rows.isEmpty }
        try #require(shown.count == 2)
        let upper = islands.fullFrame(of: shown[0])
        let lower = islands.fullFrame(of: shown[1])
        let x = column.midX

        let onHeader = try #require(islands.dropTarget(at: CGPoint(x: x, y: lower.minY + 4)))
        #expect(onHeader.island == shown[1].id)
        #expect(onHeader.row == 0)
        let inGap = try #require(islands.dropTarget(at: CGPoint(x: x, y: (upper.maxY + lower.minY) / 2)))
        #expect([shown[0].id, shown[1].id].contains(inGap.island))
        let atEnd = try #require(islands.dropTarget(at: CGPoint(x: x, y: lower.maxY + 40)))
        #expect(atEnd.island == shown[1].id)
        #expect(atEnd.row == shown[1].rows.count)
        #expect(islands.dropTarget(at: CGPoint(x: column.maxX + 40, y: lower.minY + 4)) == nil)
    }

    @Test
    func `Up and down run on through the sidebar's islands as one list`() {
        let first = IslandKeyboardNavigator.Column(id: UUID(), tabIDs: [UUID(), UUID()])
        let empty = IslandKeyboardNavigator.Column(id: UUID(), tabIDs: [])
        let last = IslandKeyboardNavigator.Column(id: UUID(), tabIDs: [UUID()])
        let columns = [first, empty, last]
        var navigator = IslandKeyboardNavigator(current: first.tabIDs[1], columns: columns)
        func press(_ key: IslandKey) -> IslandKeyboardNavigator.Effect {
            navigator.handle(key, columns: columns, neighbor: { _, _ in nil }, title: { _ in "" }, continuous: true)
        }
        #expect(press(.down) == .moved)
        #expect(navigator.cursor == last.tabIDs[0])
        #expect(press(.down) == .none)
        #expect(press(.up) == .moved)
        #expect(navigator.cursor == first.tabIDs[1])
    }

    @Test
    func `A step from an island's last row reaches the next island only in the sidebar`() throws {
        for layout in [TabLayout.islands, .sidebar] {
            let fixture = try IslandFixture(layout: layout)
            let group = try fixture.env.groupManager.createGroup(in: fixture.space, name: "Trip")
            _ = fixture.tab("Loose")
            _ = fixture.tab("Grouped", group: group)
            let islands = fixture.islands
            let filled = islands.islands.filter { !$0.tabIDs.isEmpty }
            try #require(filled.count == 2)
            let fromID = try #require(filled[0].tabIDs.last)
            let from = try #require(islands.tab(for: fromID))
            fixture.env.tabManager.setActiveTab(from, in: fixture.window)
            islands.refresh()
            let next = islands.destination(toward: .down)?.id
            #expect(next == (layout == .sidebar ? filled[1].tabIDs.first : nil))
        }
    }
}
