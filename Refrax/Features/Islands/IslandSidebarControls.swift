import SwiftUI

/// The rail's controls that come and go with their subject, in the sidebar's title bar: Now
/// Playing while a tab plays sound, the extensions' buttons while an extension has one, and
/// the update badge while an update waits for a restart.
struct SidebarStatusControls: View {
    @Environment(WindowState.self) private var windowState
    @Environment(AppUpdateManager.self) private var updates
    @Environment(MediaControlsManager.self) private var mediaControls
    @Environment(ExtensionManager.self) private var extensions
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsNowPlaying = false
    @State private var showsExtensions = false
    @State private var showsUpdate = false
    @State private var extensionsFrame = CGRect.zero

    private enum Layout {
        static let dotSize: CGFloat = 6
    }

    private var updateIsReady: Bool {
        if case .readyToInstall = updates.phase {
            true
        } else {
            false
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if mediaControls.hasActiveMedia {
                nowPlaying
            }
            if extensions.hasActions(in: windowState.activeTab) {
                extensionsButton
            }
            if updateIsReady {
                updateButton
            }
        }
        // On the row: Restart Now moves the update past ready, which takes the badge away
        // while the sheet shows its progress.
        .sheet(isPresented: $showsUpdate) {
            UpdateAvailableView()
        }
        .sidebarPresentation("nowPlaying", isPresented: showsNowPlaying)
        .sidebarPresentation("extensions", isPresented: showsExtensions)
        .sidebarPresentation("update", isPresented: showsUpdate)
    }

    private var nowPlaying: some View {
        let symbol = ControlIslandNowPlaying.symbol(for: mediaControls.activeSections)
        return SidebarControlButton(title: "Now Playing", help: "Now Playing · ⌃M mutes this tab") {
            showsNowPlaying.toggle()
        } label: {
            Image(systemName: symbol)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .animation(reduceMotion ? nil : .default, value: symbol)
        }
        .popover(isPresented: $showsNowPlaying, arrowEdge: .bottom) {
            ControlIslandNowPlaying(isPresented: $showsNowPlaying)
                .readablePopoverBackground()
        }
    }

    private var extensionsButton: some View {
        let showsDot = extensions.hasUnreadActionBadge(in: windowState.activeTab)
        return SidebarControlButton(title: "Extensions", help: "Extensions") {
            showsExtensions.toggle()
        } label: {
            Image(systemName: ControlIslandItem.extensions.symbol)
                .overlay(alignment: .topTrailing) {
                    if showsDot {
                        Circle()
                            .fill(Color.appAccentColor)
                            .frame(width: Layout.dotSize, height: Layout.dotSize)
                            .offset(x: Layout.dotSize / 2, y: -Layout.dotSize / 2)
                    }
                }
        }
        .accessibilityValue(showsDot ? "New badge" : "")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { extensionsFrame = $0 }
        .popover(isPresented: $showsExtensions, arrowEdge: .bottom) {
            ControlIslandExtensions(isPresented: $showsExtensions, anchor: extensionsFrame)
                .readablePopoverBackground()
        }
    }

    private var updateButton: some View {
        SidebarControlButton(title: ControlIslandItem.updates.title, help: "Update ready · Restart to install") {
            showsUpdate = true
        } label: {
            Image(systemName: ControlIslandItem.updates.symbol)
                .foregroundStyle(appearsActive ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
        }
    }
}

/// The page card's options for the current page beside the sidebar's address: sharing,
/// zoom, Shields, site settings and cookies, as the rail's page card offers them.
struct SidebarPageOptions: View {
    @Environment(WindowState.self) private var windowState
    @Environment(TabManager.self) private var tabs
    @Environment(IslandController.self) private var islands
    @Environment(TabCanvasManager.self) private var canvas
    @State private var showsOptions = false
    @State private var showsWebpageSettings = false
    @State private var showsSiteCookies = false

    private var tab: Tab? {
        windowState.focusedPage?.tab ?? windowState.activeTab
    }

    var body: some View {
        if let tab {
            let url = tab.activePage.url
            let domain = url.safeDisplayDomain
            SidebarControlButton(title: "Page options", help: "Page options") {
                showsOptions = true
            } label: {
                Image(systemName: "ellipsis")
            }
            // Popovers attached only while shown, as on the page card.
            .if(showsOptions) { view in
                view.popover(isPresented: $showsOptions, arrowEdge: .bottom) {
                    PageCardOptionsPopover(
                        tab: tab,
                        area: islands.bounds,
                        dismiss: { showsOptions = false },
                        onWebpageSettings: { showsWebpageSettings = true },
                        onShowCookies: { showsSiteCookies = true },
                    )
                    .readablePopoverBackground()
                }
            }
            .if(showsWebpageSettings) { view in
                view.popover(isPresented: $showsWebpageSettings, arrowEdge: .bottom) {
                    WebpageSettingsPopover(domain: domain, origin: WebOrigin(url: url))
                        .readablePopoverBackground()
                }
            }
            .sheet(isPresented: $showsSiteCookies) {
                if let dataStore = tabs.pagePool.existingPage(for: tab.activePage)?.websiteDataStore {
                    SiteCookiesView(domain: domain, dataStore: dataStore)
                }
            }
            // The click that closes the menu stays with the menu, as on the page card.
            .onChange(of: showsMenu) { _, presented in
                windowState.controlIsland.tabInfo.isMenuPresented = presented
                canvas.menuTabID = presented ? tab.id : nil
            }
            .onDisappear {
                if showsMenu {
                    windowState.controlIsland.tabInfo.isMenuPresented = false
                    canvas.menuTabID = nil
                }
            }
            .sidebarPresentation("pageOptions", isPresented: showsMenu)
            .sidebarPresentation("siteCookies", isPresented: showsSiteCookies)
        }
    }

    private var showsMenu: Bool {
        showsOptions || showsWebpageSettings
    }
}

/// One small square button in the sidebar's chrome.
///
/// Out of the key-view loop: a focusable view that comes and goes beside the window's
/// AppKit views makes SwiftUI rebuild that loop, a walk that can spin.
struct SidebarControlButton<Label: View>: View {
    let title: String
    let help: String
    let action: () -> Void
    @ViewBuilder let label: Label

    static var size: CGSize {
        CGSize(width: 28, height: 24)
    }

    var body: some View {
        Button(action: action) {
            label
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: Self.size.width, height: Self.size.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(help)
        .accessibilityLabel(title)
    }
}

/// Keeps the sidebar on screen while `name` is open.
private struct SidebarPresentation: ViewModifier {
    let name: String
    let isPresented: Bool
    @Environment(IslandController.self) private var islands

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, presented in
                islands.setSidebarPresentation(name, isPresented: presented)
            }
            .onDisappear {
                islands.setSidebarPresentation(name, isPresented: false)
            }
    }
}

extension View {
    fileprivate func sidebarPresentation(_ name: String, isPresented: Bool) -> some View {
        modifier(SidebarPresentation(name: name, isPresented: isPresented))
    }
}
