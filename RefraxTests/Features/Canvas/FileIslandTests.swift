import Foundation
import Testing
@testable import Refrax

struct FileIslandTests {
    private let area = CGRect(x: 0, y: 0, width: 1_600, height: 1_000)

    // MARK: - Default placement

    @Test
    func `default placement is the bottom corner opposite the Control Island`() {
        let left = FileIslandLayout.defaultPlacement(oppositeOf: ControlIslandPlacement(x: 0, y: 0.2))
        #expect(left == ControlIslandPlacement(x: 1, y: 1))

        let right = FileIslandLayout.defaultPlacement(oppositeOf: ControlIslandPlacement(x: 1, y: 0.5))
        #expect(right == ControlIslandPlacement(x: 0, y: 1))

        let centered = FileIslandLayout.defaultPlacement(oppositeOf: ControlIslandPlacement(x: 0.5, y: 0))
        #expect(centered == ControlIslandPlacement(x: 0, y: 1))
    }

    @Test
    func `default placement sits in the window's bottom right corner inside the margin`() {
        let height = FileIslandLayout.height(downloads: 1, shelf: 2, showsDropCell: false)
        let frame = FileIslandLayout.defaultPlacement(oppositeOf: ControlIslandPlacement()).railFrame(in: area, height: height)
        #expect(frame.maxX == area.maxX - ControlIslandPlacement.margin)
        #expect(frame.maxY == area.maxY - ControlIslandPlacement.margin)
        #expect(frame.width == ControlIslandPlacement.railWidth)
        #expect(frame.height == height)
    }

    @Test
    func `the default placement is already snapped`() {
        let placement = FileIslandLayout.defaultPlacement(oppositeOf: ControlIslandPlacement())
        let height = FileIslandLayout.height(downloads: 0, shelf: 3, showsDropCell: false)
        #expect(placement.snapped(in: area, height: height) == placement)
    }

    // MARK: - Snapping

    @Test
    func `a release near the bottom edge and a side snaps to the corner`() {
        let height = FileIslandLayout.height(downloads: 2, shelf: 0, showsDropCell: false)
        var placement = ControlIslandPlacement()
        let origin = CGPoint(
            x: area.maxX - ControlIslandPlacement.margin - ControlIslandPlacement.railWidth - 20,
            y: area.maxY - ControlIslandPlacement.margin - height - 20,
        )
        placement.move(to: origin, in: area, height: height)
        #expect(placement.snapped(in: area, height: height) == ControlIslandPlacement(x: 1, y: 1))
    }

    @Test
    func `a release near the middle of the bottom edge snaps to its center`() {
        let height = FileIslandLayout.height(downloads: 0, shelf: 1, showsDropCell: false)
        var placement = ControlIslandPlacement()
        placement.move(to: CGPoint(x: area.midX - 30, y: area.maxY - height - 20), in: area, height: height)
        #expect(placement.snapped(in: area, height: height) == ControlIslandPlacement(x: 0.5, y: 1))
    }

    @Test
    func `a release away from every edge stays where it was put`() {
        let height = FileIslandLayout.height(downloads: 1, shelf: 1, showsDropCell: false)
        var placement = ControlIslandPlacement()
        placement.move(to: CGPoint(x: 400, y: 300), in: area, height: height)
        #expect(placement.snapped(in: area, height: height) == placement)
    }

    // MARK: - Height

    @Test
    func `height counts cells, the drop cell, the divider, the overflow row, and the grip`() {
        let empty = FileIslandLayout.height(downloads: 0, shelf: 0, showsDropCell: false)
        #expect(isClose(empty, ControlIslandPlacement.contentInset + ControlIslandPlacement.rowHeight + FileIslandLayout.gripHeight))

        let cell = FileIslandLayout.cellSize
        #expect(isClose(FileIslandLayout.height(downloads: 0, shelf: 0, showsDropCell: true), empty + cell))
        #expect(isClose(FileIslandLayout.height(downloads: 2, shelf: 0, showsDropCell: false), empty + cell * 2))
        #expect(isClose(FileIslandLayout.height(downloads: 1, shelf: 2, showsDropCell: false), empty + cell * 3 + ControlIslandPlacement.sectionGap))
    }

