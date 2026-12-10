import AppKit
import SwiftUI

/// The window's page, live, with the tabs around it named at its edges while the reveal key
/// is held.
///
/// The page stays where it is and keeps drawing while the key is down: the islands appear
/// over it, and each edge names the tab a step that way reaches, or the island a step crosses
/// to. A step switches the page in place, as a click on its row would.
struct WindowPageView: View {
    @Environment(IslandController.self) private var islands
    @Environment(TabCanvasManager.self) private var canvas
    @Environment(WindowState.self) private var windowState
    @Environment(WebPagePool.self) private var pagePool

    /// The part of the view the window shows, in its coordinates: the labels sit inside it.
    @State private var visible: CGRect = .zero
    @State private var pageFrame: CGRect = .zero

    private enum Layout {
        static let labelFade: TimeInterval = 0.12
        /// How far a direction label sits inside the page's edge.
        static let labelInset: CGFloat = 20
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                background
                if let tab = windowState.activeTab {
                    livePage(tab, size: geometry.size)
                }
                ZStack {
                    if canvas.isMomentaryNavigation {
                        directionLabels(size: geometry.size)
                    }
                }
                .animation(.easeOut(duration: Layout.labelFade), value: canvas.isMomentaryNavigation)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .coordinateSpace(name: "windowPage")
        .clipped()
        .background {
            WindowVisibleRectReader { rect in
                visible = rect
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { pageFrame = $0 }
        .onChange(of: pageFrame) { reportViewport() }
        .onChange(of: visible) { reportViewport() }
        .onChange(of: canvas.isMomentaryNavigation) { _, held in
            guard held else {
                islands.leaveEdges()
                return
            }
            // The page stays live while it renders, so the reveal waits on nothing; the render
            // keeps its row's preview current for after a step away.
            if let tab = windowState.activeTab {
                Task(name: "Capture the page on reveal") { await islands.refreshSnapshot(of: tab, force: false) }
            }
        }
    }

    private func reportViewport() {
        islands.updateViewport(visible.offsetBy(dx: pageFrame.minX, dy: pageFrame.minY))
    }

    private var background: some View {
        Color(nsColor: .windowBackgroundColor)
            .overlay(windowState.controlIslandTint)
            .ignoresSafeArea()
    }

    private func livePage(_ tab: Tab, size: CGSize) -> some View {
        UnifiedContentView(tab: tab)
            .id(tab.id)
            .frame(width: size.width, height: size.height)
            // A page that has finished loading on screen is captured, so its row's preview and
            // its card show a picture of it, in this session and the next.
            .task(id: LoadKey(tabID: tab.id, isLoading: pagePool.shownPage(for: tab.activePage)?.isLoading ?? true)) {
                guard pagePool.existingPage(for: tab.activePage)?.isLoading == false else { return }
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                await islands.refreshSnapshot(of: tab, force: false)
            }
    }

    /// The names of the tabs in each direction, each just inside the page's edge on that side.
    private func directionLabels(size: CGSize) -> some View {
        ZStack {
            ForEach(TableDirection.allCases, id: \.self) { direction in
                if let label = label(toward: direction) {
                    DirectionLabel(
                        direction: direction, text: label.text, crosses: label.crosses,
                        isArmed: label.crosses && islands.armedCrossing?.direction == direction,
                    ) {
                        islands.step(direction, atOnce: true)
                    }
                    // The label's frame in the window's content: a click with the reveal key
                    // down is a secondary click, which the layer's monitor sends here by frame.
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("windowPage")) } action: { labelFrame in
                        islands.directionLabelFrames[direction] = labelFrame.offsetBy(dx: pageFrame.minX, dy: pageFrame.minY)
                    }
                    .onDisappear { islands.directionLabelFrames[direction] = nil }
                    .padding(Layout.labelInset)
                    .frame(width: visible.width, height: visible.height, alignment: direction.alignment)
                    .position(x: visible.midX, y: visible.midY)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .transition(.opacity)
    }

    private func label(toward direction: TableDirection) -> (text: String, crosses: Bool)? {
        if let tab = islands.destination(toward: direction) {
            return (tab.displayTitle, false)
        }
        if let island = islands.island(toward: direction) {
            return (island.title, true)
        }
        return nil
    }
}

private extension TableDirection {
    /// Where a label for this direction sits on the page.
    var alignment: Alignment {
        switch self {
        case .left: .leading
        case .right: .trailing
        case .up: .top
        case .down: .bottom
        }
    }
}

/// The name of the tab a direction leads to, with its chevron; an island's name when the
/// direction crosses to it, lit once its edge has been pushed and the next push will cross.
/// A click goes that way, as a scroll would.
private struct DirectionLabel: View {
    let direction: TableDirection
    let text: String
    let crosses: Bool
    let isArmed: Bool
    let action: () -> Void

    private var symbol: String {
        switch direction {
        case .left: crosses ? "chevron.left.2" : "chevron.left"
        case .right: crosses ? "chevron.right.2" : "chevron.right"
        case .up: crosses ? "chevron.up.2" : "chevron.up"
        case .down: crosses ? "chevron.down.2" : "chevron.down"
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if direction == .left || direction == .up {
                    Image(systemName: symbol)
                }
                Text(text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if direction == .right || direction == .down {
                    Image(systemName: symbol)
                }
            }
            .font(.body.weight(.medium))
            .foregroundStyle(isArmed ? AnyShapeStyle(Color.appAccentColor) : AnyShapeStyle(.primary))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule())
        .animation(.easeOut(duration: 0.15), value: isArmed)
        .frame(maxWidth: direction == .left || direction == .right ? 220 : 420)
        .help(crosses ? "Cross to \(text)" : "Step \(direction.rawValue) to \(text)")
        .accessibilityLabel("\(direction.rawValue): \(text)")
    }
}

/// Reports the part of its frame the window shows, in its own top-left coordinates: the page
/// view runs past the window's edges, and the labels sit inside what the window shows.
private struct WindowVisibleRectReader: NSViewRepresentable {
    let onChange: (CGRect) -> Void

    func makeNSView(context _: Context) -> WindowVisibleRectView {
        let view = WindowVisibleRectView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: WindowVisibleRectView, context _: Context) {
        view.onChange = onChange
    }
}

private final class WindowVisibleRectView: NSView {
    var onChange: ((CGRect) -> Void)?
    private var reported: CGRect = .null

    override var isFlipped: Bool {
        true
    }

    override func layout() {
        super.layout()
        report()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        report()
    }

    private func report() {
        guard let content = window?.contentView else { return }
        let visible = convert(convert(bounds, to: content).intersection(content.bounds), from: content)
        guard visible != reported else { return }
        reported = visible
        // Layout runs inside SwiftUI's update; the state it feeds changes on the next turn.
        DispatchQueue.main.async { [self] in onChange?(visible) }
    }
}

/// What decides when a page is captured after loading.
private struct LoadKey: Equatable {
    var tabID: UUID
    var isLoading: Bool
}
