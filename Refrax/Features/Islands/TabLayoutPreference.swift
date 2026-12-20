import CoreGraphics
import Foundation
import Observation

/// How a window shows its tabs: islands over the page, or one sidebar docked beside it.
nonisolated enum TabLayout: String, CaseIterable, Identifiable, Sendable {
    /// Each group an island of its own, placed anywhere over the page and shown with the
    /// reveal key or ⌘S.
    case islands
    /// Every island stacked in one column at the window's leading edge, the page beside it,
    /// with the address field above.
    case sidebar

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .islands: "Islands"
        case .sidebar: "Sidebar"
        }
    }
}

/// The tab layout this Mac uses, the sidebar's width, and whether the sidebar is put away,
/// shared by every browser window.
@MainActor
@Observable
final class TabLayoutPreference {
    static let shared = TabLayoutPreference(defaults: .standard)
    static let layoutKey = "tabs.layout"
    static let sidebarWidthKey = "sidebar.width"
    static let sidebarHiddenKey = "sidebar.hidden"
    static let widthRange: ClosedRange<CGFloat> = 220 ... 420
    static let defaultWidth: CGFloat = 272

    private(set) var layout: TabLayout
    private(set) var sidebarWidth: CGFloat
    /// The sidebar is put away with ⌘S: the page takes the window, and the reveal key brings
    /// the sidebar back over it while held.
    private(set) var isSidebarHidden: Bool
    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        self.layout = defaults?.string(forKey: Self.layoutKey).flatMap(TabLayout.init(rawValue:)) ?? .islands
        let width = defaults?.object(forKey: Self.sidebarWidthKey) as? Double
        self.sidebarWidth = width.map { CGFloat($0).clamped(to: Self.widthRange) } ?? Self.defaultWidth
        self.isSidebarHidden = defaults?.bool(forKey: Self.sidebarHiddenKey) ?? false
    }

    var usesSidebar: Bool {
        layout == .sidebar
    }

    func setLayout(_ layout: TabLayout) {
        guard self.layout != layout else { return }
        self.layout = layout
        defaults?.set(layout.rawValue, forKey: Self.layoutKey)
    }

    /// Sets the width as the edge is dragged; `persisting` keeps it once the drag ends.
    func setSidebarWidth(_ width: CGFloat, persisting: Bool = true) {
        let width = width.clamped(to: Self.widthRange)
        if sidebarWidth != width {
            sidebarWidth = width
        }
        if persisting {
            defaults?.set(Double(width), forKey: Self.sidebarWidthKey)
        }
    }

    func setSidebarHidden(_ hidden: Bool) {
        guard isSidebarHidden != hidden else { return }
        isSidebarHidden = hidden
        defaults?.set(hidden, forKey: Self.sidebarHiddenKey)
    }
}
