import AppKit
import Observation
import SwiftUI
import WebKit

/// Manages a window's floating layer: the tabs taken out of their islands as cards over the
/// page, the pages docked to the window's sides, and the reveal that shows islands and cards
/// while the reveal key is held or the layer is latched.
///
/// A card keeps the placement it was given (persisted on ``Tab/floatingPlacement``). A click
/// opens that tab's page. A card shows a snapshot of its page, captured whenever the tab is
/// switched away from and again when the layer is revealed, and kept on disk, until its page
/// is live.
///
/// Instantiated per window and injected via `RefraxEnvironment`.
@Observable
final class TabCanvasManager {
    // MARK: - Dependencies

    @ObservationIgnored
    unowned let tabManager: TabManager

    @ObservationIgnored
    unowned let windowState: WindowState

    @ObservationIgnored
    unowned let pagePool: WebPagePool

    // MARK: - Public State

    var showsFloatingControls: Bool {
        !windowState.isSpaceLocked
    }

    /// The control rail shows whenever the floating controls do: it is the window's chrome and
    /// stays through a slab, which it never hides. The sidebar layout has its own chrome at
    /// the top of the sidebar, and no rail.
    var showsControlIsland: Bool {
        showsFloatingControls && windowState.islandController?.usesSidebar != true
    }

    /// The floating layer appears while Control is held or its toolbar button is on.
    private(set) var floatingVisibility = FloatingTabVisibility()

    /// A held reveal key previews adjacent pages while the reading page stays in place.
    var isMomentaryNavigation: Bool {
        floatingVisibility.isHeld && !floatingVisibility.isLatched
    }

    private(set) var focusedFloatingTabID: Tab.ID?
    var regionSelectionError: String?
    var regionSelection: FloatingRegionSelection?
    @ObservationIgnored var regionSelectionTask: Task<Void, Never>?
    var verifiedRegionPages: [TabPage.ID: UUID] = [:]
    var menuTabID: Tab.ID?
    /// The card whose title is being edited; it stays on screen until the edit ends.
    var renamingTabID: Tab.ID?
    /// Takes a card released at a point: true when an island took it in as a row.
    @ObservationIgnored var islandDrop: ((Tab, CGPoint) -> Bool)?
    /// Called when the latched reveal is let go, however it ends.
    @ObservationIgnored var latchEnded: (() -> Void)?

    /// The side a dragged card docks to if it is let go now; the layer draws its silhouette.
    var dockTarget: FloatingDockTarget?

    /// Bumped when the docked pages or their widths may have changed, so a view that laid out
    /// from ``dockState`` evaluates again.
    var dockStateVersion: UInt64 = 0
    /// The docked pages, derived once per change: the layer asks on every hit test and every
    /// rail frame, and the answer walks every tab's stored placement.
    @ObservationIgnored var dockStateCache: DockState?

    /// The window area floating tabs are placed in, in the layer's coordinates.
    var floatingArea: CGRect {
        guard let bounds = windowState.window?.contentView?.bounds, !bounds.isEmpty else { return Layout.nominalFloatingArea }
        return CGRect(origin: .zero, size: bounds.size)
    }

    /// The active space's tabs and the favorites, which keep their place in every space.
    var floatingTabs: [Tab] {
        _ = tabManager.state.tabListVersion
        return (windowState.activeSpaceTabs + tabManager.state.favoriteTabs).filter {
            !$0.isArchived && !tabManager.isShownInAnotherWindow($0, besides: windowState)
        }
    }

    func storedFloatingPlacement(for tab: Tab) -> FloatingTabPlacement? {
        windowState.floatingPlacements[tab.id] ?? (tab.space?.dataStoreMode == .private ? nil : tab.floatingPlacement)
    }

    func floatingFrame(for tab: Tab, in area: CGRect) -> CGRect {
        let placement = floatingPlacement(for: tab)
        return placement.frame(in: area)
    }

    /// The cards on screen: the tabs taken out of their islands, other than the window's page.
    var visibleFloatingTabs: [Tab] {
        guard regionSelection == nil, !windowState.isSpaceLocked, !windowState.showsCommandLens else { return [] }
        return (windowState.islandController?.detachedTabs ?? []).filter { $0.id != windowState.activeTabID }
    }

    /// The shape a card starts in: a live page for a tab saved as a preview, a tab otherwise.
    func startingFloatingShape(for tab: Tab) -> FloatingCardShape {
        tab.boardFrame == nil || tab.boardIsCompact ? .tab : .live
    }

