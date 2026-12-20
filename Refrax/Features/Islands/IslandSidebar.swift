import AppKit
import SwiftUI

/// The islands as one sidebar at the window's leading edge: the window's lights, the page's
/// address, then every island under the one before (its header, then its rows), and the
/// spaces at the bottom.
///
/// Docked, the sidebar stands on the window's background and the page sits beside it. Put
/// away with ⌘S, the reveal key brings it back over the page as glass until the key is let go.
///
/// The rows are the islands' own rows and the column is laid out with
/// ``IslandSidebarLayout``'s numbers, so a drag, a drop and the keyboard read the sidebar's
/// islands as they read floating ones.
struct IslandSidebar: View {
    let bounds: CGRect

    @Environment(IslandController.self) private var islands
    @Environment(WindowState.self) private var windowState
    @State private var instance = UUID()

    enum Layout {
        /// The row the window's lights stand in, the height of the window's title bar.
        static let titleBarHeight: CGFloat = 32
        static let horizontalInset: CGFloat = 8
        /// From the window's edge to the sidebar brought over the page.
        static let overlayInset: CGFloat = 8
        static let addressCornerRadius: CGFloat = 10
        static let addressBottomGap: CGFloat = 6
        static let footerHeight: CGFloat = 40
        static let resizeHandleWidth: CGFloat = 6
    }

    private var preference: TabLayoutPreference {
        islands.layoutPreference
    }

    /// The sidebar's frame in the layer: the window's full height docked, inset over the page.
    private var frame: CGRect {
        let width = preference.sidebarWidth
        if islands.sidebarIsDocked {
            return CGRect(x: 0, y: 0, width: width, height: bounds.height)
        }
        let inset = Layout.overlayInset
        return CGRect(x: inset, y: inset, width: width, height: max(0, bounds.height - 2 * inset))
    }

    var body: some View {
        let frame = self.frame
        let docked = islands.sidebarIsDocked
        VStack(spacing: 0) {
            SidebarTitleBar()
            SidebarAddressField()
                .padding(.horizontal, Layout.horizontalInset)
                .padding(.bottom, Layout.addressBottomGap)
            if let filter = islands.filter {
                SidebarFilterBar(filter: filter)
                    .padding(.horizontal, Layout.horizontalInset)
            }
            SidebarIslandColumn()
            SidebarFooter()
                .frame(height: Layout.footerHeight)
                .padding(.horizontal, Layout.horizontalInset)
        }
        .frame(width: frame.width, height: frame.height)
        // Glass on the content itself, as on the islands: inside the layer's glass container,
        // glass on a background view is drawn over the rows. Identity glass while docked keeps
        // the view's structure, and its scroll position, the same across the toggle.
        .background(docked ? Color.clear : windowState.controlIslandTint, in: WindowCorner.concentric)
        .glassEffect(docked ? .identity : .regular, in: WindowCorner.concentric)
        .overlay(alignment: .trailing) {
            if docked {
                SidebarResizeHandle()
                    .frame(width: Layout.resizeHandleWidth)
            }
        }
        .offset(x: frame.minX, y: frame.minY)
        .onChange(of: frame, initial: true) { _, frame in
            islands.updateSidebar(frame: frame, viewport: islands.sidebarViewport)
        }
        .onAppear {
            islands.sidebarOwner = instance
            // The column comes back scrolled to its top.
            islands.sidebarScroll = 0
        }
        .onDisappear {
            guard islands.sidebarOwner == instance else { return }
            islands.sidebarOwner = nil
            islands.sidebarScroll = 0
            islands.updateSidebar(frame: .zero, viewport: .zero)
            // ⌘L and extension popups unfold from the address field only while it is shown;
            // the rail sets its own anchor once the layout is islands.
            if islands.usesSidebar {
                windowState.pageCardFrame = .zero
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
        .accessibilityIdentifier("sidebar")
    }
}

// MARK: - Title Bar

/// The row the window's own lights stand in: it moves the window, holds the rail's controls
/// that come and go with their subject, and its last button puts the sidebar away, or docks
/// it again while it is over the page.
private struct SidebarTitleBar: View {
    @Environment(IslandController.self) private var islands

    var body: some View {
        let docked = islands.sidebarIsDocked
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            SidebarStatusControls()
            SidebarControlButton(
                title: docked ? "Hide Sidebar" : "Keep Sidebar Open",
                help: docked ? "Hide Sidebar (⌘S)" : "Keep Sidebar Open (⌘S)",
            ) {
                islands.toggleSidebar()
            } label: {
                Image(systemName: docked ? "sidebar.left" : "pin")
            }
        }
        .padding(.horizontal, IslandSidebar.Layout.horizontalInset)
        .frame(height: IslandSidebar.Layout.titleBarHeight)
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }
}

// MARK: - Address

/// The current page's back, forward, address, and reload, as Glimpse windows have them, and
/// the page card's options beside them. A click on the address opens the lens on it,
/// unfolding from the field.
private struct SidebarAddressField: View {
    @Environment(WindowState.self) private var windowState

