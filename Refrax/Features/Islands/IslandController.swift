import AppKit
import Observation
import SwiftUI

/// One island on the window: a tab group, the space's loose tabs, or the favorites, as a
/// column of rows in the tab list's order, with its place on the window. A group nested in
/// the island's group is a section of it, under a header that folds it.
struct Island: Identifiable, Equatable {
    /// What an island's rows are.
    enum Kind: Equatable {
        /// The space's tabs in no group.
        case looseTabs
        /// A tab group of the space.
        case group
        /// The favorites that have a tab, the same in every space.
        case favorites
    }

    /// The favorites island's identity, in every space and window.
    static let favoritesID = UUID(uuidString: "FA7041E5-0000-4000-8000-00000000F0F0")!
    static let favoritesTitle = "Favorites"

    let id: UUID
    var title: String
    var colorString: String?
    /// The group's icon: an SF Symbol name or an emoji.
    var iconName: String?
    var layout: IslandRowLayout
    var placement: IslandPlacement
    var kind: Kind

    /// Whether the island has a header above its rows. The favorites' icon rail has none: its
    /// options are on its rows' menus.
    var hasHeader: Bool {
        !(isFavorites && placement.iconsOnly)
    }

    /// The room the island's header takes above its rows.
    var headerReserve: CGFloat {
        hasHeader ? IslandGeometry.headerReserve : 0
    }

    /// The loose tabs' island: the space's tabs in no group.
    var isDefault: Bool {
        kind == .looseTabs
    }

    var isFavorites: Bool {
        kind == .favorites
    }

    /// The rows on the island: tabs and section headers.
    var rows: [IslandRow] {
        layout.rows
    }

    /// The tab rows shown, in order: what a step up or down moves through.
    var tabIDs: [UUID] {
        layout.tabIDs
    }

    /// Every tab of the island, its folded sections' included.
    var allTabIDs: [UUID] {
        layout.allTabIDs
    }

    var sections: [IslandSection] {
        layout.sections
    }
}

/// A dragged row drawn over the page at the pointer.
struct RowGhost: Equatable {
    let tabID: UUID
    var point: CGPoint
}

/// The island a dragged row makes when let go on empty space, drawn where it will land.
struct IslandGhost: Equatable {
    let tabID: UUID
    /// The island's full frame, header included, in the layer.
    var frame: CGRect
    /// The name the island will take.
    let title: String
    /// One row per tab: the row alone, or its selection.
    let rows: Int
    let iconsOnly: Bool
}

/// Where a dragged row would land: an island and the row it goes before, or the tab on that
/// island it joins as a second pane.
struct IslandDrop: Equatable {
    let island: UUID
    let row: Int
    var joins: UUID?
}

/// Where a row's drag stands against the browser window's edge.
enum RowDragExit {
    /// Within the window: a move between rows and islands.
    case inside
    /// Past the edge just now: these tabs go out as a system drag.
    case leaves([Tab])
    /// Already out, the system's drag until it ends.
    case handedOff
}

/// An edge pushed against: a second push the same way, soon enough, crosses to the island there.
struct ArmedCrossing: Equatable {
    let direction: TableDirection
    let at: Date
}

/// One window's islands: every island built from the space's groups in the tab list's order,
/// the placements kept for them, the moves between pages, and the islands' own edits.
///
/// Rebuilt from the space whenever it changes. Membership, order, and titles are the tab
/// list and the group relation; only island placements and the tabs taken out to float as
/// cards are stored (``IslandState``, on the space).
@MainActor
@Observable
final class IslandController {
    enum Layout {
        /// Full-window renders kept in memory: the current page, the one it came from, and
        /// the pages one step away in each direction, loaded ahead of a step.
        static let snapshotLimit = 8
        /// A render landed this recently stands for the next one asked for by a load's end.
        static let captureCoalescing: TimeInterval = 2
        /// How long after a push against an edge a second push crosses it.
        static let crossingWindow: TimeInterval = 1.5
        /// The least space between two islands once one is let go over another.
        static let islandGap: CGFloat = 8
        /// The pointer this close to an island, on the page, shows the island's header.
        static let headerReach: CGFloat = 24
        /// How long the header stays after the pointer leaves the island.
        static let controlsGrace: Duration = .milliseconds(350)
        /// Where the first island of a space goes, normalized to the window.
        static let firstIslandOrigin = CGPoint(x: 0.1, y: 0.1)
        /// How far a new island lands from the one it came from, in window widths.
        static let newIslandOffset: Double = 0.26
        /// Where under its top edge a card taken out of an island hangs from the pointer.
        static let cardGrab: CGFloat = 14
    }

    private nonisolated struct SyncKey: Equatable, Sendable {
        var spaceID: UUID?
        var tabListVersion: UInt64
        var activeTabID: UUID?
        /// The tabs a quick filter keeps, followed as the pages' sound and capture change.
        var filtered: Set<UUID>?
        /// The favorites island's rows, followed as favorites are added, removed, and reordered.
        var favorites: [UUID]
        /// The islands are docked in the sidebar, which shows each with its titles.
        var sidebar: Bool
    }

    // MARK: - State

    private(set) var islands: [Island] = []
    private(set) var state = IslandState()
    /// The edge the last push leaned on: the next push the same way crosses.
    private(set) var armedCrossing: ArmedCrossing?
    /// The row being dragged, and where it would land: an island, the page's side, or, on
    /// empty space, a new island of its own (a card instead while the card key is held).
    var draggedTabID: UUID?
    var drop: IslandDrop?
    /// Where on the page a dragged row would join the current tab, as a pane.
    var sideDrop: PanePlacement?
    /// The island the dragged row makes if let go here, on empty space.
    var islandGhost: IslandGhost?
    /// The dragged row leaves as a live card instead, while ⇧ is held.
    var dropsAsCard = false
    /// The island just made by a drop: it stays where it was put while the others clear it.
    @ObservationIgnored private var placingIslandID: UUID?
    /// Whether the one-time hint on starting an island has been put away, for good: once
    /// dismissed, or once any island was made.
    private(set) var startHintDismissed: Bool
    @ObservationIgnored private let defaults: UserDefaults
    static let startHintKey = "islands.startHintDismissed"
    static let favoritesPlacementKey = "islands.favoritesPlacement"
    /// The row the keyboard has chosen while the islands have the keyboard.
    private(set) var keyboardCursorID: UUID?
    @ObservationIgnored private var keyboard: IslandKeyboardNavigator?
    /// The page took the keyboard back while the islands stay latched: the arrows are the
    /// page's until the islands are latched anew or browsing is asked for.
    @ObservationIgnored private var pageHasKeyboard = false
    /// Browsing latched the islands itself: they go again when it ends.
    @ObservationIgnored private var latchedForBrowsing = false
    @ObservationIgnored private var dragReveal = IslandDragReveal()
    /// The quick filter on the islands: only the tabs it matches keep their rows.
    private(set) var filter: IslandFilter?
    /// Rows chosen with ⇧ or ⌘, on one island, for actions on several tabs at once.
    private(set) var selectedTabIDs: Set<UUID> = []
    /// The row the pointer has rested on, whose page shows as a preview beside its island.
    var previewedTabID: UUID?
    /// How far each island's rows are scrolled, so a drop lands on the row under the pointer.
    @ObservationIgnored var scrollOffsets: [UUID: CGFloat] = [:]

    /// A point in an island's frame, moved into its rows' unscrolled coordinates.
    func rowPoint(_ local: CGPoint, in island: Island) -> CGPoint {
        CGPoint(x: local.x, y: local.y + rowScroll(of: island))
    }

    /// How far `island`'s own rows are scrolled. Docked in the sidebar an island shows all its
    /// rows and the sidebar's column scrolls instead.
    func rowScroll(of island: Island) -> CGFloat {
        usesSidebar ? 0 : scrollOffsets[island.id] ?? 0
    }
    /// The island being moved, drawn over the others.
    var draggedIslandID: UUID?
    /// How far the Favorites island, coupled under the control rail, gives to a pull before it
    /// pops free.
    private(set) var favoritesPull = CGSize.zero
    /// The dragged Favorites island would couple under the rail if let go now.
    private(set) var favoritesCoupleOnRelease = false
    /// Where each direction label sits while the key is held, in the window's content.
    @ObservationIgnored var directionLabelFrames: [TableDirection: CGRect] = [:]
    /// The island under the pointer, or the one the pointer just left; its header shows.
    private(set) var hoveredIslandID: UUID?
    /// The island the pointer is near on the page, within ``Layout/headerReach``; its header shows.
    private(set) var nearIslandID: UUID?
    /// The island whose header is in use (a rename, its menu), so it stays while the pointer is away.
    private(set) var heldControlsIslandID: UUID?
    /// The row being dragged, at the pointer, for the layer to draw.
    var rowGhost: RowGhost?
    @ObservationIgnored private var joinDwell = IslandJoinDwell()
    /// The row whose drag left the window as a system drag.
    @ObservationIgnored private var handoff = RowDragHandoff()
    /// The system drag's source, kept while the drag lasts.
    @ObservationIgnored var dragOutSource: AnyObject?
    @ObservationIgnored private var joinTask: Task<Void, Never>?
    /// A new island's name, open for editing in its controls as soon as they show.
    var renameRequest: UUID?
    @ObservationIgnored private var hoverClearTask: Task<Void, Never>?
    /// The island that just appeared, for its unfold.
    private(set) var emergingIslandID: UUID?
    /// The area the islands are placed in, in the layer's coordinates.
    private(set) var area: CGRect = .zero
    /// The whole layer, where cards are placed.
    private(set) var bounds: CGRect = .zero
    /// The page's area, for the moves that need it.
    @ObservationIgnored private(set) var viewportFrame: CGRect = .zero
    /// The sidebar's whole frame and its scrolling column's, in the layer, while it is on screen.
    private(set) var sidebarFrame: CGRect = .zero
    private(set) var sidebarViewport: CGRect = .zero
    /// How far the sidebar's column is scrolled, so a drop lands on the row under the pointer.
    @ObservationIgnored var sidebarScroll: CGFloat = 0
    /// The sidebar view on screen now: the one whose leaving clears the frames above, so a
    /// sidebar leaving after a new one appeared leaves the new one's frames.
    @ObservationIgnored var sidebarOwner: UUID?
    /// The sidebar's popovers and sheets open now, by name; the sidebar stays while any is
    /// open, so one opened over the page outlives the reveal key's release.
    private(set) var sidebarPresentations: Set<String> = []
    /// The last current tab of each island, where a crossing lands.
    @ObservationIgnored private var lastTab: [UUID: UUID] = [:]
    @ObservationIgnored private var captures: [UUID: NSImage] = [:]
    @ObservationIgnored private var capturedAt: [UUID: Date] = [:]
    /// Counts stored renders, so a view showing one is told when a newer one arrives.
    private var captureVersion = 0
    @ObservationIgnored private var captureOrder: [UUID] = []
    @ObservationIgnored private var capturing: Set<UUID> = []
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var spaceID: UUID?
    @ObservationIgnored private var activatedHere: UUID?

    @ObservationIgnored unowned let windowState: WindowState
    @ObservationIgnored private unowned let tabManager: TabManager
    @ObservationIgnored private unowned let groupManager: TabGroupManager
    @ObservationIgnored unowned let canvas: TabCanvasManager
    @ObservationIgnored private unowned let pagePool: WebPagePool
    /// Islands over the page or the sidebar, shared by every window on this Mac.
    @ObservationIgnored let layoutPreference: TabLayoutPreference

