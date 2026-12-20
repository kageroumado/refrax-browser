import CoreGraphics
import Foundation

/// Where each island stands in the sidebar: one under another in the tab list's order, each
/// its header and then all its rows, the column scrolled by `scroll`.
///
/// ``IslandSidebar`` lays its islands out with the same numbers, so the frames here are the
/// frames on screen: drops, previews and the keyboard read them as they read a floating
/// island's.
nonisolated struct IslandSidebarLayout {
    struct Item {
        let id: UUID
        /// The room the island's header takes above its rows.
        let headerReserve: CGFloat
        /// The island's rows with their padding.
        let rowsHeight: CGFloat
    }

    /// The room above the first island and under the last.
    static let inset: CGFloat = 4
    /// The room between one island's rows and the next island's header.
    static let islandGap: CGFloat = 10

    /// Each island's rows, in the layer: under its header, the column's width.
    let frames: [UUID: CGRect]
    /// The column's content height, every island in it.
    let contentHeight: CGFloat

    init(items: [Item], viewport: CGRect, scroll: CGFloat) {
        var frames: [UUID: CGRect] = [:]
        var y = Self.inset
        for (index, item) in items.enumerated() {
            if index > 0 {
                y += Self.islandGap
            }
            y += item.headerReserve
            frames[item.id] = CGRect(x: viewport.minX, y: viewport.minY - scroll + y, width: viewport.width, height: item.rowsHeight)
            y += item.rowsHeight
        }
        self.frames = frames
        self.contentHeight = y + Self.inset
    }
}