    @Test
    func `a short window shows fewer cells`() {
        #expect(FileIslandLayout.visibleLimit(in: area, showsDropCell: false) == FileIslandLayout.maximumVisibleItems)
        let short = CGRect(x: 0, y: 0, width: 800, height: 200)
        let limit = FileIslandLayout.visibleLimit(in: short, showsDropCell: false)
        #expect(limit < FileIslandLayout.maximumVisibleItems)
        let height = FileIslandLayout.height(downloads: limit, shelf: 0, showsDropCell: false) + ControlIslandPlacement.sectionGap
        #expect(height <= short.height - ControlIslandPlacement.margin * 2)
    }

    // MARK: - Allocation

    @Test
    func `downloads take the first cells and the shelf the rest`() {
        let allocation = FileIslandAllocation(downloads: 2, shelf: 6, limit: 5)
        #expect(allocation.downloads == 2)
        #expect(allocation.shelf == 3)
        #expect(allocation.hidden == 3)
    }

    @Test
    func `many downloads leave no room for the shelf`() {
        let allocation = FileIslandAllocation(downloads: 7, shelf: 2, limit: 5)
        #expect(allocation.downloads == 5)
        #expect(allocation.shelf == 0)
        #expect(allocation.hidden == 4)
    }

    @Test
    func `everything fits with nothing hidden`() {
        let allocation = FileIslandAllocation(downloads: 1, shelf: 1, limit: 5)
        #expect(allocation.hidden == 0)
    }

    // MARK: - Recent downloads

    @Test
    func `a finished download stays for an hour`() {
        let now = Date()
        #expect(FileIslandLayout.isRecent(now.addingTimeInterval(-59 * 60), now: now))
        #expect(!FileIslandLayout.isRecent(now.addingTimeInterval(-61 * 60), now: now))
    }

    // MARK: - Hiding at the edge

    @Test @MainActor
    func `the island hides at the edge by default, and the setting survives relaunch`() throws {
        let suite = "FileIslandTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let configuration = ControlIslandConfiguration(defaults: defaults)
        #expect(configuration.fileIslandHidesAtEdge)
        #expect(!configuration.hidesAtEdge)
        configuration.setFileIslandHidesAtEdge(false)
        #expect(!ControlIslandConfiguration(defaults: defaults).fileIslandHidesAtEdge)
    }

    @Test @MainActor
    func `an idle island hides past its edge and the pointer at that edge brings it back`() {
        let state = FileIslandState(defaults: nil)
        let island = CGRect(x: area.maxX - 8 - 36, y: 700, width: 36, height: 200)
        state.hitRegions = [island]
        state.hiddenEdge = .right
        state.revealStrip = ControlIslandPlacement.revealStrip(for: island, at: .right, in: area)
        #expect(!state.isHiddenAtEdge)

        state.tracksPointer(CGPoint(x: 200, y: 200))
        #expect(state.isHiddenAtEdge)

        state.hitRegions = []
        state.tracksPointer(CGPoint(x: area.maxX - 2, y: 800))
        #expect(!state.isHiddenAtEdge)
    }

    @Test @MainActor
    func `a download arriving brings a hidden island back`() {
        let state = FileIslandState(defaults: nil)
        state.hiddenEdge = .left
        state.tracksPointer(CGPoint(x: 800, y: 500))
        #expect(state.isHiddenAtEdge)
        state.holdAwake(for: FileIslandState.arrivalHold)
        #expect(!state.isHiddenAtEdge)
    }

    @Test @MainActor
    func `an island away from the side edges never hides`() {
        let state = FileIslandState(defaults: nil)
        state.tracksPointer(CGPoint(x: 800, y: 500))
        #expect(!state.isHiddenAtEdge)
        #expect(ControlIslandPlacement(x: 0.5, y: 1).horizontalEdge == nil)
    }

    // MARK: - Coupling under the rail