    init(
        windowState: WindowState, tabManager: TabManager, groupManager: TabGroupManager, canvas: TabCanvasManager, pagePool: WebPagePool,
        defaults: UserDefaults = .standard, layoutPreference: TabLayoutPreference? = nil,
    ) {
        self.windowState = windowState
        self.tabManager = tabManager
        self.groupManager = groupManager
        self.canvas = canvas
        self.pagePool = pagePool
        self.defaults = defaults
        self.layoutPreference = layoutPreference ?? TabLayoutPreference(defaults: nil)
        self.startHintDismissed = defaults.bool(forKey: Self.startHintKey)
    }

    // MARK: - Lifecycle

    func start() {
        rebuild()
        canvas.islandDrop = { [weak self] tab, point in self?.attach(tab, at: point) ?? false }
        // Browsing lasts as long as the latch: its choice and preview go with it.
        canvas.latchEnded = { [weak self] in
            self?.endKeyboardBrowsing()
            self?.pageHasKeyboard = false
            self?.latchedForBrowsing = false
        }
        let windowState = windowState
        let tabManager = tabManager
        let changes = Observations { [weak self] in
            SyncKey(
                spaceID: windowState.activeSpaceID, tabListVersion: tabManager.state.tabListVersion, activeTabID: windowState.activeTabID,
                filtered: self?.filteredTabIDs(), favorites: self?.favoriteTabs.map(\.id) ?? [],
                sidebar: self?.usesSidebar ?? false,
            )
        }
        tasks.append(Task(name: "Follow the space's islands") { [weak self] in
            for await key in changes {
                self?.sync(key)
            }
        })
    }

    /// Rebuilds the islands from the space now, ahead of the observation that follows changes.
    func refresh() {
        rebuild()
    }

    /// Reloads placements restored by a browser undo operation.
    func reloadState() {
        state = loadedState(of: windowState.activeSpace)
        rebuild()
    }

    func stop() {
        cancelRowDrag()
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        canvas.islandDrop = nil
        canvas.latchEnded = nil
    }

    private func sync(_ key: SyncKey) {
        // A tab shown as the window's page is a row again, not a card.
        if let tabID = key.activeTabID, state.detached.contains(tabID) {
            state.detached.remove(tabID)
            persist()
        }
        rebuild()
        if let tabID = key.activeTabID, let island = island(holding: tabID) {
            lastTab[island.id] = tabID
        }
    }

    // MARK: - Reading

    var currentTab: Tab? {
        windowState.activeTab.flatMap { holds($0) ? $0 : nil }
    }

    var navigationTabID: UUID? {
        currentTab?.id
    }

    func holds(_ tab: Tab) -> Bool {
        island(holding: tab.id) != nil
    }

    func tab(for id: UUID) -> Tab? {
        tabManager.state.tab(for: id)
    }

    func island(holding tabID: UUID) -> Island? {
        islands.first { $0.allTabIDs.contains(tabID) }
    }

    /// The tabs taken out of their islands, floating as live cards.
    var detachedTabs: [Tab] {
        guard !windowState.isSpaceLocked, !windowState.showsCenteredLens, !windowState.isDetailTrayVisible else { return [] }
        return state.detached.compactMap(tab(for:)).filter { canvas.storedFloatingPlacement(for: $0)?.isDocked != true }
    }

    func island(_ id: UUID) -> Island? {
        islands.first { $0.id == id }
    }

    /// Whether the islands show now: held or latched by the reveal, or pinned.
    var isRevealed: Bool {
        canvas.floatingVisibility.isRevealed
    }

    /// The islands on screen now.
    var visibleIslands: [Island] {
        if usesSidebar {
            return showsSidebar ? islands : []
        }
        guard !windowState.isSpaceLocked, !windowState.showsCenteredLens, !windowState.isDetailTrayVisible else { return [] }
        return islands.filter { isRevealed || $0.placement.isPinned || $0.id == emergingIslandID || $0.id == heldControlsIslandID }
    }

    func geometry(for island: Island) -> IslandGeometry {
        geometry(for: island, grip: island.isFavorites && showsFavoritesGrip)
    }

    private func geometry(for island: Island, grip: Bool) -> IslandGeometry {
        if usesSidebar {
            return IslandGeometry(iconsOnly: false, gapRows: island.layout.pinnedGapRows, columnWidth: sidebarViewport.width)
        }
        return IslandGeometry(
            iconsOnly: island.placement.iconsOnly, gapRows: island.layout.pinnedGapRows,
            gripHeight: grip ? ControlIslandPlacement.rowHeight : 0,
        )
    }

    /// The loose tabs' island the one-time hint stands beside: while the space has no island
    /// but that one, with tabs enough to pull one out, it shows, and no row is on its way.
    var startHintIsland: Island? {
        guard !usesSidebar, !startHintDismissed, filter == nil, draggedTabID == nil, !islands.contains(where: { $0.kind == .group }),
              let island = visibleIslands.first(where: \.isDefault), island.tabIDs.count >= 2 else { return nil }
        return island
    }

    /// Puts the hint away for good.
    func dismissStartHint() {
        guard !startHintDismissed else { return }
        startHintDismissed = true
        defaults.set(true, forKey: Self.startHintKey)
    }

    /// Row `tabID`'s frame in the window's content, after `island`'s scroll; nil while the row
    /// is scrolled out of the island or the island shows icons only.
    func windowRowFrame(of tabID: UUID, in island: Island) -> (x: Double, y: Double, width: Double, height: Double)? {
        guard !island.placement.iconsOnly, let index = island.rows.firstIndex(of: .tab(tabID)) else { return nil }
        let frame = frame(of: island)
        let row = geometry(for: island).rowFrame(index)
            .offsetBy(dx: frame.minX, dy: frame.minY - rowScroll(of: island))
        let center = CGPoint(x: row.midX, y: row.midY)
        guard frame.contains(center), !usesSidebar || sidebarViewport.contains(center) else { return nil }
        return (row.minX, row.minY, row.width, row.height)
    }

    /// An island's frame in the layer: its corner where it was put, as a share of the area, held
    /// inside the area. The corner stays put as the island grows or shrinks.
    func frame(of island: Island) -> CGRect {
        if island.placement.iconsOnly, let rail = iconRailFrames[island.id] {
            let reserve = island.headerReserve
            return CGRect(x: rail.minX, y: rail.minY + reserve, width: rail.width, height: rail.height - reserve)
        }
        return titleFrame(of: island)
    }

    private func titleFrame(of island: Island) -> CGRect {
        if usesSidebar {
            return sidebarLayout.frames[island.id] ?? CGRect(x: sidebarViewport.minX, y: sidebarViewport.maxY, width: sidebarViewport.width, height: 0)
        }
        if let frame = automaticArrangement?.frames[island.id] {
            return CGRect(origin: frame.origin, size: CGSize(width: geometry(for: island).width, height: frame.height))
        }
        let size = geometry(for: island).size(rows: island.rows.count, in: area.size)
        let top = area.minY + IslandGeometry.headerReserve
        let origin = CGPoint(
            x: min(max(area.minX, area.minX + island.placement.x * area.width), max(area.minX, area.maxX - size.width)),
            y: min(max(top, area.minY + island.placement.y * area.height), max(top, area.maxY - size.height)),
        )
        return CGRect(origin: origin, size: size)
    }

    /// The header and tab-list bounds in browser coordinates.
    func fullFrame(of island: Island) -> CGRect {
        let frame = frame(of: island)
        if usesSidebar {
            let reserve = IslandGeometry.sidebarHeaderHeight
            return CGRect(x: frame.minX, y: frame.minY - reserve, width: frame.width, height: frame.height + reserve)
        }
        let reserve = island.headerReserve
        let width = island.placement.iconsOnly ? frame.width : max(frame.width, IslandGeometry.titleWidth)
        let x = min(frame.minX, max(area.minX, area.maxX - width))
        return CGRect(x: x, y: frame.minY - reserve, width: width, height: frame.height + reserve)
    }

    private var iconRailFrames: [UUID: CGRect] {
        iconRailFrames(favoritesGrip: showsFavoritesGrip)
    }

    /// The icon rails' frames, with the Favorites island at the height it has with or without
    /// its grip.
    private func iconRailFrames(favoritesGrip: Bool) -> [UUID: CGRect] {
        guard !bounds.isEmpty else { return [:] }
        // An icon rail keeps clear of what is on screen, so it stays where it was put while the
        // islands of titles are away.
        let shown = Set(visibleIslands.map(\.id))
        var occupied = obstacles + islands.filter { !$0.placement.iconsOnly && shown.contains($0.id) }.map { island in
            let frame = titleFrame(of: island)
            return CGRect(x: frame.minX, y: frame.minY - IslandGeometry.headerReserve, width: frame.width, height: frame.height + IslandGeometry.headerReserve)
        }
        var frames: [UUID: CGRect] = [:]
        for island in islands where island.placement.iconsOnly {
            let geometry = geometry(for: island, grip: island.isFavorites && favoritesGrip)
            let height = geometry.size(rows: island.rows.count, in: bounds.size).height + island.headerReserve
            let placement = island.placement.railPlacement ?? defaultRailPlacement(height: height)
            var frame = draggedIslandID == island.id ? placement.railFrame(in: bounds, height: height)
                : IconRailLayout.frame(placement: placement, height: height, in: bounds, obstacles: occupied)
            if island.isFavorites, island.placement.railPlacement == nil {
                frame = frame.offsetBy(dx: favoritesPull.width, dy: favoritesPull.height)
            }
            frames[island.id] = frame
            occupied.append(frame)
        }
        return frames
    }

    /// The icon rails on screen, the Favorites island's among them: one standing under the
    /// control rail is a car the File Island couples under (``FileIslandCoupling/cars(under:among:)``).
    var iconRails: [CGRect] {
        visibleIslands.filter(\.placement.iconsOnly).map(fullFrame(of:))
    }

    // MARK: - The Favorites Island Under the Rail

    /// The Favorites island is coupled under the control rail: an icon rail with no place of
    /// its own, it stands a gap under the rail's resting place and follows it. Dragged away
    /// past a little resistance it keeps the place it is dropped at; dropped at the seam under
    /// the rail it couples again. Both are kept for every space and window.
    var favoritesAreCoupled: Bool {
        island(Island.favoritesID).map { $0.placement.iconsOnly && $0.placement.railPlacement == nil } ?? false
    }

    /// Where the Favorites island stands coupled under the rail, for the preview of a drag
    /// that would couple it; nil while there is no rail or no icon rail of favorites.
    var favoritesCoupledFrame: CGRect? {
        guard let island = island(Island.favoritesID), island.placement.iconsOnly, !windowState.controlIsland.railLayoutFrame.isEmpty else { return nil }
        let height = geometry(for: island).size(rows: island.rows.count, in: bounds.size).height
        return defaultRailPlacement(height: height).railFrame(in: bounds, height: height)
    }

    /// The Favorites icon rail ends in the grip the control rail and the File Island end in,
    /// while it is the last car of a train or stands alone. With a car under it, the File
    /// Island or another icon rail, it is in the middle of the train and has none.
    var showsFavoritesGrip: Bool {
        guard let island = island(Island.favoritesID), island.placement.iconsOnly else { return false }
        // Read at the height it has with the grip, so the answer does not turn on itself.
        let frames = iconRailFrames(favoritesGrip: true)
        guard let own = frames[island.id] else { return true }
        let shown = visibleIslands.filter(\.placement.iconsOnly).compactMap { frames[$0.id] }
        let cars = FileIslandCoupling.cars(under: windowState.controlIsland.railLayoutFrame, among: shown)
        guard let place = cars.firstIndex(of: own) else { return true }
        return place == cars.count - 1 && !windowState.fileIsland.ridesTrain
    }