    /// The tab's placement, anchored at the point its frame has in the window.
    func floatingPlacement(for tab: Tab) -> FloatingTabPlacement {
        var placement = storedFloatingPlacement(for: tab) ?? .initial(
            index: floatingTabs.firstIndex(where: { $0.id == tab.id }) ?? 0,
            count: floatingTabs.count,
            shape: startingFloatingShape(for: tab),
        )
        placement.tableOrigin = placement.frame(in: floatingArea).origin
        return placement
    }

    /// Keeps a card's placement. While a drag is under way only the window's copy changes,
    /// which is what the layer draws; the tab and the store take the placement when the drag
    /// ends, through `persisting`.
    func updateFloatingPlacement(_ placement: FloatingTabPlacement, for tab: Tab, persisting: Bool = true) {
        var stored = placement
        stored.tableOrigin = placement.frame(in: floatingArea).origin
        windowState.floatingPlacements[tab.id] = stored
        invalidateDockState()
        guard persisting else { return }
        windowState.window?.invalidateRestorableState()
        if tab.space?.dataStoreMode != .private {
            tab.floatingPlacement = stored
        }
        if stored.isPinned || stored.isDocked {
            tabManager.state.pipCoordinator.onTabActivated(tab, in: tabManager.state)
        }
        tabManager.state.scheduleSave()
    }

    /// Changes a card's shape where it stands, with the shape motion.
    func setFloatingShape(_ shape: FloatingCardShape, for tab: Tab, in area: CGRect) {
        var next = floatingPlacement(for: tab)
        next.setShape(shape, in: area)
        withAnimation(Self.shapeAnimation) {
            updateFloatingPlacement(next, for: tab)
        }
    }

    /// The motion of a shape change: frame and radius together on a spring with no bounce.
    /// Under Reduce Motion the frame changes at once.
    static var shapeAnimation: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : FloatingCardShape.Layout.shapeSpring
    }

    // MARK: - Revealing

    func revealFloatingTabs() {
        guard !windowState.isSpaceLocked else { return }
        floatingVisibility.hold()
        windowState.controlIsland.tabInfo.hold()
        focusedFloatingTabID = windowState.activeTabID ?? floatingTabs.first?.id
    }

    /// Ends a held reveal; islands latched open stay.
    func releaseFloatingTabs() {
        floatingVisibility.release()
        windowState.controlIsland.tabInfo.release()
    }

    func dismissFloatingTabs() {
        let wasLatched = floatingVisibility.isLatched
        floatingVisibility.dismiss()
        windowState.controlIsland.tabInfo.dismiss()
        if wasLatched {
            latchEnded?()
        }
    }

    var spaceToReveal: Space.ID?

    /// The window shows another space: a held reveal ends, and islands latched open stay
    /// latched for the new space's islands.
    func floatingSpaceChanged() {
        let shouldReveal = spaceToReveal == windowState.activeSpaceID || floatingVisibility.isLatched
        spaceToReveal = nil
        dismissFloatingTabs()
        if shouldReveal {
            toggleFloatingTabs()
        }
    }

    func openFocusedFloatingTab() {
        guard let tab = floatingTabs.first(where: { $0.id == focusedFloatingTabID }) else { return }
        openFloatingTab(tab)
    }

    func closeFloatingTab(_ tab: Tab) {
        tabManager.closeTab(tab)
    }

    func toggleFloatingTabs() {
        guard !windowState.isSpaceLocked else { return }
        floatingVisibility.toggle()
        focusedFloatingTabID = windowState.activeTabID ?? floatingTabs.first?.id
        if !floatingVisibility.isLatched {
            latchEnded?()
        }
    }

    func openFloatingTab(_ tab: Tab) {
        floatingVisibility.dismiss()
        tabManager.setActiveTab(tab, in: windowState)
    }

    /// Reveals the layer with `tab`'s card in front.
    func showFloatingPlace(of tab: Tab) {
        if !floatingVisibility.isRevealed {
            toggleFloatingTabs()
        }
        focusedFloatingTabID = tab.id
    }

    enum Layout {
        /// Stands in for the window while a placement is chosen before the window has a size.
        static let nominalFloatingArea = CGRect(x: 0, y: 0, width: 1_280, height: 800)
    }

    // MARK: - Initialization

    init(tabManager: TabManager, windowState: WindowState, pagePool: WebPagePool) {
        self.tabManager = tabManager
        self.windowState = windowState
        self.pagePool = pagePool
    }
}