    private func rail(height: CGFloat, x: Double = 1) -> CGRect {
        ControlIslandPlacement(x: x, y: 0).railFrame(in: area, height: height)
    }

    @Test
    func `a coupled island sits a small gap under the rail, in its column`() {
        let rail = rail(height: 400)
        let fit = FileIslandCoupling.fit(below: rail, in: area, showsDropCell: false)
        #expect(fit == .full(limit: FileIslandLayout.maximumVisibleItems))
        let height = FileIslandLayout.height(downloads: 1, shelf: 2, showsDropCell: false)
        let frame = FileIslandCoupling.frame(for: fit, height: height, below: rail, in: area)
        #expect(frame.minY == rail.maxY + FileIslandCoupling.gap)
        #expect(frame.minX == rail.minX)
        #expect(frame.width == rail.width)
        #expect(!frame.intersects(rail))
    }

    @Test
    func `the coupled island follows the rail as it grows and never overlaps it`() {
        for railHeight in stride(from: CGFloat(200), through: 980, by: 26) {
            let rail = rail(height: railHeight)
            let fit = FileIslandCoupling.fit(below: rail, in: area, showsDropCell: false)
            let height: CGFloat = switch fit {
            case let .full(limit): FileIslandLayout.height(downloads: limit, shelf: 0, showsDropCell: false) + ControlIslandPlacement.sectionGap
            case .compact, .beside: FileIslandLayout.compactHeight
            }
            let frame = FileIslandCoupling.frame(for: fit, height: height, below: rail, in: area)
            #expect(!frame.intersects(rail), "rail \(railHeight): \(frame) overlaps \(rail)")
            #expect(frame.maxY <= area.maxY - ControlIslandPlacement.margin, "rail \(railHeight): \(frame) leaves the window")
            #expect(frame.minX >= area.minX + ControlIslandPlacement.margin)
        }
    }

    @Test
    func `a short window shows fewer files, then compacts, then puts the island beside the rail`() {
        let roomy = rail(height: 400)
        #expect(FileIslandCoupling.fit(below: roomy, in: area, showsDropCell: false) == .full(limit: 5))

        let fixed = FileIslandLayout.height(downloads: 0, shelf: 0, showsDropCell: false) + ControlIslandPlacement.sectionGap
        let twoCells = area.maxY - ControlIslandPlacement.margin - FileIslandCoupling.gap - fixed - FileIslandLayout.cellSize * 2
            - ControlIslandPlacement.margin - 1
        #expect(FileIslandCoupling.fit(below: rail(height: twoCells), in: area, showsDropCell: false) == .full(limit: 2))

        let compactRoom = area.height - ControlIslandPlacement.margin * 2 - FileIslandCoupling.gap - FileIslandLayout.compactHeight - 0.5
        let compact = rail(height: compactRoom)
        #expect(FileIslandCoupling.fit(below: compact, in: area, showsDropCell: false) == .compact)
        let compactFrame = FileIslandCoupling.frame(for: .compact, height: FileIslandLayout.compactHeight, below: compact, in: area)
        #expect(compactFrame.maxY <= area.maxY - ControlIslandPlacement.margin)
        #expect(!compactFrame.intersects(compact))

        let full = rail(height: area.height)
        #expect(FileIslandCoupling.fit(below: full, in: area, showsDropCell: false) == .beside)
        let beside = FileIslandCoupling.frame(for: .beside, height: FileIslandLayout.compactHeight, below: full, in: area)
        #expect(beside.maxX == full.minX - FileIslandCoupling.gap)
        #expect(beside.maxY == area.maxY - ControlIslandPlacement.margin)
        #expect(!beside.intersects(full))

        let leftRail = rail(height: area.height, x: 0)
        let leftBeside = FileIslandCoupling.frame(for: .beside, height: FileIslandLayout.compactHeight, below: leftRail, in: area)
        #expect(leftBeside.minX == leftRail.maxX + FileIslandCoupling.gap)
    }