    /// The grip fades with the control rail's glass at rest, and returns with the pointer near
    /// the rail or the island.
    var favoritesGripRests: Bool {
        let controls = windowState.controlIsland
        return controls.configuration.restsWhenIdle && controls.isQuiet && !showsHeader(of: Island.favoritesID)
    }

    // MARK: - Hiding at the Edge

    /// The Favorites island's frame while it is the first car under the control rail, where it
    /// can hide and return with the rail; nil while it stands elsewhere or shows titles.
    var favoritesCar: CGRect? {
        guard let island = visibleIslands.first(where: \.isFavorites), island.placement.iconsOnly else { return nil }
        let frame = fullFrame(of: island)
        return FileIslandCoupling.cars(under: windowState.controlIsland.railLayoutFrame, among: iconRails).first == frame ? frame : nil
    }

    /// The Favorites island leaves and returns with the rail: Hide at the Edge is on for both,
    /// and the favorites stand right under the rail.
    var favoritesHideWithRail: Bool {
        let controls = windowState.controlIsland
        return controls.configuration.favoritesHideAtEdge && controls.hiddenEdge != nil && favoritesCar != nil
    }

    /// The Favorites island is away past the window's edge with the rail. The reveal brings it
    /// back with the other islands, and so does a row or an island on its way.
    var favoritesAreAway: Bool {
        windowState.controlIsland.isHiddenAtEdge && !isRevealed && draggedTabID == nil && draggedIslandID == nil && favoritesHideWithRail
    }

    func setFavoritesHideAtEdge(_ hides: Bool) {
        windowState.controlIsland.configuration.setFavoritesHideAtEdge(hides)
    }

    /// Puts the Favorites island back where it first stood: under the control rail.
    func resetFavoritesPosition() {
        guard !usesSidebar, let index = islands.firstIndex(where: \.isFavorites) else { return }
        islands[index].placement.x = 0
        islands[index].placement.y = 0
        islands[index].placement.railPlacement = nil
        state.islands[Island.favoritesID] = islands[index].placement
        resolveOverlaps()
        persist()
    }

    /// Under the control rail's resting place, whether the rail is on screen or hidden past
    /// the window's edge: an icon rail put there stays there as the rail comes and goes.
    private func defaultRailPlacement(height: CGFloat) -> ControlIslandPlacement {
        let controls = windowState.controlIsland
        let rail = controls.railFrame.isEmpty ? controls.railLayoutFrame : controls.railFrame
        var placement = ControlIslandPlacement()
        if !rail.isEmpty {
            placement.move(to: CGPoint(x: rail.minX, y: rail.maxY + Layout.islandGap), in: bounds, height: height)
        }
        return placement
    }

    private var automaticArrangement: IslandArrangement? {
        guard state.automaticallyArranged else { return nil }
        let rail = windowState.controlIsland.railFrame
        let x = rail.isEmpty || rail.midX > bounds.midX ? area.minX : max(area.minX, rail.maxX + Layout.islandGap)
        let y = max(area.minY, rail.minY + ControlIslandPlacement.pageBranchHeight + Layout.islandGap)
        let lane = CGRect(x: x, y: y, width: max(0, area.maxX - x), height: max(0, area.maxY - y))
        // Without the Favorites grip: it is read from the frames this arrangement places.
        let items = islands.map { island in
            let size = geometry(for: island, grip: false).size(rows: island.rows.count, in: area.size)
            return IslandArrangement.Item(id: island.id, size: size)
        }
        return IslandArrangement(items: items, area: lane)
    }

    /// The page's leading inset beside the islands arranged at its side. A held reveal lays
    /// its islands over the page, so only the islands that show without it count while it
    /// lasts and the page keeps its layout.
    var navigationInset: CGFloat {
        if usesSidebar {
            return sidebarIsDocked && !windowState.isSpaceLocked ? layoutPreference.sidebarWidth : 0
        }
        let besidePage = canvas.isMomentaryNavigation
            ? visibleIslands.contains { $0.placement.isPinned || $0.id == emergingIslandID || $0.id == heldControlsIslandID }
            : !visibleIslands.isEmpty
        guard besidePage else { return 0 }
        return automaticArrangement?.pageInset ?? 0
    }

    var pageArea: CGRect {
        viewportFrame.isEmpty ? bounds : viewportFrame
    }

    func arrangeAutomatically() {
        state.automaticallyArranged = true
        persist()
    }

    func useFreePlacement(keepingArrangement: Bool = false) {
        let frames = keepingArrangement ? automaticArrangement?.frames ?? [:] : [:]
        state.automaticallyArranged = false
        // Icon rails stand where their own placement puts them, never in the arrangement.
        for island in islands where !island.placement.iconsOnly {
            guard let frame = frames[island.id] else { continue }
            moveIsland(island.id, to: frame.origin)
        }
        persist()
    }

    // MARK: - An Island's Header

    /// An island's pill shows while the pointer is on the island or near it, while its
    /// controls are in use, and while it is moved; latched or pinned, it rests out of sight.
    func showsHeader(of islandID: UUID) -> Bool {
        usesSidebar || hoveredIslandID == islandID || nearIslandID == islandID || heldControlsIslandID == islandID || draggedIslandID == islandID
    }

    /// Where the islands layer takes clicks and drops: every island on screen, its pill's room
    /// included, and the filter's word. Everywhere else they reach the page.
    var hitFrames: [CGRect] {
        if usesSidebar {
            return showsSidebar && !sidebarFrame.isEmpty ? [sidebarFrame] : []
        }
        // Favorites away with the rail take no clicks.
        let away = favoritesAreAway
        return visibleIslands.filter { !($0.isFavorites && away) }.map(fullFrame(of:)) + [filterBadgeFrame].compactMap(\.self)
    }

    /// The pointer moved over the page: the island it is near shows its header.
    func pointerMoved(_ point: CGPoint) {
        let near = visibleIslands.first { fullFrame(of: $0).insetBy(dx: -Layout.headerReach, dy: -Layout.headerReach).contains(point) }?.id
        if nearIslandID != near {
            nearIslandID = near
        }
    }

    /// The pointer left the window: no island is near it, so a rail at the window's edge
    /// puts its header away.
    func pointerLeft() {
        if nearIslandID != nil {
            nearIslandID = nil
        }
    }

    /// The pointer entered or left an island. Leaving keeps the header for a grace.
    func setHovered(_ islandID: UUID, _ hovered: Bool) {
        hoverClearTask?.cancel()
        hoverClearTask = nil
        if hovered {
            hoveredIslandID = islandID
            return
        }
        hoverClearTask = Task(name: "Let an island's controls go") { [weak self] in
            try? await Task.sleep(for: Layout.controlsGrace)
            guard let self, !Task.isCancelled, hoveredIslandID == islandID else { return }
            hoveredIslandID = nil
        }
    }

    /// Keeps an island's header while it is in use, whatever the pointer does.
    func holdControls(_ islandID: UUID, _ held: Bool) {
        if held {
            heldControlsIslandID = islandID
        } else if heldControlsIslandID == islandID {
            heldControlsIslandID = nil
        }
    }

    /// Where a row dragged to `point` would join the current tab as a pane: beside the pane
    /// under the point, or, in layout mode, in the empty cell there (``PaneDrop``).
    func sideZone(at point: CGPoint, dragging tabID: UUID) -> PanePlacement? {
        guard let current = currentTab, canJoin(tabID, with: current.id) else { return nil }
        return Self.panePlacement(at: point, joining: current, editing: windowState.paneEditor.session, page: pageArea)
    }

    /// A group's color; the loose tabs' island is gray, so it reads as the one without a group.
    func color(of island: Island) -> Color {
        island.colorString.map(Color.resolveStoredColor) ?? .secondary
    }

    /// Opens the Command Lens; a page it opens goes to the end of `islandID`. The lens opens
    /// on its own, since an anchored lens edits the current page's address instead.
    func addTab(to islandID: UUID) {
        guard let island = island(islandID), !island.isFavorites else { return }
        windowState.newTabIsland = WindowState.NewTabIsland(groupID: island.isDefault ? nil : island.id)
        windowState.openCommandLens()
    }

    /// The tab a step in `direction` reaches from the current row: the row above or below
    /// it, and in the sidebar's one list, past the island's ends into the next island. Left
    /// and right lead only to other islands.
    func destination(toward direction: TableDirection) -> Tab? {
        guard let current = currentTab, let island = island(holding: current.id),
              let index = island.tabIDs.firstIndex(of: current.id) else { return nil }
        let step = switch direction {
        case .up: -1
        case .down: 1
        case .left, .right: 0
        }
        guard step != 0 else { return nil }
        if island.tabIDs.indices.contains(index + step) {
            return tab(for: island.tabIDs[index + step])
        }
        guard usesSidebar else { return nil }
        // Every island counts, the sidebar shown or put away.
        let columns = islands.map { IslandKeyboardNavigator.Column(id: $0.id, tabIDs: $0.tabIDs) }
        return IslandKeyboardNavigator.row(beyond: island.id, by: step, in: columns).flatMap(tab(for:))
    }

    /// The island in `direction` from the current one, by their places on the window.
    func island(toward direction: TableDirection) -> Island? {
        guard let current = currentTab, let here = island(holding: current.id) else { return nil }
        return island(toward: direction, from: here)
    }

    /// The island in `direction` from `here`, by their places on the window.
    func island(toward direction: TableDirection, from here: Island) -> Island? {
        let origin = frame(of: here)
        let candidates = islands.filter { $0.id != here.id }.compactMap { island -> (Island, CGFloat)? in
            let frame = frame(of: island)
            let dx = frame.midX - origin.midX
            let dy = frame.midY - origin.midY
            let along: CGFloat = switch direction {
            case .left: -dx
            case .right: dx
            case .up: -dy
            case .down: dy
            }
            let across: CGFloat = switch direction {
            case .left, .right: abs(dy)
            case .up, .down: abs(dx)
            }
            guard along > 0, along >= across * 0.5 else { return nil }
            return (island, along + across)
        }
        return candidates.min { $0.1 < $1.1 }?.0
    }

    // MARK: - Building

