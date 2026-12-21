import Foundation

/// The one-time "star on GitHub" ask. Counts the distinct days on which the
/// panel or the Dashboard was opened; on the seventh the panel shows one
/// line, once ever. Stores two counters and the shown flag, nothing else.
public struct StarPrompt {
    public static let threshold = 7
    static let countKey = "openDayCount"
    static let dayKey = "openDayLast"
    static let shownKey = "starPromptShown"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var dayCount: Int { defaults.integer(forKey: Self.countKey) }
    public var shown: Bool { defaults.bool(forKey: Self.shownKey) }

    /// True once enough days are counted and the prompt has not been shown.
    public var isDue: Bool { !shown && dayCount >= Self.threshold }

    /// Counts `date`'s calendar day, once per day. Stops counting after the
    /// prompt was shown.
    public func noteOpened(on date: Date = Date(), calendar: Calendar = .current) {
        guard !shown else { return }
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let day = (c.year ?? 0) * 10_000 + (c.month ?? 0) * 100 + (c.day ?? 0)
        guard defaults.integer(forKey: Self.dayKey) != day else { return }
        defaults.set(day, forKey: Self.dayKey)
        defaults.set(dayCount + 1, forKey: Self.countKey)
    }

    /// Either button, the menu item, or the first showing ends it for good.
    public func markShown() {
        defaults.set(true, forKey: Self.shownKey)
    }
}