    @Test
    func `the compact column is one cell and the grip`() {
        #expect(FileIslandLayout.compactHeight == ControlIslandPlacement.contentInset + FileIslandLayout.cellSize + FileIslandLayout.gripHeight)
        #expect(FileIslandLayout.compactHeight < FileIslandLayout.height(downloads: 1, shelf: 0, showsDropCell: false))
    }

    @Test
    func `an island dropped at the seam under the rail couples; one beside it only aligns`() {
        let rail = rail(height: 400)
        let height = FileIslandLayout.height(downloads: 0, shelf: 2, showsDropCell: false)
        let atSeam = CGRect(x: rail.minX - 6, y: rail.maxY + 20, width: rail.width, height: height)
        #expect(FileIslandCoupling.isAtSeam(atSeam, rail: rail))
        let overlapping = CGRect(x: rail.minX, y: rail.maxY - 12, width: rail.width, height: height)
        #expect(FileIslandCoupling.isAtSeam(overlapping, rail: rail))

        let lower = CGRect(x: rail.minX, y: rail.maxY + 80, width: rail.width, height: height)
        #expect(!FileIslandCoupling.isAtSeam(lower, rail: rail))
        let aside = CGRect(x: rail.minX - rail.width - 8, y: rail.maxY + 8, width: rail.width, height: height)
        #expect(!FileIslandCoupling.isAtSeam(aside, rail: rail))
        #expect(!FileIslandCoupling.isAtSeam(atSeam, rail: .zero))
    }

    @Test
    func `a coupled island resists a short pull, then pops free`() {
        let short = FileIslandCoupling.resistedOffset(for: CGSize(width: -20, height: 10))
        #expect(short == CGSize(width: -20 * FileIslandCoupling.resistance, height: 10 * FileIslandCoupling.resistance))
        #expect(FileIslandCoupling.resistedOffset(for: .zero) == .zero)
        #expect(FileIslandCoupling.resistedOffset(for: CGSize(width: 0, height: FileIslandCoupling.breakDistance)) == nil)
        #expect(FileIslandCoupling.resistedOffset(for: CGSize(width: -30, height: 30)) == nil)
    }

    @Test
    func `the seam glow sits in the gap under the rail`() {
        let rail = rail(height: 300)
        let seam = FileIslandCoupling.seamFrame(below: rail)
        #expect(seam.minY > rail.maxY)
        #expect(seam.maxY < rail.maxY + FileIslandCoupling.gap)
        #expect(seam.minX > rail.minX && seam.maxX < rail.maxX)
    }

    // MARK: - The train: the rail, the icon rails under it, the File Island

    /// An icon rail of `rows` favorites a gap under `car`, where the Favorites island stands.
    private func iconRail(under car: CGRect, rows: Int = 6) -> CGRect {
        CGRect(x: car.minX, y: car.maxY + FileIslandCoupling.gap, width: car.width, height: IslandGeometry(iconsOnly: true).contentHeight(rows: rows))
    }

    /// The File Island's frame coupled under the last car of the train under `rail`, with `files` on it.
    private func coupledFrame(under rail: CGRect, among iconRails: [CGRect], files: Int = 3) -> CGRect {
        let car = FileIslandCoupling.cars(under: rail, among: iconRails).last ?? rail
        let fit = FileIslandCoupling.fit(below: car, in: area, showsDropCell: false)
        let height: CGFloat = switch fit {
        case let .full(limit): FileIslandLayout.height(downloads: min(files, limit), shelf: 0, showsDropCell: false)
        case .compact, .beside: FileIslandLayout.compactHeight
        }
        return FileIslandCoupling.frame(for: fit, height: height, below: car, in: area)
    }

    @Test
    func `with the Favorites island under the rail, the coupled island sits a gap under the favorites`() {
        let rail = rail(height: 300)
        let favorites = iconRail(under: rail)
        #expect(FileIslandCoupling.cars(under: rail, among: [favorites]) == [favorites])

        let frame = coupledFrame(under: rail, among: [favorites])
        #expect(frame.minY == favorites.maxY + FileIslandCoupling.gap)
        #expect(frame.minX == rail.minX)
        #expect(frame.width == rail.width)
        #expect(!frame.intersects(favorites))
        #expect(!frame.intersects(rail))
    }