    private func rebuild() {
        guard let space = windowState.activeSpace else {
            islands = []
            state = IslandState()
            spaceID = nil
            return
        }
        if spaceID != space.id {
            spaceID = space.id
            state = loadedState(of: space)
            lastTab = [:]
            filter = nil
        }
        repairPanes(in: space)
        tabManager.settlePinnedTabs(in: space)
        // Docked pages and tabs floating as cards are not rows; a quick filter keeps only the
        // tabs it matches. Favorites are the rows of their own island.
        let filtered = filteredTabIDs()
        func isRow(_ tab: Tab) -> Bool {
            !state.detached.contains(tab.id) && canvas.storedFloatingPlacement(for: tab)?.isDocked != true && filtered?.contains(tab.id) != false
        }
        let onIslands = space.mainTabs.filter { !$0.isFavorite && isRow($0) }
        let pinned = Set(onIslands.filter(\.isPinned).map(\.id))
        let current = windowState.activeTabID
        func members(of groupID: UUID) -> [UUID] {
            onIslands.filter { $0.group?.id == groupID }.map(\.id)
        }
        let loose = state.looseTabsAppearance
        var sources: [(id: UUID, title: String, color: String?, icon: String?, layout: IslandRowLayout, kind: Island.Kind)] = [
            (
                Island.favoritesID, Island.favoritesTitle, nil, "star.fill",
                IslandRowLayout(ownTabIDs: favoriteTabs.filter(isRow).map(\.id)), .favorites,
            ),
            (
                space.id, loose.name, loose.colorString.isEmpty ? nil : loose.colorString, loose.iconName,
                IslandRowLayout(ownTabIDs: onIslands.filter { $0.group == nil }.map(\.id), pinned: pinned), .looseTabs,
            ),
        ]
        let groups = space.groups.filter { !$0.isArchive }.sorted { $0.position < $1.position }
        let groupIDs = Set(groups.map(\.id))
        // A group nested in another is a section of its parent's island; one whose parent is
        // gone is an island of its own.
        for group in groups where group.parentGroupID.map({ !groupIDs.contains($0) }) ?? true {
            let sections = groups.filter { $0.parentGroupID == group.id }.compactMap { child -> IslandSection? in
                let tabs = members(of: child.id)
                guard !tabs.isEmpty else { return nil }
                return IslandSection(
                    id: child.id, title: child.name, colorString: child.colorString, iconName: child.iconName, tabIDs: tabs,
                    isCollapsed: child.isCollapsed,
                )
            }
            let layout = IslandRowLayout(ownTabIDs: members(of: group.id), sections: sections, currentTabID: current, pinned: pinned)
            sources.append((group.id, group.name, group.colorString, group.iconName, layout, .group))
        }
        var changed = false
        var built: [Island] = []
        var nextOrigin = firstIslandOrigin
        // The loose tabs' island folds away while every tab is in a group, and the favorites'
        // while there is no favorite with a tab.
        for source in sources where !source.layout.allTabIDs.isEmpty {
            if state.islands[source.id] == nil {
                state.islands[source.id] = IslandPlacement(x: nextOrigin.x, y: nextOrigin.y)
                changed = true
            }
            var placement = state.islands[source.id]!
            if source.kind != .favorites {
                nextOrigin.x = min(0.9, placement.x + Layout.newIslandOffset)
            }
            // Docked in the sidebar every island shows its titles; the placement kept for the
            // islands over the page is left as it is.
            if usesSidebar {
                placement.iconsOnly = false
            }
            built.append(Island(
                id: source.id, title: source.title, colorString: source.color, iconName: source.icon, layout: source.layout,
                placement: placement, kind: source.kind,
            ))
        }
        let before = state
        // An island that is empty for a while keeps its place; only a group that is gone loses it.
        state.prune(tabs: space.mainTabs.map(\.id), islands: space.groups.map(\.id) + [space.id, Island.favoritesID])
        if changed || state != before {
            persist()
        }
        if built != islands {
            islands = built
            resolveOverlaps()
        }
        if var keyboard {
            keyboard.sync(keyboardColumns)
            self.keyboard = keyboard
            update(\.keyboardCursorID, to: keyboard.cursor)
        }
        // An island exists: the hint has nothing left to teach.
        if !startHintDismissed, built.contains(where: { $0.kind == .group }) {
            dismissStartHint()
        }
    }

    /// The favorites with a tab, in the favorites' order: the favorites island's rows.
    private var favoriteTabs: [Tab] {
        tabManager.bookmarksManager?.liveFavorites.compactMap(\.tab) ?? []
    }

    /// The favorites island's place and shape, the same in every space: where it was last
    /// put, or icons only and kept on screen under the control rail.
    private var favoritesPlacement: IslandPlacement {
        defaults.data(forKey: Self.favoritesPlacementKey).flatMap { try? JSONDecoder().decode(IslandPlacement.self, from: $0) }
            ?? IslandPlacement(x: 0, y: 0, isPinned: true, iconsOnly: true)
    }

    /// A space's island state, with the favorites island where it stands in every space.
    private func loadedState(of space: Space?) -> IslandState {
        var state = IslandState.decode(space?.tableLayoutData)
        state.islands[Island.favoritesID] = favoritesPlacement
        return state
    }

    private func persist() {
        guard let space = windowState.activeSpace else { return }
        space.tableLayoutData = state.encoded()
        if let placement = state.islands[Island.favoritesID], placement != favoritesPlacement {
            defaults.set(try? JSONEncoder().encode(placement), forKey: Self.favoritesPlacementKey)
        }
        tabManager.scheduleSave()
    }

    func updateArea(_ area: CGRect, in bounds: CGRect) {
        if self.area != area {
            self.area = area
        }
        if self.bounds != bounds {
            self.bounds = bounds
        }
    }

    func updateViewport(_ frame: CGRect) {
        viewportFrame = frame
    }

    /// Keeps the sidebar's frames, in the layer, as it lays itself out.
    /// Marks the sidebar's popover or sheet `name` open or closed.
    func setSidebarPresentation(_ name: String, isPresented: Bool) {
        if isPresented {
            sidebarPresentations.insert(name)
        } else {
            sidebarPresentations.remove(name)
        }
    }

    func updateSidebar(frame: CGRect, viewport: CGRect) {
        if sidebarFrame != frame {
            sidebarFrame = frame
        }
        if sidebarViewport != viewport {
            sidebarViewport = viewport
        }
    }

    // MARK: - Moving between pages

    /// A step in `direction`: to the neighbor row, or toward the next island. A scroll
    /// against the island's edge leans on it first and crosses on the second push; a click on
    /// the label that names the island, `atOnce`, crosses with the first. The page switches
    /// in place, as a click on its row would.
    func step(_ direction: TableDirection, atOnce: Bool = false) {
        if let tab = destination(toward: direction) {
            armedCrossing = nil
            arrive(at: tab)
        } else if let island = island(toward: direction), let tabID = lastTab[island.id] ?? island.tabIDs.first, let tab = tab(for: tabID) {
            // The island's edge resists: the first push leans on it, the second crosses.
            if atOnce || (armedCrossing.map { $0.direction == direction && Date.now.timeIntervalSince($0.at) < Layout.crossingWindow } ?? false) {
                armedCrossing = nil
                arrive(at: tab)
            } else {
                armedCrossing = ArmedCrossing(direction: direction, at: .now)
                windowState.showToast("Once more to go to \(island.title)")
            }
        } else {
            armedCrossing = nil
            windowState.showToast(direction == .up || direction == .down ? "No tab \(direction.rawValue) from here." : "No tab to the \(direction.rawValue) from here.")
        }
    }

    /// The hold ended: no edge stays leaned on.
    func leaveEdges() {
        armedCrossing = nil
    }

    // MARK: - Selecting rows

    /// ⌘ toggles a row in the selection; ⇧ extends it from the last chosen row through this
    /// one on the same island; a plain choice is the row alone.
    func select(_ tabID: UUID, extending: Bool, toggling: Bool) {
        // The favorites have no actions for several rows at once.
        guard let island = island(holding: tabID), !island.isFavorites else { return }
        let onIsland = selectedTabIDs.filter { island.tabIDs.contains($0) }
        if toggling {
            selectedTabIDs = onIsland.symmetricDifference([tabID])
        } else if extending, let anchor = onIsland.compactMap({ island.tabIDs.firstIndex(of: $0) }).min(),
                  let end = island.tabIDs.firstIndex(of: tabID) {
            selectedTabIDs = Set(island.tabIDs[min(anchor, end) ... max(anchor, end)])
        } else {
            selectedTabIDs = [tabID]
        }
    }

    func clearSelection() {
        if !selectedTabIDs.isEmpty {
            selectedTabIDs = []
        }
    }

    /// The tabs an action on `tabID`'s row applies to: the selection when the row is in it,
    /// else the row alone.
    func actionTabs(for tabID: UUID) -> [Tab] {
        guard selectedTabIDs.contains(tabID), let island = island(holding: tabID) else { return tab(for: tabID).map { [$0] } ?? [] }
        return island.tabIDs.filter { selectedTabIDs.contains($0) }.compactMap(tab(for:))
    }

    // MARK: - Acting on rows

    /// Closes every other tab of `tabID`'s island; pinned tabs stay as they are.
    func closeOthers(than tabID: UUID) {
        guard let island = island(holding: tabID) else { return }
        closeUnpinned(island.allTabIDs.filter { $0 != tabID }, of: island)
    }

    /// Closes the rows above (`below == false`) or below `tabID` on its island; pinned tabs
    /// stay as they are.
    func close(below: Bool, of tabID: UUID) {
        guard let island = island(holding: tabID), let index = island.allTabIDs.firstIndex(of: tabID) else { return }
        closeUnpinned(below ? Array(island.allTabIDs[(index + 1)...]) : Array(island.allTabIDs[..<index]), of: island)
    }

    private func closeUnpinned(_ tabIDs: [UUID], of island: Island) {
        tabManager.requestCloseTabs(tabIDs.filter { !island.layout.pinnedTabIDs.contains($0) }.compactMap(tab(for:)))
    }

    /// Archives `tabs`, which the archive keeps and the islands let go.
    func archive(_ tabs: [Tab]) {
        guard !tabs.isEmpty else { return }
        _ = tabManager.archiveManager.archiveBatch(tabs)
    }

    /// Takes `tabID` out of its group: it goes to the loose tabs' island.
    func removeFromIsland(_ tabID: UUID) {
        guard let tab = tab(for: tabID), let space = tab.space, tab.group != nil else { return }
        if let location = location(of: tabID) {
            registerLocationUndo(location, actionName: "Remove Tab from Island")
        }
        groupManager.moveTabToGroup(tab, group: nil, in: space, skipReordering: true)
        rebuild()
    }

    // MARK: - Acting on islands

    /// A group island's name, icon, and color; the loose tabs' island has none to edit.
    func appearance(of islandID: UUID) -> IslandAppearance? {
        if islandID == windowState.activeSpace?.id {
            return state.looseTabsAppearance
        }
        return group(islandID).map { IslandAppearance(name: $0.name, iconName: $0.iconName, colorString: $0.colorString) }
    }

    /// Takes in an edit of an island's name, icon, and color: what changed is written, a
    /// blank name keeps the one there. The loose tabs' island keeps its own in the space's
    /// island state; a group island's goes to its group.
    func setAppearance(_ edit: IslandAppearance, of islandID: UUID) {
        guard let current = appearance(of: islandID) else { return }
        let next = current.applying(edit)
        guard next != current else { return }
        guard let group = group(islandID) else {
            state.looseTabs = next
            persist()
            rebuild()
            return
        }
        if next.name != current.name {
            groupManager.renameGroup(group, to: next.name)
        }
        if next.iconName != current.iconName {
            groupManager.updateGroupIcon(group, to: next.iconName)
        }
        if next.colorString != current.colorString {
            groupManager.updateGroupColor(group, to: next.colorString)
        }
        rebuild()
    }

    private func group(_ islandID: UUID) -> TabGroup? {
        windowState.activeSpace?.groups.first { $0.id == islandID && !$0.isArchive }
    }

    /// Closes the island's tabs; pinned tabs stay as they are.
    func closeAll(in islandID: UUID) {
        guard let island = island(islandID), !island.isFavorites else { return }
        closeUnpinned(island.allTabIDs, of: island)
    }

