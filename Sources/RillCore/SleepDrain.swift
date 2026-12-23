import Foundation

/// One stretch asleep on battery and what it cost.
public struct SleepRecord: Codable, Equatable, Sendable {
    public var start: Date
    public var end: Date
    /// Percentage points of a full charge.
    public var lost: Double

    public init(start: Date, end: Date, lost: Double) {
        self.start = start
        self.end = end
        self.lost = lost
    }

    public var hours: Double { end.timeIntervalSince(start) / 3600 }
    public var lostPerHour: Double { hours > 0 ? lost / hours : 0 }
    /// Well above the 0.1 to 0.5 points an hour measured on an M1 Pro over a
    /// month (2026-12-23); 2 points in total keeps short naps out.
    public var isHigh: Bool { lostPerHour >= 1 && lost >= 2 }

    /// Shorter sleeps say little about a rate.
    public static let minimum: TimeInterval = 30 * 60
}

/// Follows the Mac into and out of sleep. A sleeping Mac wakes itself
/// several times an hour with the display off; those belong to the sleep.
public struct SleepTracker: Sendable {
    private var pending: (start: Date, level: Double)?
    private var plugged = false
    private var awake = false

    public init() {}

    /// Between falling asleep and the wake that ends it.
    public var isAsleep: Bool { pending != nil }

    public mutating func willSleep(at date: Date, level: Double, plugged: Bool) {
        awake = false
        if pending == nil {
            pending = (date, level)
            self.plugged = false
        }
        if plugged { self.plugged = true }
    }

    public mutating func didWake() { awake = true }

    /// Every sample. Returns the sleep once someone is back at the Mac, if it
    /// was long enough and never on a charger.
    public mutating func sample(at date: Date, level: Double, plugged: Bool, displayOn: Bool) -> SleepRecord? {
        guard let p = pending else { return nil }
        guard awake, displayOn else {
            if plugged { self.plugged = true }
            return nil
        }
        pending = nil
        guard !self.plugged, date.timeIntervalSince(p.start) >= SleepRecord.minimum else { return nil }
        return SleepRecord(start: p.start, end: date, lost: max(0, p.level - level))
    }
}

public extension SleepRecord {
    /// The latest sleep on battery read back from minute records, for the
    /// first run, before any sleep was followed live. Five minutes in a row
    /// count as awake; anything shorter is the Mac waking itself. Whole
    /// percents only, and time with Rill not running looks the same.
    static func latest(in records: [MinuteRecord]) -> SleepRecord? {
        var runs: [ArraySlice<MinuteRecord>] = []
        var from = 0
        for i in records.indices where i + 1 == records.count || records[i + 1].t.timeIntervalSince(records[i].t) > 90 {
            runs.append(records[from...i])
            from = i + 1
        }
        let awake = runs.filter { $0.count >= 5 }
        for (a, b) in zip(awake, awake.dropFirst()).reversed() {
            guard let before = a.last, let after = b.first,
                  after.t.timeIntervalSince(before.t) >= minimum,
                  !records[(a.endIndex - 1)...b.startIndex].contains(where: { $0.input > 0.5 }) else { continue }
            // The menu bar's percentage sits at 100 for the first few points,
            // so no change isn't a measured zero.
            guard after.percent < before.percent else { continue }
            return SleepRecord(start: before.t, end: after.t, lost: Double(before.percent - after.percent))
        }
        return nil
    }
}
