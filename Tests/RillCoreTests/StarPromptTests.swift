import XCTest
@testable import RillCore

final class StarPromptTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private let calendar = Calendar(identifier: .gregorian)

    override func setUp() {
        suite = "RillStarPromptTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func day(_ n: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: n, hour: hour))!
    }

    func testSameDayCountsOnce() {
        let prompt = StarPrompt(defaults: defaults)
        prompt.noteOpened(on: day(1, hour: 8), calendar: calendar)
        prompt.noteOpened(on: day(1, hour: 12), calendar: calendar)
        prompt.noteOpened(on: day(1, hour: 23), calendar: calendar)
        XCTAssertEqual(prompt.dayCount, 1)
        XCTAssertFalse(prompt.isDue)
    }

    func testDueOnSeventhDistinctDay() {
        let prompt = StarPrompt(defaults: defaults)
        for n in 1...6 {
            prompt.noteOpened(on: day(n * 2), calendar: calendar)
            XCTAssertFalse(prompt.isDue, "day \(n)")
        }
        prompt.noteOpened(on: day(14), calendar: calendar)
        XCTAssertEqual(prompt.dayCount, 7)
        XCTAssertTrue(prompt.isDue)
    }

    func testShownEndsItForGood() {
        let prompt = StarPrompt(defaults: defaults)
        for n in 1...7 { prompt.noteOpened(on: day(n), calendar: calendar) }
        prompt.markShown()
        XCTAssertFalse(prompt.isDue)
        prompt.noteOpened(on: day(20), calendar: calendar)
        XCTAssertEqual(prompt.dayCount, 7, "no counting after it was shown")
        XCTAssertFalse(StarPrompt(defaults: defaults).isDue, "survives a relaunch")
    }

    func testStarringFromTheMenuEarlyPreventsThePrompt() {
        let prompt = StarPrompt(defaults: defaults)
        prompt.noteOpened(on: day(1), calendar: calendar)
        prompt.markShown()
        for n in 2...10 { prompt.noteOpened(on: day(n), calendar: calendar) }
        XCTAssertFalse(prompt.isDue)
    }

    func testStoresOnlyCountersAndFlag() {
        let prompt = StarPrompt(defaults: defaults)
        for n in 1...7 { prompt.noteOpened(on: day(n), calendar: calendar) }
        prompt.markShown()
        let keys = Set(defaults.persistentDomain(forName: suite)?.keys.map { $0 } ?? [])
        XCTAssertEqual(keys, ["openDayCount", "openDayLast", "starPromptShown"])
    }
}
