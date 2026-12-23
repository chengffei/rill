import Foundation

/// Where the Mac's own draw goes, as far as the SMC says. A part this Mac
/// has no sensor for is nil and ends up in `other`.
public struct PowerBreakdown: Equatable, Sendable {
    public var chip: Double?
    public var display: Double?
    /// Power handed out through the USB-C ports.
    public var usb: Double?

    public init(chip: Double?, display: Double?, usb: Double?) {
        self.chip = chip
        self.display = display
        self.usb = usb
    }

    public var isEmpty: Bool { chip == nil && display == nil }

    /// The rest of `system`. The sensors settle at their own speeds, so for
    /// a moment the parts can add up to more than the total.
    public func other(system: Double) -> Double {
        max(0, system - (chip ?? 0) - (display ?? 0) - (usb ?? 0))
    }

    /// Halfway from `previous` to this reading, about 4 s of smoothing; a
    /// part that just appeared starts at its own value.
    public func smoothed(from previous: PowerBreakdown?) -> PowerBreakdown {
        guard let p = previous else { return self }
        func mid(_ a: Double?, _ b: Double?) -> Double? { b.map { ($0 + (a ?? $0)) / 2 } }
        return PowerBreakdown(chip: mid(p.chip, chip), display: mid(p.display, display), usb: mid(p.usb, usb))
    }
}