    var body: some View {
        HStack(spacing: 2) {
            PageAddressField(webPage: windowState.activeWebPage, onEdit: { windowState.editAddress() })
                .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: IslandSidebar.Layout.addressCornerRadius))
                // ⌘L and a click on the address unfold the lens from here.
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("islands")) } action: { frame in
                    windowState.pageCardFrame = frame
                }
            SidebarPageOptions()
        }
    }
}

// MARK: - Filter

/// The quick filter in force, with the way back to every tab.
private struct SidebarFilterBar: View {
    let filter: IslandFilter

    @Environment(IslandController.self) private var islands

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease")
                .foregroundStyle(Color.appAccentColor)
            Text(filter.title)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button("Show All") { islands.setFilter(nil) }
                .buttonStyle(.plain)
                .foregroundStyle(Color.appAccentColor)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(Color.appAccentColor.opacity(0.1), in: .rect(cornerRadius: 8))
        .padding(.bottom, 4)
    }
}

// MARK: - Islands

/// Every island in one scrolling column. Its frame and scroll are the controller's, which
/// places each island's rows from them.
private struct SidebarIslandColumn: View {
    @Environment(IslandController.self) private var islands
    @Environment(WindowState.self) private var windowState
    @State private var position = ScrollPosition(edge: .top)
    /// A row to bring into sight once it is in the column and the column has its frame:
    /// a new tab made current before the islands rebuild, or the current row at launch.
    @State private var pendingReveal: UUID?

