import AppKit
import SwiftUI

/// An island's header: its icon and its name, each opening the island's editor (the name
/// with a double-click), then the pin, the menu and the plus, in rounded glass above the
/// island. The favorites island's name and star are fixed, and it has no plus: a tab joins
/// it by being favorited; as an icon rail it has no header at all. It shows while the pointer is on or near the island, while its controls are in
/// use, and while it is moved; it is laid out always.
struct IslandHeader: View {
    let island: Island

    @Environment(IslandController.self) private var islands
    @Environment(WindowState.self) private var windowState
    @State private var isRenaming = false
    @State private var draftName = ""
    @State private var editAfterMenu = false
    @State private var isEditing = false
    /// The menu button's bounds in the browser glass layer.
    @State private var menuButtonFrame: CGRect = .zero

    private enum Layout {
        /// From the header's edge to the name's ink.
        static let leadingInset: CGFloat = 14
        /// From the last glyph's box to the header's edge: with the glyph's own inset in its
        /// box, the same as the name's.
        static let trailingInset: CGFloat = 8
        /// The system's weights: the name a touch above a row's title, the glyphs regular.
        static let titleSize: CGFloat = 13
        static let glyphSize: CGFloat = 12
        static let controlSize = IslandGeometry.headerControlSize
        static let controlSpacing: CGFloat = 4
        static let fade: TimeInterval = 0.15
        /// Pulls the icon's 24-pt box toward the header's edge, so its glyph sits where the
        /// name's ink would.
        static let iconLeadingOffset: CGFloat = -8
    }

    private var isShown: Bool {
        islands.showsHeader(of: island.id)
    }

    var body: some View {
        Group {
            if island.placement.iconsOnly {
                menuButton
                    .help(island.title)
            } else {
                fullHeader
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(IslandHeaderSurface(islandID: island.id, docked: islands.usesSidebar, tint: windowState.controlIslandTint))
        .opacity(isShown ? 1 : 0)
        .allowsHitTesting(isShown)
        .animation(.easeOut(duration: Layout.fade), value: isShown)
        .onChange(of: islands.renameRequest, initial: true) { _, requested in
            if requested == island.id {
                islands.renameRequest = nil
                beginRename()
            }
        }
        .popover(isPresented: $isEditing, arrowEdge: .bottom) {
            IslandEditor(islandID: island.id)
        }
        .onChange(of: isEditing) { _, editing in
            islands.holdControls(island.id, editing)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel("\(island.title) header")
        .accessibilityAction(named: "Edit Island") { beginEdit() }
    }

    /// The group's icon, tinted with its color: a click opens the island's editor.
    @ViewBuilder
    private var iconButton: some View {
        if let icon = island.iconName {
            Button {
                beginEdit()
            } label: {
                Group {
                    if IslandAppearance.isEmoji(icon) {
                        Text(icon)
                            .font(.system(size: Layout.titleSize))
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: Layout.glyphSize))
                            .foregroundStyle(islands.color(of: island))
                    }
                }
                .frame(width: Layout.controlSize, height: Layout.controlSize)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.default)
            // The favorites island's star is its mark, with nothing to edit behind it.
            .allowsHitTesting(!island.isFavorites)
            .help(island.isFavorites ? "" : "Edit name, icon, and color")
            .accessibilityLabel(island.isFavorites ? island.title : "Edit \(island.title)")
            // A control that comes and goes stays out of the key-view loop: SwiftUI rebuilding
            // that loop beside the page's views can spin forever.
            .focusable(false)
        }
    }

    private var fullHeader: some View {
        HStack(spacing: Layout.controlSpacing) {
            iconButton
                .padding(.leading, island.iconName == nil ? 0 : Layout.iconLeadingOffset)
            if isRenaming || islands.renameRequest == island.id {
                IslandNameField(text: $draftName, fontSize: Layout.titleSize, onCommit: commitRename, onCancel: endRename)
            } else {
                Text(island.title)
                    .font(.system(size: Layout.titleSize))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    // The name, icon, and color are edited together, the name in the editor's field.
                    .onTapGesture(count: 2) { beginEdit() }
                    .contextMenu {
                        if !island.isFavorites {
                            Button("Edit Island…") { beginEdit() }
                        }
                    }
            }
            Spacer(minLength: 8)
            if !islands.usesSidebar {
                pinButton
            }
            menuButton
            if !island.isFavorites {
                newTabButton
            }
        }
        .padding(.leading, Layout.leadingInset)
        .padding(.trailing, Layout.trailingInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pinButton: some View {
        Button {
            islands.togglePin(island.id)
        } label: {
            Image(systemName: island.placement.isPinned ? "eye.fill" : "eye")
                .font(.system(size: Layout.glyphSize))
                .foregroundStyle(island.placement.isPinned ? AnyShapeStyle(Color.appAccentColor) : AnyShapeStyle(.secondary))
                .frame(width: Layout.controlSize, height: Layout.controlSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.default)
        .help(island.placement.isPinned ? "Kept on screen" : "Keep on screen")
        .accessibilityLabel("Keep on Screen")
        .accessibilityAddTraits(island.placement.isPinned ? .isSelected : [])
    }

    private var menuButton: some View {
        Button {
            showMenu()
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: Layout.glyphSize))
                .foregroundStyle(.secondary)
                .frame(width: Layout.controlSize, height: Layout.controlSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.default)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("islands")) } action: { menuButtonFrame = $0 }
        .help("Show island options")
        .accessibilityLabel("Island options")
    }

    /// The most frequent action, at the end: a page opened from here is a new tab in this island.
    private var newTabButton: some View {
        Button {
            islands.addTab(to: island.id)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: Layout.glyphSize))
                .foregroundStyle(.primary)
                .frame(width: Layout.controlSize, height: Layout.controlSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.default)
        .help("New tab in \(island.title)")
        .accessibilityLabel("New tab in \(island.title)")
    }

