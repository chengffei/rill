import RillCore
import SwiftUI

extension PanelWidget {
    var title: String {
        switch self {
        case .flow: return L("能量流", "Energy Flow")
        case .breakdown: return L("功率构成", "Power Breakdown")
        case .memory: return L("内存", "Memory")
        case .energy: return L("耗电", "Energy")
        case .sleep: return L("睡眠掉电", "Sleep Drain")
        case .blockers: return L("阻止睡眠", "Preventing Sleep")
        case .today: return L("今日用电", "Energy Today")
        case .chart: return L("近 10 分钟", "Last 10 Minutes")
        case .battery: return L("电池与充电器", "Battery & Charger")
        }
    }

    var symbol: String {
        switch self {
        case .flow: return "arrow.triangle.branch"
        case .breakdown: return "chart.bar.xaxis"
        case .memory: return "memorychip"
        case .energy: return "bolt"
        case .sleep: return "moon.zzz"
        case .blockers: return "cup.and.saucer"
        case .today: return "calendar"
        case .chart: return "chart.xyaxis.line"
        case .battery: return "bolt.batteryblock"
        }
    }
}

/// The panel's widgets and whether they are being edited. Saved on every
/// change except mid-drag, when the order may still change many times.
@MainActor
@Observable
final class PanelLayoutModel {
    private static let key = "panelWidgets"

    private(set) var layout = PanelLayout(stored: UserDefaults.standard.stringArray(forKey: key))
    private(set) var editing = false
    /// Called after anything that can change the panel's height, one turn of
    /// the run loop later: measured at once, SwiftUI still reports the old size.
    @ObservationIgnored var onChange: () -> Void = {}

    func setEditing(_ on: Bool) {
        guard editing != on else { return }
        editing = on
        notify()
    }

    func add(_ w: PanelWidget) { change { $0.add(w) } }
    func remove(_ w: PanelWidget) { change { $0.remove(w) } }
    func move(_ w: PanelWidget, by offset: Int) { change { $0.move(w, by: offset) } }
    func restoreStandard() { change { $0 = .standard } }

    /// Reorders without saving; call `save` when the drag ends.
    func drag(_ change: (inout PanelLayout) -> Void) {
        var next = layout
        change(&next)
        if next != layout { layout = next }
    }

    func save() { UserDefaults.standard.set(layout.stored, forKey: Self.key) }

    private func change(_ apply: (inout PanelLayout) -> Void) {
        apply(&layout)
        save()
        notify()
    }

    private func notify() {
        DispatchQueue.main.async { [weak self] in self?.onChange() }
    }
}

/// The column of widgets. While editing, each card shows a remove button and
/// can be dragged up or down; its own controls are off.
struct WidgetStack<Content: View>: View {
    let model: PanelLayoutModel
    let spacing: CGFloat
    @ViewBuilder let content: (PanelWidget) -> Content

    @State private var heights: [PanelWidget: Double] = [:]
    /// The card under the pointer, where its top was, and how far it has moved.
    @State private var dragged: (widget: PanelWidget, startTop: Double, translation: Double)?

    var body: some View {
        VStack(spacing: spacing) {
            ForEach(model.layout.shown) { w in
                card(w)
            }
        }
        .onChange(of: model.editing) { dragged = nil }
    }

    private func card(_ w: PanelWidget) -> some View {
        let isDragged = dragged?.widget == w
        return content(w)
            .frame(maxWidth: .infinity)
            .allowsHitTesting(!model.editing)
            .widgetCard(editing: model.editing, lifted: isDragged)
            .overlay {
                if model.editing {
                    Color.clear
                        .contentShape(.rect(cornerRadius: 18))
                        .gesture(drag(w))
                        .accessibilityElement()
                        .accessibilityLabel(w.title)
                        .accessibilityAction(named: L("上移", "Move Up")) { model.move(w, by: -1) }
                        .accessibilityAction(named: L("下移", "Move Down")) { model.move(w, by: 1) }
                }
            }
            .overlay(alignment: .topLeading) {
                if model.editing {
                    Button { model.remove(w) } label: {
                        Image(systemName: "minus.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color.white, Color.gray)
                            .font(.system(size: 18))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .offset(x: -7, y: -7)
                    .help(L("移除「%@」", "Remove “%@”", w.title))
                    .accessibilityLabel(L("移除「%@」", "Remove “%@”", w.title))
                }
            }
            .contextMenu {
                if !model.editing {
                    Button(L("编辑小组件…", "Edit Widgets…")) { model.setEditing(true) }
                    Button(L("移除「%@」", "Remove “%@”", w.title)) { model.remove(w) }
                }
            }
            .onGeometryChange(for: Double.self) { $0.size.height } action: { heights[w] = $0 }
            .offset(y: offset(w))
            // The dragged card follows the pointer; only its neighbours glide.
            .transaction { if isDragged { $0.animation = nil } }
            .zIndex(isDragged ? 1 : 0)
    }

    private func offset(_ w: PanelWidget) -> CGFloat {
        guard let d = dragged, d.widget == w else { return 0 }
        return d.startTop + d.translation - model.layout.top(of: w, heights: heights, spacing: spacing)
    }

    /// Global coordinates: the card moves with the pointer, so its own would drift.
    private func drag(_ w: PanelWidget) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { g in
                let start = dragged?.widget == w ? dragged!.startTop
                    : model.layout.top(of: w, heights: heights, spacing: spacing)
                dragged = (w, start, g.translation.height)
                withAnimation(.snappy(duration: 0.2)) {
                    model.drag { $0.drag(w, topAt: start + g.translation.height, heights: heights, spacing: spacing) }
                }
            }
            .onEnded { _ in
                withAnimation(.snappy(duration: 0.2)) { dragged = nil }
                model.save()
            }
    }
}

/// Below the cards while editing: widgets to add, then Restore and Done.
struct WidgetGallery: View {
    let model: PanelLayoutModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !model.layout.hidden.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("添加小组件", "Add Widgets"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.secondary)
                    ForEach(model.layout.hidden) { w in
                        Button { model.add(w) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: w.symbol)
                                    .foregroundStyle(Palette.secondary)
                                    .frame(width: 20)
                                Text(w.title)
                                Spacer()
                                Image(systemName: "plus.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(Color.white, Color.green)
                                    .font(.system(size: 16))
                            }
                            .font(.system(size: 13))
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
            }
            HStack {
                Button(L("恢复默认", "Restore Defaults")) { model.restoreStandard() }
                    .buttonStyle(.borderless)  // next to Done, a glass button picked up its blue
                    .padding(.leading, 14)
                    .disabled(model.layout == .standard)
                Spacer()
                Button(L("完成", "Done")) { model.setEditing(false) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
    }
}

private extension View {
    /// Glass normally. While editing, a plain fill: glass tiles in one
    /// container melt into each other when a dragged card crosses another.
    @ViewBuilder
    func widgetCard(editing: Bool, lifted: Bool) -> some View {
        if editing {
            background {
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .strokeBorder(Color.primary.opacity(0.1))
                    .shadow(color: .black.opacity(lifted ? 0.25 : 0), radius: 10, y: 4)
            }
        } else {
            glassCard()
        }
    }
}
