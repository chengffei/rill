import Foundation

/// What the Mac used today, against the days before up to the same time.
public struct TodayEnergy: Equatable, Sendable {
    public var wh: Double
    /// Average of the previous seven days, each cut off at this time of day;
    /// days without any record are left out. nil with fewer than three.
    public var typicalWh: Double?

    /// +0.12 when today is 12 % above typical.
    public var change: Double? {
        guard let t = typicalWh, t >= 1 else { return nil }
        return wh / t - 1
    }

    public init(records: [MinuteRecord], now: Date = Date(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let clock = now.timeIntervalSince(today)
        var sums: [Date: Double] = [:]
        for r in records {
            let day = calendar.startOfDay(for: r.t)
            let counts = r.t.timeIntervalSince(day) <= clock
            sums[day, default: 0] += counts ? r.system * r.seconds / 3600 : 0
        }
        wh = sums[today] ?? 0
        let first = calendar.date(byAdding: .day, value: -7, to: today)!
        let before = sums.filter { $0.key >= first && $0.key < today }.map(\.value)
        typicalWh = before.count >= 3 ? before.reduce(0, +) / Double(before.count) : nil
    }
}