    @Test
    func `with no favorites, or the favorites elsewhere, the coupled island sits under the rail`() {
        let rail = rail(height: 300)
        #expect(FileIslandCoupling.cars(under: rail, among: []).isEmpty)
        #expect(coupledFrame(under: rail, among: []).minY == rail.maxY + FileIslandCoupling.gap)

        let favorites = iconRail(under: rail)
        let aside = favorites.offsetBy(dx: -favorites.width - FileIslandCoupling.gap, dy: 0)
        let acrossTheWindow = favorites.offsetBy(dx: -(area.width - 200), dy: 0)
        let atTheBottom = CGRect(x: rail.minX, y: area.maxY - ControlIslandPlacement.margin - favorites.height, width: rail.width, height: favorites.height)
        let besideTheRail = favorites.offsetBy(dx: -favorites.width - FileIslandCoupling.gap, dy: -200)
        for elsewhere in [aside, acrossTheWindow, atTheBottom, besideTheRail, .zero] {
            #expect(FileIslandCoupling.cars(under: rail, among: [elsewhere]).isEmpty, "\(elsewhere) is no car")
            let frame = coupledFrame(under: rail, among: [elsewhere], files: FileIslandLayout.maximumVisibleItems)
            #expect(frame.minY == rail.maxY + FileIslandCoupling.gap)
            #expect(!frame.intersects(elsewhere), "\(frame) overlaps \(elsewhere)")
        }
        #expect(FileIslandCoupling.cars(under: .zero, among: [favorites]).isEmpty)
    }

    @Test
    func `the coupled island follows the favorites as they grow and never overlaps a car`() {
        let rail = rail(height: 300)
        var previous = rail.maxY
        for rows in 1 ... 24 {
            let favorites = iconRail(under: rail, rows: rows)
            let frame = coupledFrame(under: rail, among: [favorites], files: FileIslandLayout.maximumVisibleItems)
            #expect(!frame.intersects(favorites), "\(rows) favorites: \(frame) overlaps \(favorites)")
            #expect(!frame.intersects(rail), "\(rows) favorites: \(frame) overlaps the rail")
            #expect(frame.maxY <= area.maxY - ControlIslandPlacement.margin, "\(rows) favorites: \(frame) leaves the window")
            if frame.minX == favorites.minX {
                #expect(frame.minY == favorites.maxY + FileIslandCoupling.gap)
                #expect(frame.minY > previous)
                previous = frame.minY
            }
        }
    }

    @Test
    func `an icon rail anywhere the island could reach under the rail is a car, so the two never overlap`() {
        let rail = rail(height: 300)
        for drop in stride(from: CGFloat(-40), through: 700, by: 20) {
            let favorites = CGRect(x: rail.minX + 10, y: rail.maxY + drop, width: rail.width, height: 172)
            let frame = coupledFrame(under: rail, among: [favorites], files: FileIslandLayout.maximumVisibleItems)
            #expect(!frame.intersects(favorites), "favorites \(drop) under the rail: \(frame) overlaps \(favorites)")
            #expect(!frame.intersects(rail))
        }
        let far = CGRect(x: rail.minX, y: rail.maxY + FileIslandLayout.maximumHeight + FileIslandCoupling.gap * 2, width: rail.width, height: 172)
        #expect(FileIslandCoupling.cars(under: rail, among: [far]).isEmpty, "out of the island's reach, it is no car")
    }

