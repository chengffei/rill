import XCTest
@testable import RillCore

final class WidgetDataTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
    private func minute(_ m: Double, percent: Int = 80, input: Double = 0, system: Double = 60) -> MinuteRecord {
        MinuteRecord(t: at(m), input: input, system: system, battery: 0, temp: nil, percent: percent, seconds: 60)
    }

    // MARK: Breakdown

    func testBreakdownOtherAndSmoothing() {
        let b = PowerBreakdown(chip: 9, display: 4, usb: nil)
        XCTAssertEqual(b.other(system: 20), 7)
        XCTAssertEqual(b.other(system: 10), 0)
        let next = PowerBreakdown(chip: 11, display: nil, usb: 2).smoothed(from: b)
        XCTAssertEqual(next, PowerBreakdown(chip: 10, display: nil, usb: 2))
        XCTAssertTrue(PowerBreakdown(chip: nil, display: nil, usb: 0.1).isEmpty)
    }

    // MARK: Sleep

    func testSleepSpansSelfWakes() {
        var s = SleepTracker()
        s.willSleep(at: at(0), level: 90, plugged: false)
        // The Mac wakes itself with the display off, then sleeps again.
        s.didWake()
        XCTAssertNil(s.sample(at: at(60), level: 89, plugged: false, displayOn: false))
        s.willSleep(at: at(61), level: 89, plugged: false)
        // A sample that lands before the wake notification doesn't end it.
        XCTAssertNil(s.sample(at: at(119), level: 86, plugged: false, displayOn: true))
        s.didWake()
        let r = s.sample(at: at(120), level: 86, plugged: false, displayOn: true)
        XCTAssertEqual(r, SleepRecord(start: at(0), end: at(120), lost: 4))
        XCTAssertEqual(r!.lostPerHour, 2, accuracy: 0.001)
        XCTAssertTrue(r!.isHigh)
        XCTAssertNil(s.sample(at: at(122), level: 86, plugged: false, displayOn: true))
    }

    func testSleepIgnoresShortAndPlugged() {
        var s = SleepTracker()
        s.willSleep(at: at(0), level: 90, plugged: false)
        s.didWake()
        XCTAssertNil(s.sample(at: at(10), level: 90, plugged: false, displayOn: true))
        s.willSleep(at: at(20), level: 90, plugged: false)
        XCTAssertNil(s.sample(at: at(60), level: 95, plugged: true, displayOn: false))
        s.didWake()
        XCTAssertNil(s.sample(at: at(200), level: 94, plugged: false, displayOn: true))
        // The next one starts clean.
        s.willSleep(at: at(210), level: 94, plugged: false)
        s.didWake()
        XCTAssertNotNil(s.sample(at: at(300), level: 93.6, plugged: false, displayOn: true))
    }

    func testLatestSleepFromMinutes() {
        var r = (0..<10).map { minute(Double($0), percent: 80) }
        r += [minute(40, percent: 79), minute(80, percent: 78)]      // self-wakes
        r += (130..<140).map { minute(Double($0), percent: 77) }
        XCTAssertEqual(SleepRecord.latest(in: r), SleepRecord(start: at(9), end: at(130), lost: 3))
        // A later sleep on the charger is skipped.
        let later = r + [minute(180, input: 30)] + (240..<250).map { minute(Double($0), percent: 90) }
        XCTAssertEqual(SleepRecord.latest(in: later)?.start, at(9))
        let flat = r + (200..<210).map { minute(Double($0), percent: 77) }
        XCTAssertEqual(SleepRecord.latest(in: flat)?.start, at(9))
        XCTAssertNil(SleepRecord.latest(in: []))
        XCTAssertNil(SleepRecord.latest(in: Array(r.prefix(10))))
    }

    // MARK: Today

    func testTodayAgainstSameTimeOfDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let today = cal.startOfDay(for: t0)
        func rec(_ day: Int, _ hour: Double, _ w: Double) -> MinuteRecord {
            MinuteRecord(t: cal.date(byAdding: .day, value: day, to: today)!.addingTimeInterval(hour * 3600),
                         input: 0, system: w, battery: 0, temp: nil, percent: 50, seconds: 3600)
        }
        let now = today.addingTimeInterval(12 * 3600)
        var r = [rec(0, 9, 30)]
        for d in 1...3 { r += [rec(-d, 9, 20), rec(-d, 18, 500)] }
        r.append(rec(-8, 9, 900))
        let e = TodayEnergy(records: r, now: now, calendar: cal)
        XCTAssertEqual(e.wh, 30, accuracy: 0.001)
        XCTAssertEqual(e.typicalWh!, 20, accuracy: 0.001)
        XCTAssertEqual(e.change!, 0.5, accuracy: 0.001)
        XCTAssertNil(TodayEnergy(records: Array(r.prefix(3)), now: now, calendar: cal).typicalWh)
    }

    // MARK: Sleep blockers

    func testBlockersResolveAppsAndSkipDaemons() {
        let paths: [pid_t: String] = [
            10: "/Applications/Otty.app/Contents/MacOS/Otty", 11: "/usr/bin/caffeinate",
            20: "/Applications/IINA.app/Contents/MacOS/IINA", 30: "/usr/sbin/coreaudiod",
            40: "/usr/libexec/sharingd", 50: "/System/Applications/Music.app/Contents/MacOS/Music",
        ]
        func held(_ owner: pid_t, _ type: String, _ minutes: Double, for pid: Int? = nil) -> SleepBlockers.Held {
            var d: [String: Any] = ["AssertType": type, "AssertLevel": 255, "AssertStartWhen": at(minutes)]
            if let pid { d["AssertionOnBehalfOfPID"] = pid }
            return SleepBlockers.Held(d, owner: owner)!
        }
        let list = SleepBlockers.group([
            held(11, "PreventUserIdleSystemSleep", 0),
            held(20, "PreventUserIdleDisplaySleep", 5),
            held(30, "PreventUserIdleSystemSleep", 3, for: 20),
            held(30, "PreventUserIdleSystemSleep", 4, for: 50),
            held(40, "PreventUserIdleSystemSleep", 1),
            held(10, "UserIsActive", 1),
        ], selfPID: 99, path: { paths[$0] }, owner: { $0 == 11 ? 10 : $0 })
        XCTAssertEqual(list.map(\.key), ["/Applications/IINA.app", "/Applications/Otty.app", "/System/Applications/Music.app"])
        XCTAssertEqual(list[0].since, at(3))
        XCTAssertTrue(list[0].keepsDisplayOn)
        XCTAssertNil(list[0].tool)
        XCTAssertEqual(list[1].tool?.name, "caffeinate")
        XCTAssertNil(SleepBlockers.Held(["AssertType": "PreventUserIdleSystemSleep", "AssertLevel": 0], owner: 1))
    }
}
