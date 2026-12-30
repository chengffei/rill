import Foundation

/// The most recent readings, oldest first, kept for a fixed time window.
public struct PowerHistory: Sendable {
    public private(set) var samples: [PowerSnapshot] = []
    public let window: TimeInterval

    public init(window: TimeInterval) {
        self.window = window
    }

    public mutating func append(_ snapshot: PowerSnapshot) {
        samples.append(snapshot)
        let cutoff = snapshot.date.addingTimeInterval(-window)
        if let firstKept = samples.firstIndex(where: { $0.date >= cutoff }), firstKept > 0 {
            samples.removeFirst(firstKept)
        }
    }

    /// Mean system draw over the window, nil when empty. Each reading counts
    /// for the time to the next one: they are further apart while the screen
    /// is off. Ten seconds at most, so time asleep doesn't count.
    public var averageSystemWatts: Double? {
        guard !samples.isEmpty else { return nil }
        var sum = 0.0, total = 0.0, weight = 1.0
        for (i, s) in samples.enumerated() {
            if i + 1 < samples.count { weight = min(max(samples[i + 1].date.timeIntervalSince(s.date), 0.1), 10) }
            sum += s.systemWatts * weight
            total += weight
        }
        return sum / total
    }

    public var peakSystemWatts: Double? {
        samples.map(\.systemWatts).max()
    }
}

public enum PowerFormat {
    /// "17.6 W"; one decimal below 100 W.
    public static func watts(_ value: Double) -> String {
        let v = abs(value)
        return v >= 100 ? String(format: "%.0f W", v) : String(format: "%.1f W", v)
    }

    /// "1 小时 25 分", "25 分"; in English "1 h 25 min", "25 min".
    public static func duration(minutes: Int, english: Bool = false) -> String {
        let h = minutes / 60, m = minutes % 60
        if english { return h > 0 ? "\(h) h \(m) min" : "\(m) min" }
        return h > 0 ? "\(h) 小时 \(m) 分" : "\(m) 分"
    }
}