    @Test
    func `with no room under the favorites the island compacts, then waits beside them`() {
        let rail = rail(height: 300)
        let room = area.maxY - ControlIslandPlacement.margin - rail.maxY - FileIslandCoupling.gap * 2
        let cell = FileIslandLayout.cellSize
        let fixed = FileIslandLayout.height(downloads: 0, shelf: 0, showsDropCell: false) + ControlIslandPlacement.sectionGap

        let twoCells = CGRect(x: rail.minX, y: rail.maxY + FileIslandCoupling.gap, width: rail.width, height: room - fixed - cell * 2 - 1)
        #expect(FileIslandCoupling.fit(below: twoCells, in: area, showsDropCell: false) == .full(limit: 2))

        let tight = CGRect(x: rail.minX, y: rail.maxY + FileIslandCoupling.gap, width: rail.width, height: room - FileIslandLayout.compactHeight - 0.5)
        #expect(FileIslandCoupling.fit(below: tight, in: area, showsDropCell: false) == .compact)
        let compact = coupledFrame(under: rail, among: [tight])
        #expect(compact.minY == tight.maxY + FileIslandCoupling.gap)
        #expect(compact.maxY <= area.maxY - ControlIslandPlacement.margin)

        let full = CGRect(x: rail.minX, y: rail.maxY + FileIslandCoupling.gap, width: rail.width, height: room)
        #expect(FileIslandCoupling.fit(below: full, in: area, showsDropCell: false) == .beside)
        let beside = coupledFrame(under: rail, among: [full])
        #expect(beside.maxX == full.minX - FileIslandCoupling.gap)
        #expect(beside.maxY == area.maxY - ControlIslandPlacement.margin)
        #expect(!beside.intersects(full))
        #expect(!beside.intersects(rail))
    }

    @Test
    func `a second icon rail under the favorites is the last car, in any order`() {
        let rail = rail(height: 200)
        let favorites = iconRail(under: rail, rows: 4)
        let second = iconRail(under: favorites, rows: 3)
        #expect(FileIslandCoupling.cars(under: rail, among: [second, favorites]) == [favorites, second])
        let frame = coupledFrame(under: rail, among: [second, favorites])
        #expect(frame.minY == second.maxY + FileIslandCoupling.gap)
        #expect(!frame.intersects(second))
        #expect(!frame.intersects(favorites))
    }

    @Test
    func `an island dropped at the seam under the last car couples`() {
        let rail = rail(height: 300)
        let favorites = iconRail(under: rail)
        let car = FileIslandCoupling.cars(under: rail, among: [favorites]).last ?? rail
        let height = FileIslandLayout.height(downloads: 0, shelf: 2, showsDropCell: false)
        let underFavorites = CGRect(x: favorites.minX - 6, y: favorites.maxY + 20, width: favorites.width, height: height)
        #expect(FileIslandCoupling.isAtSeam(underFavorites, rail: car))
        let onFavorites = CGRect(x: rail.minX, y: rail.maxY + FileIslandCoupling.gap, width: rail.width, height: height)
        #expect(!FileIslandCoupling.isAtSeam(onFavorites, rail: car), "the seam under the rail is taken by the favorites")
        let seam = FileIslandCoupling.seamFrame(below: car)
        #expect(seam.minY > favorites.maxY)
        #expect(seam.maxY < favorites.maxY + FileIslandCoupling.gap)
    }

    @Test
    func `the tallest column holds every cell, the drop cell, and the gap`() {
        let most = FileIslandLayout.maximumVisibleItems
        for downloads in 0 ... most {
            for dropCell in [false, true] {
                let height = FileIslandLayout.height(downloads: downloads, shelf: most - downloads, showsDropCell: dropCell)
                #expect(height <= FileIslandLayout.maximumHeight)
            }
        }
    }

    @Test @MainActor
    func `the pointer near a coupled island wakes the rail`() {
        let state = ControlIslandState(defaults: nil, configuration: ControlIslandConfiguration(defaults: nil))
        let rail = rail(height: 300)
        state.hitRegions = [rail]
        let island = CGRect(x: rail.minX, y: rail.maxY + FileIslandCoupling.gap, width: rail.width, height: 500)
        let nearIsland = CGPoint(x: rail.midX, y: island.maxY - 10)

        _ = state.tracksPointer(CGPoint(x: 100, y: 100))
        _ = state.tracksPointer(nearIsland)
        #expect(state.isQuiet)

        state.companionFrame = island
        _ = state.tracksPointer(nearIsland)
        #expect(!state.isQuiet)
    }

    private func isClose(_ a: CGFloat, _ b: CGFloat) -> Bool {
        abs(a - b) < 0.001
    }
}