    /// Removes the group; its tabs go to the loose tabs' island.
    func dissolve(_ islandID: UUID) {
        guard let space = windowState.activeSpace, let group = space.groups.first(where: { $0.id == islandID }) else { return }
        state.islands.removeValue(forKey: islandID)
        groupManager.deleteGroup(group, in: space, deleteContainedTabs: false)
        rebuild()
    }

    // MARK: - Presses and drags over the window

    /// The pointer or a drag did `event` on the window: a press on the page lets latched islands
    /// go once it proves a click, and a drag of links, text, files, or rows brings the islands up
    /// as drop targets until it leaves or ends (``IslandDragReveal``).
    func windowInput(_ event: IslandDragReveal.Event) {
        let latched = canvas.floatingVisibility.isLatched
        switch dragReveal.handle(event, latched: latched) {
        case .none:
            break
        case .dismiss:
            if !windowState.controlIsland.tabInfo.isMenuPresented {
                canvas.dismissFloatingTabs()
            }
        case .returnKeyboard:
            returnKeyboardToPage()
        case .reveal:
            if !latched {
                canvas.toggleFloatingTabs()
            }
        case .putAway:
            if canvas.floatingVisibility.isLatched {
                canvas.dismissFloatingTabs()
            }
        }
    }

    // MARK: - Quick filters

    /// Turns a quick filter on, or every row back with `nil`; switching spaces turns it off.
    func setFilter(_ filter: IslandFilter?) {
        guard self.filter != filter else { return }
        self.filter = filter
        clearSelection()
        rebuild()
    }

    /// The filter word's size as drawn; until it is measured, the room it is placed with.
    @ObservationIgnored var filterBadgeSize: CGSize?

    /// The filter word's frame in the layer, while it shows.
    var filterBadgeFrame: CGRect? {
        let size = filterBadgeSize ?? IslandFilterBadge.Layout.size
        return filterBadgeOrigin(size: IslandFilterBadge.Layout.size, gap: IslandFilterBadge.Layout.gap).map { CGRect(origin: $0, size: size) }
    }

    /// Where the word on the filter stands, `size` big: beside the first island on screen, else
    /// at the islands' first place, right of the rail; `nil` while no filter is on or no
    /// island could show.
    func filterBadgeOrigin(size: CGSize, gap: CGFloat) -> CGPoint? {
        guard !usesSidebar, filter != nil, isRevealed || !visibleIslands.isEmpty, !windowState.isSpaceLocked, !windowState.isDetailTrayVisible,
              !windowState.showsCenteredLens else { return nil }
        if let island = visibleIslands.first {
            return IslandDropPlacement.hintOrigin(beside: fullFrame(of: island), size: size, gap: gap, in: area)
        }
        let rail = windowState.controlIsland.railFrame
        let x = rail.isEmpty || rail.midX > area.midX ? area.minX : rail.maxX + Layout.islandGap
        return CGPoint(x: min(x, max(area.minX, area.maxX - size.width)), y: area.minY)
    }

    /// The tabs of the space the filter keeps: those it matches and the current one; `nil`
    /// while no filter is on.
    func filteredTabIDs() -> Set<UUID>? {
        guard let filter, let space = windowState.activeSpace else { return nil }
        return filter.shown(space.mainTabs.map { ($0.id, facts(for: $0)) }, current: windowState.activeTabID)
    }

    /// What a filter reads of `tab`.
    func facts(for tab: Tab) -> IslandRowFacts {
        IslandRowFacts(state: TabMediaControl(tab: tab, pagePool: pagePool).state, isUnread: tab.isUnread)
    }

    // MARK: - The keyboard

    /// The islands on screen as the keyboard moves through them: each its shown tab rows.
    var keyboardColumns: [IslandKeyboardNavigator.Column] {
        visibleIslands.map { IslandKeyboardNavigator.Column(id: $0.id, tabIDs: $0.tabIDs) }
    }

    /// Latches the islands open with the current tab's row chosen, for the arrows to move.
    func beginKeyboardBrowsing() {
        if !canvas.floatingVisibility.isLatched {
            canvas.toggleFloatingTabs()
            latchedForBrowsing = true
        }
        pageHasKeyboard = false
        keyboard = IslandKeyboardNavigator(current: currentTab?.id, columns: keyboardColumns)
        update(\.keyboardCursorID, to: keyboard?.cursor)
    }

    /// The page takes the keyboard back while the islands stay up: browsing ends, and the
    /// arrows scroll the page again. Islands that browsing latched go with it.
    func returnKeyboardToPage() {
        let latchedHere = latchedForBrowsing
        endKeyboardBrowsing()
        pageHasKeyboard = true
        if latchedHere {
            canvas.dismissFloatingTabs()
        }
    }

    /// The keyboard goes back to the page: no row is chosen, and the preview it showed goes.
    func endKeyboardBrowsing() {
        if keyboard?.isPreviewing == true {
            previewedTabID = nil
        }
        keyboard = nil
        update(\.keyboardCursorID, to: nil)
    }

    /// Answers `key` while the islands are latched open, with `responder` holding the
    /// window's focus. An arrow starts browsing on the current tab's row; which keys are taken
    /// before and after is ``IslandKeyRouting``'s rule. Returns whether the islands took the
    /// key: never while no island is on screen, and never an arrow once the page has taken
    /// the keyboard back (``returnKeyboardToPage()``).
    @discardableResult
    func handleKey(_ key: IslandKey, responder: IslandKeyResponder = .other) -> Bool {
        let columns = keyboardColumns
        let covered = windowState.isDetailTrayVisible || windowState.showsCenteredLens || windowState.isSpaceLocked
        guard !columns.isEmpty, keyboard != nil || !pageHasKeyboard,
              IslandKeyRouting.takes(key, browsing: keyboard != nil, responder: responder, covered: covered) else {
            Logger.debug(
                "Islands leave \(key) to the page: browsing \(keyboard != nil), islands \(columns.count), covered \(covered), responder \(responder)",
                category: Logger.tabs,
            )
            return false
        }
        if keyboard == nil {
            keyboard = IslandKeyboardNavigator(current: currentTab?.id, columns: columns)
        }
        guard var navigator = keyboard else { return false }
        let effect = navigator.handle(
            key, columns: columns,
            neighbor: { [self] id, direction in island(id).flatMap { island(toward: direction, from: $0)?.id } },
            title: { [self] id in tab(for: id)?.displayTitle ?? "" },
            continuous: usesSidebar,
        )
        keyboard = navigator
        update(\.keyboardCursorID, to: navigator.cursor)
        switch effect {
        case .none, .moved:
            break
        case let .open(tabID):
            if let tab = tab(for: tabID) {
                open(tab)
            }
            returnKeyboardToPage()
        case let .close(tabID):
            if previewedTabID == tabID {
                previewedTabID = navigator.isPreviewing ? navigator.cursor : nil
            }
            if let tab = tab(for: tabID) {
                tabManager.requestCloseTab(tab)
            }
        case let .preview(tabID):
            if let tabID, let tab = tab(for: tabID) {
                requestStoredSnapshot(for: tab)
            }
            previewedTabID = tabID
        case .leave:
            returnKeyboardToPage()
        }
        return true
    }

    // MARK: - Sections

    /// Folds or unfolds the nested group `sectionID` in its island; the fold is kept on the
    /// group. A folded section keeps showing the current tab.
    func toggleSection(_ sectionID: UUID) {
        guard let group = group(sectionID), group.parentGroupID != nil else { return }
        groupManager.toggleGroupCollapsed(group)
        rebuild()
    }

    /// Nests island `islandID`'s group in island `parentID`'s, as a section of it. Groups nest
    /// one level deep: an island with sections of its own stays an island.
    func nest(_ islandID: UUID, in parentID: UUID) {
        guard let child = group(islandID), let parent = group(parentID), canNest(islandID, in: parentID) else { return }
        try? groupManager.nestGroup(child, in: parent)
        rebuild()
    }

    /// Whether island `islandID` can become a section of island `parentID`.
    func canNest(_ islandID: UUID, in parentID: UUID) -> Bool {
        guard islandID != parentID, let child = group(islandID), let parent = group(parentID) else { return false }
        let hasSections = windowState.activeSpace?.groups.contains { $0.parentGroupID == islandID } ?? false
        return child.parentGroupID == nil && parent.parentGroupID == nil && !hasSections
    }

    /// Takes the section `sectionID` out of its island: it becomes an island of its own.
    func unnest(_ sectionID: UUID) {
        guard let group = group(sectionID), group.parentGroupID != nil else { return }
        groupManager.unnestGroup(group)
        rebuild()
    }

    /// A row chosen directly: the page switches at once. Only a step moves, because only a
    /// step is a movement.
    func open(_ tab: Tab) {
        // A row opened by the pointer hands the keyboard to its page.
        if keyboard == nil {
            pageHasKeyboard = true
        }
        guard currentTab?.id != tab.id else { return }
        clearSelection()
        activatedHere = tab.id
        tabManager.setActiveTab(tab, in: windowState)
        if let island = island(holding: tab.id) {
            lastTab[island.id] = tab.id
        }
        if let bookmark = tab.linkedBookmark, tab.isFavorite {
            tabManager.bookmarksManager?.recordVisit(for: bookmark)
        }
    }

    /// Makes `tab` current at the end of a step.
    private func arrive(at tab: Tab) {
        clearSelection()
        activatedHere = tab.id
        tabManager.setActiveTab(tab, in: windowState)
        if let island = island(holding: tab.id) {
            lastTab[island.id] = tab.id
        }
    }

    // MARK: - Editing islands

    /// Moves the drag image and insertion point; a stationary pause arms combining. Off every
    /// island and the page's sides, the row's own island shows where it would land, or, with
    /// `asCard` (⇧ held), the row leaves as a card.
    func updateRowDrag(_ tabID: UUID, at point: CGPoint, asCard: Bool = false) {
        // Every write below re-evaluates the whole layer; a value that did not change is not written.
        update(\.draggedTabID, to: tabID)
        // A row lifted while its page was previewed takes the preview with it.
        update(\.previewedTabID, to: nil)
        update(\.rowGhost, to: RowGhost(tabID: tabID, point: point))
        guard let target = island(at: point, reach: IslandGeometry.padding) else {
            update(\.drop, to: nil)
            // A favorite belongs to every space: off the islands it is no card and starts no
            // island, so it goes back to its row.
            let staysFavorite = tab(for: tabID)?.isFavorite == true
            let asCard = asCard && !staysFavorite
            let side = sideZone(at: point, dragging: tabID)
            update(\.sideDrop, to: side)
            update(\.dropsAsCard, to: side == nil && asCard)
            update(\.islandGhost, to: side == nil && !asCard && !staysFavorite ? ghost(for: tabID, at: point) : nil)
            updateJoinDwell(candidate: nil, point: point)
            return
        }
        update(\.sideDrop, to: nil)
        update(\.islandGhost, to: nil)
        update(\.dropsAsCard, to: false)
        let frame = frame(of: target)
        let local = rowPoint(CGPoint(x: point.x - frame.minX, y: point.y - frame.minY), in: target)
        let geometry = geometry(for: target)
        let count = target.rows.count(where: { $0 != .tab(tabID) })
        let candidate = geometry.joinedRow(at: local, count: target.rows.count).flatMap { index in
            target.rows[index].tabID.flatMap { canJoin(tabID, with: $0) ? $0 : nil }
        }
        updateJoinDwell(candidate: candidate, point: point)
        update(\.drop, to: IslandDrop(island: target.id, row: geometry.insertion(at: local, count: count), joins: joinDwell.ready()))
    }