    private enum Layout {
        /// How far the column moves each step while a row is held at its edge.
        static let autoscrollStep: CGFloat = 14
        static let autoscrollInterval: Duration = .milliseconds(16)
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: IslandSidebarLayout.islandGap) {
                ForEach(islands.visibleIslands) { island in
                    SidebarIsland(island: island)
                }
            }
            .padding(.vertical, IslandSidebarLayout.inset)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .scrollPosition($position)
        .scrollIndicators(.automatic)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
            islands.sidebarScroll = offset
            // A row held still over the column lands where the column now puts it.
            if let ghost = islands.rowGhost {
                islands.updateRowDrag(ghost.tabID, at: ghost.point)
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("islands")) } action: { viewport in
            islands.updateSidebar(frame: islands.sidebarFrame, viewport: viewport)
        }
        .onChange(of: windowState.activeTabID, initial: true) { _, id in
            if let id {
                reveal(id)
            }
        }
        .onChange(of: islands.keyboardCursorID) { _, id in
            if let id {
                reveal(id)
            }
        }
        .onChange(of: RevealReadiness(rows: shownRowCount, hasViewport: !islands.sidebarViewport.isEmpty)) {
            if let id = pendingReveal {
                reveal(id)
            }
        }
        .task(id: islands.draggedTabID) { await scrollDuringDrag() }
    }

    /// What a pending reveal waits for: the rows the column shows, and its frame.
    private struct RevealReadiness: Equatable {
        let rows: Int
        let hasViewport: Bool
    }

    private var shownRowCount: Int {
        islands.visibleIslands.reduce(0) { $0 + $1.rows.count }
    }

    /// Scrolls `tabID`'s row to the column's middle when it is out of sight; a row not in
    /// the column yet, or a column without its frame, waits in ``pendingReveal``.
    private func reveal(_ tabID: UUID) {
        guard !islands.sidebarViewport.isEmpty,
              let island = islands.visibleIslands.first(where: { $0.layout.row(of: tabID) != nil }),
              let index = island.layout.row(of: tabID) else {
            pendingReveal = tabID
            return
        }
        pendingReveal = nil
        guard islands.windowRowFrame(of: tabID, in: island) == nil else { return }
        let viewport = islands.sidebarViewport
        let frame = islands.frame(of: island)
        let row = islands.geometry(for: island).rowFrame(index)
        // The row's place in the column's content, unscrolled.
        let rowMid = frame.minY - viewport.minY + islands.sidebarScroll + row.midY
        scroll(to: rowMid - viewport.height / 2)
    }

    private func scroll(to y: CGFloat) {
        let viewport = islands.sidebarViewport
        let limit = max(0, islands.sidebarLayout.contentHeight - viewport.height)
        position.scrollTo(y: y.clamped(to: 0 ... limit))
    }

    /// While a row is held near the column's top or bottom edge, the column scrolls toward it.
    private func scrollDuringDrag() async {
        while !Task.isCancelled, islands.draggedTabID != nil {
            let viewport = islands.sidebarViewport
            if let point = islands.rowGhost?.point, point.x >= viewport.minX, point.x <= viewport.maxX {
                let reach = IslandGeometry.rowHeight
                if point.y >= viewport.minY, point.y < viewport.minY + reach {
                    scroll(to: islands.sidebarScroll - Layout.autoscrollStep)
                } else if point.y <= viewport.maxY, point.y > viewport.maxY - reach {
                    scroll(to: islands.sidebarScroll + Layout.autoscrollStep)
                }
            }
            try? await Task.sleep(for: Layout.autoscrollInterval)
        }
    }
}

/// An island in the sidebar: its header, then all its rows, at the heights
/// ``IslandSidebarLayout`` gives them.
private struct SidebarIsland: View {
    let island: Island

    @Environment(IslandController.self) private var islands

    var body: some View {
        let geometry = islands.geometry(for: island)
        VStack(alignment: .leading, spacing: 0) {
            IslandHeader(island: island)
                .frame(height: IslandGeometry.sidebarHeaderHeight)
            rows(geometry)
                .padding(.vertical, IslandGeometry.padding)
                .padding(.horizontal, geometry.horizontalPadding)
                .frame(maxWidth: .infinity)
                .frame(height: geometry.contentHeight(rows: island.rows.count), alignment: .top)
                .contentShape(Rectangle())
                // Links, files, text, and rows from other windows land on the row under the pointer.
                .onDrop(of: IslandPasteboard.dropTypes, delegate: IslandDropDelegate(islandID: island.id, islands: islands))
                .overlay(alignment: .topLeading) {
                    if let drop = islands.drop, drop.island == island.id, drop.joins == nil {
                        Capsule()
                            .fill(Color.appAccentColor)
                            .frame(height: IslandGeometry.insertionLineHeight)
                            .padding(.horizontal, geometry.horizontalPadding)
                            .offset(y: geometry.insertionLineY(drop.row))
                            .allowsHitTesting(false)
                    }
                }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(island.title), \(island.tabIDs.count) tabs")
        .accessibilityIdentifier("island-\(island.id.uuidString)")
    }

    private func rows(_ geometry: IslandGeometry) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(island.rows.enumerated()), id: \.element.id) { index, row in
                switch row {
                case let .tab(tabID):
                    if let tab = islands.tab(for: tabID) {
                        IslandTabRow(tab: tab, island: island, index: index, area: islands.bounds)
                            .frame(height: geometry.cellHeight)
                            .padding(.bottom, geometry.gap(after: index))
                    }
                case let .section(sectionID):
                    if let section = island.layout.section(sectionID) {
                        IslandSectionRow(section: section, island: island, index: index)
                            .frame(height: geometry.cellHeight)
                    }
                }
            }
        }
    }
}