    /// An AppKit menu anchored to the island header in the browser window:
    /// the header stays while it tracks.
    private func showMenu() {
        guard let content = windowState.window?.contentView else { return }
        editAfterMenu = false
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, to menu: NSMenu, state: NSControl.StateValue = .off, _ execute: @escaping @MainActor () -> Void) {
            let target = MenuActionTarget(execute)
            let item = NSMenuItem(title: title, action: #selector(MenuActionTarget.performAction(_:)), keyEquivalent: "")
            item.target = target
            item.representedObject = target
            item.state = state
            menu.addItem(item)
        }
        let id = island.id
        // Docked in the sidebar, an island has no place or shape of its own to choose.
        let floats = !islands.usesSidebar
        if floats {
            add(islands.state.automaticallyArranged ? "Use Free Island Placement" : "Arrange All Islands Along Left Edge", to: menu) {
                if islands.state.automaticallyArranged {
                    islands.useFreePlacement()
                } else {
                    islands.arrangeAutomatically()
                }
            }
        }
        if !island.isFavorites {
            add("New Tab in \(island.title)", to: menu) { islands.addTab(to: id) }
        }
        if floats {
            add(island.placement.iconsOnly ? "Show Titles" : "Show as Icon Rail", to: menu) { islands.toggleIconsOnly(id) }
            add("Keep on Screen", to: menu, state: island.placement.isPinned ? .on : .off) { islands.togglePin(id) }
        }
        let only = NSMenu(title: "Show Only")
        add("All Tabs", to: only, state: islands.filter == nil ? .on : .off) { islands.setFilter(nil) }
        only.addItem(.separator())
        for filter in IslandFilter.allCases {
            add(filter.title, to: only, state: islands.filter == filter ? .on : .off) { islands.setFilter(filter) }
        }
        let onlyItem = NSMenuItem(title: "Show Only", action: nil, keyEquivalent: "")
        onlyItem.submenu = only
        menu.addItem(onlyItem)
        if island.isFavorites {
            menu.addItem(.separator())
            add("All Favorites", to: menu) { windowState.showDetailTray(.favorites) }
        } else {
            add("Edit Island…", to: menu) { editAfterMenu = true }
        }
        if island.kind == .group {
            let parents = islands.islands.filter { islands.canNest(id, in: $0.id) }
            if !parents.isEmpty {
                let inside = NSMenu(title: "Put Inside")
                for parent in parents {
                    add(parent.title, to: inside) { islands.nest(id, in: parent.id) }
                }
                let insideItem = NSMenuItem(title: "Put Inside", action: nil, keyEquivalent: "")
                insideItem.submenu = inside
                menu.addItem(insideItem)
            }
        }
        if !island.isFavorites {
            menu.addItem(.separator())
            add("Close All Tabs in Island", to: menu) { islands.closeAll(in: id) }
        }
        if island.kind == .group {
            add("Ungroup Island", to: menu) { islands.dissolve(id) }
        }
        menu.addItem(.separator())
        add("Show Archive", to: menu) { windowState.showDetailTray(.archive) }
        // Convert the top-down glass layer coordinates to AppKit's content coordinates.
        let point = NSPoint(x: menuButtonFrame.maxX - menu.size.width, y: content.bounds.height - menuButtonFrame.maxY - 2)
        islands.holdControls(id, true)
        // Complete the button action before entering AppKit's menu tracking loop.
        DispatchQueue.main.async {
            if content.window != nil {
                menu.popUp(positioning: nil, at: point, in: content)
            }
            islands.holdControls(id, false)
            if editAfterMenu {
                editAfterMenu = false
                beginEdit()
            }
        }
    }

    /// Opens the editor of the island's name, icon, and color, anchored to its header.
    private func beginEdit() {
        guard !island.isFavorites else { return }
        if island.placement.iconsOnly {
            islands.setIconsOnly(false, for: island.id)
        }
        isEditing = true
    }

    private func beginRename() {
        if island.placement.iconsOnly {
            islands.setIconsOnly(false, for: island.id)
        }
        (windowState.window as? RefraxWindow)?.lockedFirstResponder = nil
        draftName = island.title
        isRenaming = true
        islands.holdControls(island.id, true)
    }

    private func commitRename() {
        guard isRenaming else { return }
        islands.rename(island.id, to: draftName)
        endRename()
    }

    private func endRename() {
        isRenaming = false
        islands.holdControls(island.id, false)
    }
}

/// An island's header surface: rounded glass that moves the island, over the page; in the
/// sidebar, the sidebar's own background, where the island stays in its place.
private struct IslandHeaderSurface: ViewModifier {
    let islandID: UUID
    let docked: Bool
    let tint: Color

    func body(content: Content) -> some View {
        if docked {
            content
        } else {
            content
                .background {
                    IslandDragSurface(islandID: islandID)
                }
                .windowGlassSurface(tint: tint)
        }
    }
}