    /// Writes `value` only when it differs from what is there: an observed property notifies
    /// its observers on every write, equal or not.
    private func update<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<IslandController, Value>, to value: Value) {
        if self[keyPath: keyPath] != value {
            self[keyPath: keyPath] = value
        }
    }

    private func updateJoinDwell(candidate: UUID?, point: CGPoint) {
        guard joinDwell.update(candidate: candidate, at: point) else { return }
        joinTask?.cancel()
        guard let candidate else { return }
        let beganAt = joinDwell.beganAt
        joinTask = Task(name: "Pause before combining tabs") { [weak self] in
            try? await Task.sleep(for: .seconds(IslandJoinDwell.delay))
            guard !Task.isCancelled, let self, draggedTabID != nil,
                  joinDwell.beganAt == beganAt, joinDwell.ready() == candidate else { return }
            drop?.joins = candidate
        }
    }

    /// The row is let go: into an island, onto the page's side, or, on empty space, as a new
    /// island where its ghost stood; as a card instead with `asCard` (⇧ held).
    func finishRowDrag(_ tabID: UUID, at point: CGPoint, asCard: Bool = false) {
        guard draggedTabID == tabID else { return }
        defer { cancelRowDrag() }
        if let drop {
            if let joins = drop.joins {
                join(tabID, with: joins)
            } else {
                moveRows(dragging: tabID, to: drop.row, in: drop.island)
            }
        } else if let sideDrop {
            joinPage(tabID, at: sideDrop)
        } else if tab(for: tabID)?.isFavorite == true {
            return
        } else if asCard {
            detach(tabID, at: point)
        } else {
            makeIsland(from: tabID, at: point)
        }
    }

    /// Moves the row dragged, `tabID`, with the rest of its selection, to before row `row` of
    /// island `islandID`, counted as the drag counts it: among the rows without the dragged
    /// one. The chosen rows keep their order and their selection.
    func moveRows(dragging tabID: UUID, to row: Int, in islandID: UUID) {
        let moving = actionTabs(for: tabID)
        guard moving.count > 1, let target = island(islandID) else {
            moveTab(tabID, to: row, in: islandID)
            return
        }
        // Back to the rows as they stand: a slot past the lifted row sits one further down.
        let lifted = target.layout.row(of: tabID)
        let full = lifted.map { row > $0 ? row + 1 : row } ?? row
        let slot = target.layout.insertion(beforeRow: full, moving: Set(moving.map(\.id)))
        let pins = target.layout.pinChange(at: slot)
        var after = slot.after
        for tab in moving {
            moveTab(tab.id, to: IslandInsertion(section: slot.section, after: after, before: slot.before), in: target, pins: pins)
            after = tab.id
        }
    }

    /// Where a row's drag at `point` stands: still a move within the window, leaving it now
    /// with the tabs it carries out (the row, or its selection), or already the system's.
    func rowDragExit(_ tabID: UUID, at point: CGPoint) -> RowDragExit {
        if handoff.isHandedOff(tabID) {
            return .handedOff
        }
        let carried = actionTabs(for: tabID).filter(IslandRowDragOut.carriesAddress)
        guard handoff.leaves(tabID, at: point, bounds: bounds, carriesAddress: !carried.isEmpty) else { return .inside }
        cancelRowDrag()
        return .leaves(carried)
    }

    /// The system drag of a row ended, wherever it was let go.
    func endDragOut() {
        handoff.end()
        dragOutSource = nil
    }

    func cancelRowDrag() {
        joinTask?.cancel()
        joinTask = nil
        joinDwell = IslandJoinDwell()
        drop = nil
        sideDrop = nil
        islandGhost = nil
        dropsAsCard = false
        draggedTabID = nil
        rowGhost = nil
    }

    /// The island `tabID`'s row, or its selection, makes if let go at `point`: a row per tab,
    /// in the source island's shape, its first row under the pointer, held inside the area.
    func ghost(for tabID: UUID, at point: CGPoint) -> IslandGhost? {
        guard let source = island(holding: tabID) else { return nil }
        let members = actionTabs(for: tabID)
        guard let first = members.first else { return nil }
        let iconsOnly = source.placement.iconsOnly
        let frame = IslandDropPlacement.frame(
            at: point, rows: members.count, geometry: geometry(for: source), area: area, window: iconsOnly ? bounds.size : area.size,
        )
        return IslandGhost(tabID: tabID, frame: frame, title: islandName(for: first), rows: members.count, iconsOnly: iconsOnly)
    }

    /// Puts `tabID` before row `row` of island `islandID`, counted without the row itself, or
    /// after its last row: into the island's group, or the section that slot is in, moving
    /// it between groups when it came from another. A card dropped here becomes a row again.
    /// A row put among the pinned rows is pinned at its current address, and a pinned row
    /// put under them is unpinned (``IslandRowLayout/pinChange(at:)``).
    func moveTab(_ tabID: UUID, to row: Int, in islandID: UUID) {
        guard let target = island(islandID) else { return }
        let slot = target.layout.insertion(at: row, moving: tabID)
        moveTab(tabID, to: slot, in: target, pins: target.layout.pinChange(at: slot))
    }

    /// Puts `tabID` in island `islandID` as it is, pinned or not: after the last of the
    /// island's own tabs, ahead of its sections, or last among its pinned tabs.
    func moveTab(_ tabID: UUID, toEndOf islandID: UUID) {
        guard let target = island(islandID) else { return }
        moveTab(tabID, to: target.layout.endOfOwnTabs(moving: tabID), in: target, pins: nil)
    }

    private func moveTab(_ tabID: UUID, to slot: IslandInsertion, in target: Island, pins: Bool?) {
        guard let tab = tab(for: tabID) else { return }
        if target.isFavorites {
            placeInFavorites(tab, before: slot.before)
            return
        }
        // A favorite put on another island leaves the favorites for this space first.
        if tab.isFavorite, !toggleFavorite(tab) {
            return
        }
        guard let space = tab.space else { return }
        if let location = location(of: tabID) {
            registerLocationUndo(location, actionName: "Move Tab")
        }
        let groupID = slot.section ?? (target.isDefault ? nil : target.id)
        let group = groupID.flatMap { id in space.groups.first { $0.id == id } }
        if tab.group?.id != group?.id {
            groupManager.moveTabToGroup(tab, group: group, in: space, skipReordering: true)
        }
        if state.detached.remove(tabID) != nil {
            windowState.clearFocusIfNeeded(for: tab.activePage.id)
        }
        tabManager.placeTab(tab, after: slot.after.flatMap(self.tab(for:)), before: slot.before.flatMap(self.tab(for:)))
        if pins == true {
            tabManager.pin(tab)
        } else if pins == false {
            tabManager.unpin(tab)
        }
        persist()
        rebuild()
    }

    /// Puts `tab` among the favorites before the favorite `nextID`, or last: a tab of the
    /// space becomes a favorite first, while the favorites have room, and a favorite moves
    /// within their order.
    private func placeInFavorites(_ tab: Tab, before nextID: UUID?) {
        guard let bookmarks = tabManager.bookmarksManager else { return }
        if !tab.isFavorite {
            guard tabManager.state.favoriteTabs.count < bookmarks._maxLiveFavoriteTabs else {
                windowState.showToast("Favorites holds \(bookmarks._maxLiveFavoriteTabs) tabs")
                return
            }
            guard toggleFavorite(tab) else { return }
            state.detached.remove(tab.id)
        }
        let favorites = bookmarks.liveFavorites
        if let moving = favorites.first(where: { $0.tab?.id == tab.id }) {
            bookmarks.moveLiveFavorite(moving.id, before: nextID.flatMap { id in favorites.first { $0.tab?.id == id }?.id })
        }
        persist()
        rebuild()
    }

    /// Favorite, or Remove from Favorites into this space, as the page card's star does it.
    /// Returns whether the tab changed sides.
    private func toggleFavorite(_ tab: Tab) -> Bool {
        guard let bookmarks = tabManager.bookmarksManager else { return false }
        let wasFavorite = tab.isFavorite
        ControlIslandTabActions(tab: tab, windowState: windowState, tabs: tabManager, bookmarks: bookmarks).toggleFavorite()
        // The favorites are read again at once: the rows built next are of the tab's new side.
        bookmarks.refreshFavoritesCache()
        return tab.isFavorite != wasFavorite
    }

    /// Joins `tabID` to `otherID` as a pane, where the grid has room (``PanePlacement/automatic``).
    func join(_ tabID: UUID, with otherID: UUID) {
        guard canJoin(tabID, with: otherID), let source = tab(for: tabID), let target = tab(for: otherID) else { return }
        state.detached.remove(tabID)
        tabManager.moveTabToLayout(source, into: target, at: .automatic)
        persist()
        rebuild()
    }

    /// Joins `tabID` to the current tab as a pane at `placement`.
    func joinPage(_ tabID: UUID, at placement: PanePlacement) {
        guard let current = currentTab, canJoin(tabID, with: current.id), let source = tab(for: tabID) else { return }
        state.detached.remove(tabID)
        tabManager.moveTabToLayout(source, into: current, at: placement)
        persist()
        rebuild()
    }

    /// Tabs of several pages whose stored layout misses a page get it stored complete.
    private func repairPanes(in space: Space) {
        for tab in space.mainTabs where tab.pages.count > 1 {
            let stored = tab.layoutConfiguration?.panePositions ?? [:]
            guard tab.pages.contains(where: { stored[$0.id] == nil }) else { continue }
            tab.storePaneGrid(tab.paneGrid)
            tabManager.scheduleSave()
        }
    }

    /// A card goes back into its island, where its tab sits in the list.
    func returnToIsland(_ tabID: UUID) {
        guard state.detached.contains(tabID) else { return }
        if let location = location(of: tabID) {
            registerLocationUndo(location, actionName: "Return Tab to Island")
        }
        if let tab = tab(for: tabID) {
            windowState.clearFocusIfNeeded(for: tab.activePage.id)
        }
        state.detached.remove(tabID)
        persist()
        rebuild()
    }

    /// Takes `tabID` out of its island: it floats as a live card at `point`, pinned so it
    /// stays when the reveal key is up.
    func detach(_ tabID: UUID, at point: CGPoint) {
        guard let tab = tab(for: tabID), let space = tab.space else { return }
        if let location = location(of: tabID) {
            registerLocationUndo(location, actionName: "Float Tab")
        }
        var placement = canvas.storedFloatingPlacement(for: tab) ?? FloatingTabPlacement.initial(index: 0, count: 1, shape: .live)
        placement.shape = .live
        placement.isPinned = true
        placement.dock = nil
        // A card starts at the live shape's own size, whatever size the tab's last card had.
        placement.previewWidth = nil
        placement.previewHeight = nil
        let size = placement.frame(in: bounds).size
        placement.move(to: CGPoint(x: point.x - size.width / 2, y: point.y - Layout.cardGrab), in: bounds)
        canvas.updateFloatingPlacement(placement, for: tab)
        if windowState.activeTabID == tabID {
            let replacement = islands.flatMap(\.tabIDs).first { $0 != tabID }
            windowState.setActiveTabID(replacement, for: space.id, trackPrevious: false)
        }
        state.detached.insert(tabID)
        persist()
        rebuild()
    }

    private func location(of tabID: UUID) -> IslandTabLocation? {
        guard let tab = tab(for: tabID), let space = tab.space else { return nil }
        let ordered = space.mainTabs
        guard let index = ordered.firstIndex(where: { $0.id == tabID }) else { return nil }
        return IslandTabLocation(
            tabID: tabID, spaceID: space.id, groupID: tab.groupID,
            previousID: index > 0 ? ordered[index - 1].id : nil,
            nextID: index + 1 < ordered.count ? ordered[index + 1].id : nil,
            home: tab.isPinned ? tab.originURL : nil,
            isDetached: state.detached.contains(tabID), placement: canvas.storedFloatingPlacement(for: tab),
            activeTabID: windowState.activeTabID,
        )
    }

    private func registerLocationUndo(_ location: IslandTabLocation, actionName: String) {
        let undoManager = tabManager.undoRedoManager.undoManager
        let windowState = windowState
        undoManager.registerUndo(withTarget: tabManager) { [weak windowState] manager in
            let space = manager.state.space(for: location.spaceID)
            let controller = windowState?.islandController
                ?? manager.layoutWindows(in: space).compactMap(\.islandController).first
                ?? manager.windowManager.activeWindowController?.islandController
            controller?.restoreLocation(location, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }

    private func restoreLocation(_ saved: IslandTabLocation, actionName: String) {
        guard let tab = tab(for: saved.tabID), let space = tab.space, space.id == saved.spaceID else { return }
        if windowState.activeSpaceID != space.id {
            tabManager.spaceManager.switchToSpaceSync(space, for: windowState)
            reloadState()
        }
        guard let inverse = location(of: tab.id) else { return }
        let group = space.groups.first { $0.id == saved.groupID }
        groupManager.moveTabToGroup(tab, group: group, in: space, skipReordering: true)
        tabManager.placeTab(tab, after: saved.previousID.flatMap(self.tab(for:)), before: saved.nextID.flatMap(self.tab(for:)))
        tab.originURL = saved.home
        windowState.floatingPlacements[tab.id] = saved.placement
        if space.dataStoreMode != .private {
            tab.floatingPlacement = saved.placement
        }
        if saved.isDetached {
            state.detached.insert(tab.id)
        } else {
            state.detached.remove(tab.id)
            windowState.clearFocusIfNeeded(for: tab.activePage.id)
        }
        windowState.setActiveTabID(saved.activeTabID, for: space.id, trackPrevious: false)
        persist()
        rebuild()
        registerLocationUndo(inverse, actionName: actionName)
    }

    /// A card released at `point` over an island goes in as a row there.
    private func attach(_ tab: Tab, at point: CGPoint) -> Bool {
        guard state.detached.contains(tab.id), let target = dropTarget(at: point, reach: 0) else { return false }
        moveTab(tab.id, to: target.row, in: target.island)
        return true
    }

    // MARK: - Drops from outside

    /// The island under `point`, within `reach` of its glass, and the row a drop there goes
    /// before: the rows as scrolled, the row under the pointer.
    func dropTarget(at point: CGPoint, reach: CGFloat = IslandGeometry.padding) -> IslandDrop? {
        guard let island = island(at: point, reach: reach) else { return nil }
        let frame = frame(of: island)
        return dropTarget(on: island.id, local: CGPoint(x: point.x - frame.minX, y: point.y - frame.minY))
    }

    /// The row a drop at `local`, a point in island `islandID`'s glass as drawn, goes before:
    /// the rows as scrolled, the row under the pointer.
    func dropTarget(on islandID: UUID, local: CGPoint) -> IslandDrop? {
        guard let island = visibleIslands.first(where: { $0.id == islandID }) else { return nil }
        let point = rowPoint(local, in: island)
        return IslandDrop(island: island.id, row: geometry(for: island).insertion(at: point, count: island.rows.count))
    }

    /// Something from outside is held at `point`: the island under it shows where it would
    /// go. Returns whether an island takes it.
    @discardableResult
    func updateExternalDrop(at point: CGPoint) -> Bool {
        let target = dropTarget(at: point)
        update(\.drop, to: target)
        return target != nil
    }

    /// Something from outside is held at `local` on island `islandID`: the island shows
    /// where it would go.
    func updateExternalDrop(on islandID: UUID, local: CGPoint) {
        update(\.drop, to: dropTarget(on: islandID, local: local))
    }

    /// The drop from outside left the islands, or was let go.
    func endExternalDrop() {
        guard draggedTabID == nil else { return }
        update(\.drop, to: nil)
    }

    /// Takes in `payload` let go at `point`: tabs dragged from an island of this space move to
    /// the row under the pointer, in order; tabs of another space, and pages, open there as new
    /// tabs, the first one shown. Returns whether an island took it.
    @discardableResult
    func performDrop(_ payload: IslandDropPayload, at point: CGPoint) -> Bool {
        guard let target = dropTarget(at: point) else {
            endExternalDrop()
            return false
        }
        return performDrop(payload, at: target)
    }

    /// Takes in `payload` at `target`, an island and the row the drop goes before, counted
    /// among the rows as they stand.
    @discardableResult
    func performDrop(_ payload: IslandDropPayload, at target: IslandDrop) -> Bool {
        defer { endExternalDrop() }
        guard !payload.isEmpty, let island = island(target.island), let space = windowState.activeSpace else { return false }
        let moving = payload.tabIDs.compactMap(tab(for:)).filter { $0.space?.id == space.id || $0.isFavorite }
        // The slot is read once, off the rows as they are, the moving tabs counted out of
        // its neighbors: each later tab goes after the one before it.
        let slot = island.layout.insertion(beforeRow: target.row, moving: Set(moving.map(\.id)))
        let pins = island.layout.pinChange(at: slot)
        if !moving.isEmpty {
            var after = slot.after
            for tab in moving {
                moveTab(tab.id, to: IslandInsertion(section: slot.section, after: after, before: slot.before), in: island, pins: pins)
                after = tab.id
            }
            return true
        }
        guard !payload.urls.isEmpty else { return false }
        if island.isFavorites {
            return addFavorites(at: payload.urls)
        }
        let groupID = slot.section ?? (island.isDefault ? nil : island.id)
        var after = slot.after.flatMap(tab(for:))
        let before = slot.before.flatMap(tab(for:))
        var opened: [Tab] = []
        for url in payload.urls {
            let tab = tabManager.createTab(url: url, in: space, groupID: groupID, makeActive: false, loadImmediately: false)
            tabManager.placeTab(tab, after: after, before: before)
            if pins == true {
                tabManager.pin(tab, home: url)
            }
            after = tab
            opened.append(tab)
        }
        rebuild()
        if let first = opened.first {
            first.isUnread = false
            open(first)
        }
        return !opened.isEmpty
    }

    /// Makes each address a favorite, while the favorites have room. Returns whether any was added.
    private func addFavorites(at urls: [URL]) -> Bool {
        guard let bookmarks = tabManager.bookmarksManager else { return false }
        var added = false
        for url in urls where tabManager.state.favoriteTabs.count < bookmarks._maxLiveFavoriteTabs {
            bookmarks.addToFavorites(bookmarks.bookmark(at: url) ?? bookmarks.createBookmark(url: url), mode: .liveFavorite, loadImmediately: false)
            added = true
        }
        if !added {
            windowState.showToast("Favorites holds \(bookmarks._maxLiveFavoriteTabs) tabs")
        }
        bookmarks.refreshFavoritesCache()
        rebuild()
        return added
    }

    func moveIsland(_ islandID: UUID, to origin: CGPoint) {
        guard !usesSidebar else { return }
        if state.automaticallyArranged {
            useFreePlacement(keepingArrangement: true)
        }
        guard let index = islands.firstIndex(where: { $0.id == islandID }) else { return }
        if islands[index].placement.iconsOnly {
            let geometry = geometry(for: islands[index])
            let height = geometry.size(rows: islands[index].rows.count, in: bounds.size).height + islands[index].headerReserve
            var placement = islands[index].placement.railPlacement ?? defaultRailPlacement(height: height)
            let rail = windowState.controlIsland.railLayoutFrame
            if islands[index].isFavorites, islands[index].placement.railPlacement == nil, !rail.isEmpty {
                // Held by the rail: it gives a little, then pops free under the pointer.
                let home = placement.railFrame(in: bounds, height: height).origin
                if let offset = FileIslandCoupling.resistedOffset(for: CGSize(width: origin.x - home.x, height: origin.y - home.y)) {
                    update(\.favoritesPull, to: offset)
                    return
                }
                favoritesPull = .zero
            }
            placement.move(to: CGPoint(x: origin.x, y: origin.y - islands[index].headerReserve), in: bounds, height: height)
            islands[index].placement.railPlacement = placement
            state.islands[islandID] = islands[index].placement
            if islands[index].isFavorites {
                update(\.favoritesCoupleOnRelease, to: FileIslandCoupling.isAtSeam(placement.railFrame(in: bounds, height: height), rail: rail))
            }
            return
        }
        let size = frame(of: islands[index]).size
        let x = min(max(area.minX, origin.x), max(area.minX, area.maxX - size.width))
        let y = min(max(area.minY, origin.y), max(area.minY, area.maxY - size.height))
        var placement = islands[index].placement
        placement.x = (x - area.minX) / max(1, area.width)
        placement.y = (y - area.minY) / max(1, area.height)
        // One write to the islands and one to the state per frame, and none when the pointer
        // has not moved the island: each write re-evaluates every island on the layer.
        guard placement != islands[index].placement else { return }
        islands[index].placement = placement
        state.islands[islandID] = placement
    }

    /// The move is over: the island's place is kept, and the others keep clear of it.
    func endIslandMove(keeping islandID: UUID? = nil) {
        guard !usesSidebar else { return }
        if islandID == Island.favoritesID {
            // Let go at the seam under the rail, the Favorites island couples there again.
            if favoritesCoupleOnRelease, let index = islands.firstIndex(where: \.isFavorites) {
                islands[index].placement.railPlacement = nil
                state.islands[Island.favoritesID] = islands[index].placement
            }
            favoritesCoupleOnRelease = false
            favoritesPull = .zero
        }
        if let islandID, let index = islands.firstIndex(where: { $0.id == islandID }),
           var placement = islands[index].placement.railPlacement, islands[index].placement.iconsOnly {
            let geometry = geometry(for: islands[index])
            let height = geometry.size(rows: islands[index].rows.count, in: bounds.size).height + islands[index].headerReserve
            placement = placement.snapped(in: bounds, height: height)
            islands[index].placement.railPlacement = placement
            state.islands[islandID] = islands[index].placement
        }
        resolveOverlaps(keeping: islandID)
        persist()
    }

    /// A secondary click at `point`, which a click with the reveal key down is: on a direction
    /// label it steps that way. Returns whether a label took it.
    func clickDirectionLabel(at point: CGPoint) -> Bool {
        guard canvas.isMomentaryNavigation, let direction = directionLabelFrames.first(where: { $0.value.contains(point) })?.key else { return false }
        step(direction, atOnce: true)
        return true
    }

    /// Where a first island goes: right of the rail when the rail is on the left, else the
    /// area's top-left corner.
    private var firstIslandOrigin: CGPoint {
        let rail = windowState.controlIsland.railFrame
        guard !rail.isEmpty, !area.isEmpty, rail.midX < area.midX else { return Layout.firstIslandOrigin }
        return CGPoint(x: min(0.9, (rail.maxX + Layout.islandGap - area.minX) / max(1, area.width)), y: Layout.firstIslandOrigin.y)
    }

    /// What islands keep clear of besides one another: the rail and the page card, when shown.
    private var obstacles: [CGRect] {
        let rail = windowState.controlIsland.hiddenEdge == nil ? windowState.controlIsland.railFrame : .zero
        return [rail, windowState.controlIsland.pageCardFrame].filter { !$0.isEmpty }
    }

    /// Islands keep clear of one another, shown or not, so none comes up under another, and
    /// of the rail and the page card: an island over another moves below it, or beside it when
    /// there is no room below. The island being moved, or the current tab's, stays put.
    func resolveOverlaps(keeping keptID: UUID? = nil) {
        guard !usesSidebar, draggedIslandID == nil, !area.isEmpty else { return }
        let kept = keptID ?? placingIslandID ?? currentTab.flatMap { island(holding: $0.id)?.id }
        let visible = islands.sorted { ($0.id == kept ? 0 : 1, $0.placement.y) < ($1.id == kept ? 0 : 1, $1.placement.y) }
        var frames = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, fullFrame(of: $0)) })
        let gap = Layout.islandGap
        let fixed = obstacles
        // Moves `b` out from under `a`: below it, else beside it. Returns nil when nothing fits.
        func cleared(_ b: CGRect, of a: CGRect) -> CGRect? {
            var b = b
            if a.maxY + gap + b.height <= area.maxY {
                b.origin.y = a.maxY + gap
            } else if a.maxX + gap + b.width <= area.maxX {
                b.origin.x = a.maxX + gap
            } else if a.minX - gap - b.width >= area.minX {
                b.origin.x = a.minX - gap - b.width
            } else {
                return nil
            }
            return b
        }
        for _ in 0 ..< 4 {
            var moved = false
            for (i, upper) in visible.enumerated() {
                for obstacle in fixed {
                    guard let b = frames[upper.id], b.intersects(obstacle) else { continue }
                    // Beside the rail first: an island under the rail is wanted to its right.
                    var next = b
                    if obstacle.maxX + gap + b.width <= area.maxX {
                        next.origin.x = obstacle.maxX + gap
                    } else if let below = cleared(b, of: obstacle) {
                        next = below
                    } else {
                        continue
                    }
                    frames[upper.id] = next
                    moved = true
                }
                for lower in visible[(i + 1)...] {
                    guard let a = frames[upper.id], let b = frames[lower.id], a.intersects(b), let next = cleared(b, of: a) else { continue }
                    frames[lower.id] = next
                    moved = true
                }
            }
            if !moved {
                break
            }
        }
        for island in visible {
            guard !island.placement.iconsOnly, let frame = frames[island.id], frame != fullFrame(of: island),
                  let index = islands.firstIndex(where: { $0.id == island.id }) else { continue }
            islands[index].placement.x = (frame.minX - area.minX) / max(1, area.width)
            islands[index].placement.y = (frame.minY + IslandGeometry.headerReserve - area.minY) / max(1, area.height)
            state.islands[island.id] = islands[index].placement
        }
    }

    /// Renames an island; a blank name keeps the one there.
    func rename(_ islandID: UUID, to name: String) {
        guard var appearance = appearance(of: islandID) else { return }
        appearance.name = name
        setAppearance(appearance, of: islandID)
    }

    func togglePin(_ islandID: UUID) {
        guard !usesSidebar, let index = islands.firstIndex(where: { $0.id == islandID }) else { return }
        islands[index].placement.isPinned.toggle()
        state.islands[islandID] = islands[index].placement
        persist()
    }

    func toggleIconsOnly(_ islandID: UUID) {
        guard let index = islands.firstIndex(where: { $0.id == islandID }) else { return }
        setIconsOnly(!islands[index].placement.iconsOnly, for: islandID)
    }

    func setIconsOnly(_ compact: Bool, for islandID: UUID) {
        guard !usesSidebar, let index = islands.firstIndex(where: { $0.id == islandID }) else { return }
        islands[index].placement.iconsOnly = compact
        // The Favorites island with no place of its own is coupled under the rail, and stays so.
        if compact, islands[index].placement.railPlacement == nil, !islands[index].isFavorites {
            let geometry = geometry(for: islands[index])
            let height = geometry.size(rows: islands[index].rows.count, in: bounds.size).height + islands[index].headerReserve
            islands[index].placement.railPlacement = defaultRailPlacement(height: height)
        }
        state.islands[islandID] = islands[index].placement
        persist()
    }

    /// The first place beside `source` where an island of `rows` rows would cover no other
    /// island: to its right, then below, then left, stepping outward.
    private func freePlacement(near source: Island, rows: Int, iconsOnly: Bool) -> IslandPlacement {
        let size = IslandGeometry(iconsOnly: iconsOnly).size(rows: rows, in: area.size)
        let sourceFrame = frame(of: source)
        let others = islands.filter { $0.id != source.id }.map(frame(of:)) + [sourceFrame]
        let gap = IslandGeometry.rowHeight
        var candidates: [CGPoint] = []
        for step in 0 ..< 6 {
            let shift = CGFloat(step) * (size.height + gap)
            candidates.append(CGPoint(x: sourceFrame.maxX + gap, y: sourceFrame.minY + shift))
            candidates.append(CGPoint(x: sourceFrame.minX, y: sourceFrame.maxY + gap + shift))
            candidates.append(CGPoint(x: sourceFrame.minX - gap - size.width, y: sourceFrame.minY + shift))
        }
        let chosen = candidates.first { origin in
            let frame = CGRect(origin: origin, size: size)
            return area.contains(frame) && !others.contains { $0.intersects(frame) }
        } ?? CGPoint(x: sourceFrame.maxX + gap, y: sourceFrame.minY)
        return IslandPlacement(
            x: min(1, max(0, (chosen.x - area.minX) / max(1, area.width))),
            y: min(1, max(0, (chosen.y - area.minY) / max(1, area.height))),
            isPinned: false,
            iconsOnly: iconsOnly,
        )
    }

    /// Makes a new island from `tabID`: a new group beside the source island, unfolding.
    func makeIsland(from tabID: UUID) {
        makeIsland(from: actionTabs(for: tabID).map(\.id))
    }

    /// Makes a new island from `tabID`'s row, or its selection, where a drag let it go: it
    /// lands where its ghost stood at `point`.
    func makeIsland(from tabID: UUID, at point: CGPoint) {
        guard let ghost = ghost(for: tabID, at: point) else { return }
        makeIsland(from: actionTabs(for: tabID).map(\.id), frame: ghost.frame)
    }

    /// The name a new island takes from its first tab: the page's domain, else its title.
    func islandName(for tab: Tab) -> String {
        tab.activePage.url.safeDisplayDomain.isEmpty ? tab.displayTitle : tab.activePage.url.safeDisplayDomain
    }

    /// Makes a new island from `tabIDs`, in their order: at `frame` (header included) when a
    /// drop chose one, else beside the island the first came from.
    func makeIsland(from tabIDs: [UUID], frame: CGRect? = nil) {
        let members = tabIDs.compactMap(tab(for:))
        guard let first = members.first, let space = first.space, let source = island(holding: first.id) else { return }
        guard let group = try? groupManager.createGroup(in: space, name: islandName(for: first)) else { return }
        // The id is read once: the group may be gone again (ungrouped, undone) before the unfold ends,
        // and a deleted model's fields are not to be read.
        let islandID = group.id
        let iconsOnly = source.placement.iconsOnly
        if let frame {
            var placement = IslandDropPlacement.placement(for: frame, in: area)
            placement.iconsOnly = iconsOnly
            if iconsOnly {
                var rail = ControlIslandPlacement()
                rail.move(to: frame.origin, in: bounds, height: frame.height)
                placement.railPlacement = rail
            }
            state.islands[islandID] = placement
        } else {
            state.islands[islandID] = freePlacement(near: source, rows: members.count, iconsOnly: iconsOnly)
        }
        for member in members {
            groupManager.moveTabToGroup(member, group: group, in: space, skipReordering: true)
        }
        clearSelection()
        emergingIslandID = islandID
        placingIslandID = frame == nil ? nil : islandID
        rebuild()
        placingIslandID = nil
        holdControls(islandID, true)
        renameRequest = islandID
        Task(name: "Finish an island's unfold") { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            if self?.emergingIslandID == islandID {
                self?.emergingIslandID = nil
            }
        }
    }

    // MARK: - Snapshots

    func snapshot(for tabID: UUID) -> NSImage? {
        _ = captureVersion
        return captures[tabID]
    }

    /// Renders the tab through WebKit, which draws each page alone and nothing over it, and
    /// keeps the image in memory and on disk. The tab stays on screen while it renders. A tab
    /// of several panes is one image: each pane's render at the pane's place in the window.
    @discardableResult
    func refreshSnapshot(of tab: Tab, force: Bool = true) async -> NSImage? {
        if !force, let at = capturedAt[tab.id], Date.now.timeIntervalSince(at) < Layout.captureCoalescing {
            return captures[tab.id]
        }
        let pages = tab.pages.compactMap { pagePool.existingPage(for: $0) }.filter { $0.contentView.bounds.width > 0 }
        guard !pages.isEmpty else { return nil }
        let image: NSImage? = if pages.count == 1 {
            try? await pages[0].snapshot()
        } else {
            await Self.composite(pages)
        }
        guard let image, !Task.isCancelled, tab.id == windowState.activeTabID else { return nil }
        store(image, for: tab.id)
        if tab.space?.dataStoreMode != .private, let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let id = tab.id
            Task(name: "Keep a page's image", priority: .utility) { await CanvasSnapshotStore.save(image: cgImage, for: id) }
        }
        return image
    }

    /// The panes' renders drawn into one image of the window's content, each where its view
    /// is, at the window's scale.
    private static func composite(_ pages: [WebPage]) async -> NSImage? {
        guard let window = pages.first?.contentView.window, let content = window.contentView else { return nil }
        var renders: [(CGRect, NSImage)] = []
        for page in pages {
            if let render = try? await page.snapshot() {
                renders.append((page.contentView.convert(page.contentView.bounds, to: content), render))
            }
        }
        guard !renders.isEmpty else { return nil }
        let size = content.bounds.size
        let scale = window.backingScaleFactor
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0,
        ) else { return nil }
        bitmap.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.windowBackgroundColor.setFill()
        CGRect(origin: .zero, size: size).fill()
        for (frame, render) in renders {
            // The view's rect in the content view is bottom-up, as the bitmap is.
            render.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1)
        }
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        return image
    }

    func requestStoredSnapshot(for tab: Tab) {
        guard snapshot(for: tab.id) == nil, !capturing.contains(tab.id), tab.space?.dataStoreMode != .private else { return }
        let id = tab.id
        capturing.insert(id)
        Task(name: "Load island snapshot") { [weak self] in
            let decoded = await CanvasSnapshotStore.loadImage(for: id)
            guard let self, !Task.isCancelled else { return }
            if let decoded, captures[id] == nil {
                store(NSImage(cgImage: decoded, size: .zero), for: id)
            }
            capturing.remove(id)
        }
    }

    private func store(_ image: NSImage, for tabID: UUID) {
        captures[tabID] = image
        capturedAt[tabID] = .now
        captureVersion += 1
        captureOrder.removeAll { $0 == tabID }
        captureOrder.append(tabID)
        while captureOrder.count > Layout.snapshotLimit {
            captures.removeValue(forKey: captureOrder.removeFirst())
        }
    }
}