// MARK: - Footer

/// The spaces, one icon each, and a new tab.
private struct SidebarFooter: View {
    @Environment(WindowState.self) private var windowState
    @Environment(SpaceManager.self) private var spaces
    @Environment(TabManager.self) private var tabs
    @Environment(TabSwitcherManager.self) private var tabSwitcher
    @Environment(TabCanvasManager.self) private var canvas
    @State private var showsSpaceManagement = false

    private enum Layout {
        static let buttonSize = CGSize(width: 28, height: 26)
        static let iconSize: CGFloat = 13
        static let selectionOpacity: Double = 0.12
    }

    var body: some View {
        // The space list is unobserved; its version counter tells the footer that spaces
        // were loaded, added, or removed.
        _ = tabs.state.tabListVersion
        return HStack(spacing: 2) {
            HStack(spacing: 2) {
                ForEach(spaces.spaces) { space in
                    spaceButton(space)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .clipped()
            .contextMenu { spaceMenu(for: nil) }
            footerButton("plus.square.on.square", help: "New Space") {
                windowState.controlIsland.spaceRequest = .create
            }
            footerButton("plus", help: "New Tab (⌘T)") {
                windowState.openCommandLens()
            }
        }
        .sheet(isPresented: $showsSpaceManagement) { SpaceManagementSheet() }
    }

    private func spaceButton(_ space: Space) -> some View {
        let selected = space.id == windowState.activeSpaceID
        return Button {
            guard !selected else { return }
            Task.immediate(name: "Switch space from the sidebar") {
                await spaces.show(space, in: windowState, canvas: canvas, tabSwitcher: tabSwitcher)
            }
        } label: {
            Group {
                if space.isEmoji {
                    Text(space.iconName)
                } else {
                    Image(systemName: space.symbolName)
                }
            }
            .font(.system(size: Layout.iconSize))
            .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .frame(width: Layout.buttonSize.width, height: Layout.buttonSize.height)
            .background(Color.primary.opacity(selected ? Layout.selectionOpacity : 0), in: .rect(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .contextMenu { spaceMenu(for: space) }
        .help(space.name)
        .accessibilityLabel("Space: \(space.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func footerButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: Layout.iconSize))
                .foregroundStyle(.secondary)
                .frame(width: Layout.buttonSize.width, height: Layout.buttonSize.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(help)
        .accessibilityLabel(help)
    }

    /// The verbs of `space`, or of the spaces as a whole on the empty track.
    private func spaceMenu(for space: Space?) -> some View {
        let actions = SpaceActions(
            space: space,
            tabs: tabs,
            onEdit: { windowState.controlIsland.spaceRequest = .edit($0) },
            onRemove: { windowState.controlIsland.spaceRequest = .remove($0) },
            onNewSpace: { windowState.controlIsland.spaceRequest = .create },
            onManageSpaces: { showsSpaceManagement = true },
        )
        return MenuTreeView(tree: MenuComposer.compose(actions.actions(), groupOrder: SpaceActions.groupOrder))
    }
}

// MARK: - Resizing

/// The sidebar's trailing edge: dragged, it sets the sidebar's width for every window.
private struct SidebarResizeHandle: View {
    @Environment(IslandController.self) private var islands

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .pointerStyle(.frameResize(position: .trailing))
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("islands"))
                    .onChanged { islands.layoutPreference.setSidebarWidth($0.location.x, persisting: false) }
                    .onEnded { islands.layoutPreference.setSidebarWidth($0.location.x) },
            )
            .accessibilityHidden(true)
    }
}
