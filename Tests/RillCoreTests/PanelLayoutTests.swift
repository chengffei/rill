import XCTest
@testable import RillCore

final class PanelLayoutTests: XCTestCase {
    private let heights: [PanelWidget: Double] = [.flow: 170, .memory: 90, .energy: 45, .chart: 150, .battery: 80]

    func testStoredNames() {
        XCTAssertEqual(PanelLayout(stored: nil), .standard)
        XCTAssertEqual(PanelLayout(stored: []).shown, [])
        XCTAssertEqual(PanelLayout(stored: ["chart", "future", "flow", "chart"]).shown, [.chart, .flow])
    }

    func testAddAndRemove() {
        var l = PanelLayout.standard
        XCTAssertEqual(l.hidden, [.breakdown, .sleep, .blockers, .today, .chart, .battery])
        l.remove(.memory)
        l.add(.battery)
        l.add(.battery)
        XCTAssertEqual(l.shown, [.flow, .energy, .battery])
        XCTAssertEqual(l.hidden, [.breakdown, .memory, .sleep, .blockers, .today, .chart])
        XCTAssertEqual(PanelLayout(stored: l.stored), l)
    }

    func testMoveStopsAtTheEnds() {
        var l = PanelLayout.standard
        l.move(.flow, by: -1)
        XCTAssertEqual(l.shown, [.flow, .memory, .energy])
        l.move(.flow, by: 1)
        XCTAssertEqual(l.shown, [.memory, .flow, .energy])
        l.move(.memory, by: 9)
        XCTAssertEqual(l.shown, [.flow, .energy, .memory])
    }

    func testDragPassesNeighbourAtItsMiddle() {
        var l = PanelLayout.standard   // tops 0, 182, 284
        l.drag(.flow, topAt: 50, heights: heights, spacing: 12)
        XCTAssertEqual(l.shown, [.flow, .memory, .energy])
        l.drag(.flow, topAt: 60, heights: heights, spacing: 12)
        XCTAssertEqual(l.shown, [.memory, .flow, .energy])
        // Holding still doesn't flip it back.
        l.drag(.flow, topAt: 60, heights: heights, spacing: 12)
        XCTAssertEqual(l.shown, [.memory, .flow, .energy])
    }

    func testFastDragCrossesSeveral() {
        var l = PanelLayout.standard
        l.drag(.energy, topAt: -20, heights: heights, spacing: 12)
        XCTAssertEqual(l.shown, [.energy, .flow, .memory])
        l.drag(.energy, topAt: 900, heights: heights, spacing: 12)
        XCTAssertEqual(l.shown, [.flow, .memory, .energy])
    }
}
