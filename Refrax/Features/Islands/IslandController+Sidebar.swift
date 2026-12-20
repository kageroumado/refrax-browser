import CoreGraphics
import Foundation

/// The islands docked in the sidebar: one column at the window's leading edge, the page
/// beside it, every island under the one before with its header shown.
extension IslandController {
    /// The window shows its islands in the sidebar.
    var usesSidebar: Bool {
        layoutPreference.usesSidebar
    }

    /// The sidebar is on screen: kept there, or brought over the page by the reveal key while
    /// it is put away, and kept for a row on its way or while one of its popovers is open.
    var showsSidebar: Bool {
        usesSidebar && !windowState.isSpaceLocked
            && (!layoutPreference.isSidebarHidden || isRevealed || draggedTabID != nil || !sidebarPresentations.isEmpty)
    }

    /// The sidebar takes its width from the page. Brought back by the reveal key it lies over
    /// the page instead, which keeps its layout.
    var sidebarIsDocked: Bool {
        usesSidebar && !layoutPreference.isSidebarHidden
    }

    /// The window's own lights stand in the sidebar's title bar, and stay while a locked
    /// space hides the docked sidebar.
    var showsWindowButtons: Bool {
        sidebarIsDocked || showsSidebar
    }

    /// The islands drawn over the page; in the sidebar they are drawn by the sidebar.
    var floatingIslands: [Island] {
        usesSidebar ? [] : visibleIslands
    }

    /// The islands' places in the sidebar's column, as scrolled now.
    var sidebarLayout: IslandSidebarLayout {
        let items = islands.map { island in
            IslandSidebarLayout.Item(
                id: island.id, headerReserve: IslandGeometry.sidebarHeaderHeight, rowsHeight: geometry(for: island).contentHeight(rows: island.rows.count),
            )
        }
        return IslandSidebarLayout(items: items, viewport: sidebarViewport, scroll: sidebarScroll)
    }

    /// What a row's preview opens beside: the island, or in the sidebar, whose islands run the
    /// window's height, the row itself at the sidebar's edge.
    func previewAnchor(of tabID: UUID, in island: Island) -> CGRect {
        guard usesSidebar, let row = windowRowFrame(of: tabID, in: island) else {
            return frame(of: island)
        }
        return CGRect(x: sidebarFrame.minX, y: row.y, width: sidebarFrame.width, height: row.height)
    }

    /// The island on screen under `point`, within `reach` of its rows. In the sidebar, the
    /// island whose slot in the column holds the point, within the part scrolled into view.
    func island(at point: CGPoint, reach: CGFloat) -> Island? {
        guard usesSidebar else {
            return visibleIslands.first { frame(of: $0).insetBy(dx: -reach, dy: -reach).contains(point) }
        }
        // Each island's slot runs from its header to halfway across the gaps around it, so a
        // row let go anywhere in the column joins an island.
        guard sidebarViewport.contains(point) else { return nil }
        let reach = IslandSidebarLayout.islandGap / 2 + IslandSidebarLayout.inset
        if let island = visibleIslands.first(where: { fullFrame(of: $0).insetBy(dx: 0, dy: -reach).contains(point) }) {
            return island
        }
        // Under the last island, the column's empty end takes the row after its last.
        return visibleIslands.last.flatMap { point.y > fullFrame(of: $0).maxY ? $0 : nil }
    }

    /// ⌘S in the sidebar layout: puts the sidebar away, or brings it back beside the page.
    func toggleSidebar() {
        layoutPreference.setSidebarHidden(!layoutPreference.isSidebarHidden)
        // A reveal latched open, by a filter or by browsing with the keyboard, ends either
        // way: put away, the sidebar goes with it; docked, the sidebar shows without it.
        if canvas.floatingVisibility.isLatched {
            canvas.dismissFloatingTabs()
        }
    }
}
