import Foundation

/// The cards the panel can show. The battery percentage on top and the
/// buttons at the bottom are fixed; everything between is one of these.
public enum PanelWidget: String, CaseIterable, Identifiable, Sendable {
    case flow, breakdown, memory, energy, sleep, blockers, today, chart, battery
    public var id: String { rawValue }
}

/// Which widgets the panel shows, top to bottom, and the arithmetic for
/// dragging one to a new place. Hidden widgets are simply absent.
public struct PanelLayout: Equatable, Sendable {
    /// What changes by the second or calls for action, kept short; the rest
    /// is one click away in the gallery.
    public static let standard = PanelLayout(shown: [.flow, .memory, .energy])

    public private(set) var shown: [PanelWidget]

    public init(shown: [PanelWidget]) {
        var seen = Set<PanelWidget>()
        self.shown = shown.filter { seen.insert($0).inserted }
    }

    /// From stored names; ones this version doesn't know are skipped. nil
    /// (nothing stored) gives the standard layout, an empty list stays empty.
    public init(stored: [String]?) {
        self = stored.map { PanelLayout(shown: $0.compactMap(PanelWidget.init)) } ?? .standard
    }

    public var stored: [String] { shown.map(\.rawValue) }

    /// Widgets not in the panel, in their fixed gallery order.
    public var hidden: [PanelWidget] { PanelWidget.allCases.filter { !shown.contains($0) } }

    public mutating func add(_ w: PanelWidget) {
        if !shown.contains(w) { shown.append(w) }
    }

    public mutating func remove(_ w: PanelWidget) { shown.removeAll { $0 == w } }

    /// Moves a widget by whole places, stopping at either end.
    public mutating func move(_ w: PanelWidget, by offset: Int) {
        guard let i = shown.firstIndex(of: w) else { return }
        shown.remove(at: i)
        shown.insert(w, at: min(max(i + offset, 0), shown.count))
    }

    /// Distance from the top of the first card to the top of `w`.
    public func top(of w: PanelWidget, heights: [PanelWidget: Double], spacing: Double) -> Double {
        shown.prefix { $0 != w }.reduce(0) { $0 + (heights[$1] ?? 0) + spacing }
    }

    /// Reorders while `w` is dragged with its top edge at `y`. It passes a
    /// neighbour once its leading edge crosses that neighbour's middle;
    /// after the swap the neighbour is a full card away, so cards of
    /// different heights don't flip back and forth.
    public mutating func drag(_ w: PanelWidget, topAt y: Double, heights: [PanelWidget: Double], spacing: Double) {
        guard shown.contains(w) else { return }
        let height = heights[w] ?? 0
        func middle(_ n: PanelWidget) -> Double {
            top(of: n, heights: heights, spacing: spacing) + (heights[n] ?? 0) / 2
        }
        while let i = shown.firstIndex(of: w), i + 1 < shown.count, y + height > middle(shown[i + 1]) {
            shown.swapAt(i, i + 1)
        }
        while let i = shown.firstIndex(of: w), i > 0, y < middle(shown[i - 1]) {
            shown.swapAt(i, i - 1)
        }
    }
}
