import Charts
import RillCore
import SwiftUI

enum Palette {
    // Semantic label colors: on Liquid Glass they pick up vibrancy and stay
    // legible over whatever is behind the panel; fixed greys did not.
    static let text = Color.primary
    static let secondary = Color.secondary
    static let caption = Color.secondary
    static let input = Color(red: 0.0, green: 0.48, blue: 1.0)
    static let system = Color(red: 0.35, green: 0.34, blue: 0.84)
    static let charge = Color(red: 0.20, green: 0.70, blue: 0.35)
    static let discharge = Color(red: 1.0, green: 0.58, blue: 0.0)
}

struct PopoverView: View {
    let model: PowerModel
    let star: StarPromptModel
    let widgets: PanelLayoutModel
    var onOpenDashboard: () -> Void
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // With every widget on, the panel is taller than a laptop screen;
        // the app delegate caps its height and the content then scrolls.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(width: 360)
        // A wash under the cards: the popover's own glass over a dark
        // wallpaper made the whole panel read grey (2026-11-05). Dark mode
        // gets a matching dark wash so the cards sit on an even ground.
        .background((scheme == .dark ? Color(white: 0.12).opacity(0.6) : Color(white: 0.98).opacity(0.72))
            .ignoresSafeArea())
    }

    private var content: some View {
        GlassEffectContainer(spacing: 12) {
        VStack(alignment: .leading, spacing: 12) {
            if let s = model.snapshot {
                header(s)
                if !widgets.layout.shown.isEmpty {
                    WidgetStack(model: widgets, spacing: 12) { widget($0, s) }
                        .zIndex(1)  // a dragged card stays above the gallery
                }
                if widgets.editing {
                    WidgetGallery(model: widgets)
                } else {
                    footer
                    if star.visible { StarPromptRow(model: star) }
                }
            } else {
                Text(L("这台 Mac 没有读到电池", "No battery found on this Mac"))
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        }
        .padding(14)
        .frame(width: 360)
        .id(settings.language)
    }

    // MARK: Widgets

    @ViewBuilder
    private func widget(_ w: PanelWidget, _ s: PowerSnapshot) -> some View {
        switch w {
        case .flow: FlowView(snapshot: s)
        case .breakdown: BreakdownWidget(breakdown: model.breakdown, systemWatts: s.systemWatts).padding(14)
        case .memory: MemoryCard(model: model).padding(14)
        case .energy: HeavyAppsRow(apps: model.heavyApps).padding(14)
        case .sleep: SleepWidget(sleep: model.lastSleep).padding(14)
        case .blockers: SleepBlockersWidget(blockers: model.sleepBlockers).padding(14)
        case .today: TodayWidget(today: model.today).padding(14)
        case .chart: chart.padding(14)
        case .battery: details(s).padding(14)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button(action: onOpenDashboard) {
                Label(L("打开 Dashboard", "Open Dashboard"), systemImage: "chart.xyaxis.line")
                    .font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
            }
            Button { widgets.setEditing(true) } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.vertical, 3)
            }
            .help(L("编辑小组件…", "Edit Widgets…"))
            .accessibilityLabel(L("编辑小组件…", "Edit Widgets…"))
        }
        .buttonStyle(.glass)
        .controlSize(.large)
    }

    // MARK: Header

    private func header(_ s: PowerSnapshot) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("\(s.percent)%")
                .font(.system(size: 28, weight: .semibold).monospacedDigit())
                .foregroundStyle(Palette.text)
            Text(stateText(s))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.secondary)
            Spacer()
            if let m = s.minutesToFull {
                Text(L("%@充满", "Full in %@", "\(durationText(m))"))
                    .font(.system(size: 12)).foregroundStyle(Palette.caption)
            } else if let m = s.minutesToEmpty {
                Text(L("剩余 %@", "%@ left", "\(durationText(m))"))
                    .font(.system(size: 12)).foregroundStyle(Palette.caption)
            }
        }
    }

    private func stateText(_ s: PowerSnapshot) -> String {
        switch s.state {
        case .charging: return L("充电中", "Charging")
        case .full: return L("已充满", "Fully Charged")
        case .paused: return L("暂停充电", "Charging Paused")
        case .onBattery: return L("使用电池", "On Battery")
        case .assisting: return L("充电器不够，电池补电", "Battery assisting the charger")
        }
    }

    // MARK: Chart

    private struct Point: Identifiable {
        let id: Int
        let date: Date
        let watts: Double
        let series: String
    }

    private var points: [Point] {
        var out: [Point] = []
        for (i, s) in model.history.samples.enumerated() {
            out.append(Point(id: i * 3, date: s.date, watts: s.inputWatts, series: L("输入", "Input")))
            out.append(Point(id: i * 3 + 1, date: s.date, watts: s.systemWatts, series: L("电脑", "Mac")))
            out.append(Point(id: i * 3 + 2, date: s.date, watts: s.batteryWatts, series: L("电池", "Battery")))
        }
        return out
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("近 10 分钟", "Last 10 Minutes"))
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text)
                Spacer()
                if let avg = model.history.averageSystemWatts, let peak = model.history.peakSystemWatts {
                    Text(L("电脑平均 %1$@，峰值 %2$@", "Mac average %1$@, peak %2$@", "\(PowerFormat.watts(avg))", "\(PowerFormat.watts(peak))"))
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(Palette.caption)
                }
            }
            Chart(points) { p in
                LineMark(x: .value("时间", p.date), y: .value("功率", p.watts))
                    .foregroundStyle(by: .value("线", p.series))
                    .interpolationMethod(.monotone)
                    .lineStyle(by: .value("线", p.series))
            }
            .chartLineStyleScale([
                L("输入", "Input"): StrokeStyle(lineWidth: 1.6, dash: [4, 3]),
                L("电脑", "Mac"): StrokeStyle(lineWidth: 1.6),
                L("电池", "Battery"): StrokeStyle(lineWidth: 1.6),
            ])
            .chartForegroundStyleScale([L("输入", "Input"): Palette.input, L("电脑", "Mac"): Palette.system, L("电池", "Battery"): Palette.charge])
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                    AxisValueLabel {
                        if let w = v.as(Double.self) { Text("\(Int(w)) W").font(.system(size: 10)) }
                    }
                }
            }
            .chartLegend(position: .bottom, spacing: 6)
            .frame(height: 100)
        }
    }

    // MARK: Details

    /// Four lines; negotiated levels and capacity in mAh live on the
    /// Dashboard's Battery & Charger page, so the panel has room for memory.
    private func details(_ s: PowerSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if s.externalConnected {
                row(L("充电器", "Charger"), s.adapterName ?? s.adapterRatedWatts.map { L("%@ W 充电器", "%@ W charger", "\($0)") } ?? L("已连接", "Connected"))
                if let v = s.inputVolts, let a = s.inputAmps {
                    row(L("输入", "Input"), String(format: "%.2f V × %.2f A", v, a) + L("，损耗 ", ", loss ") + PowerFormat.watts(s.lossWatts))
                }
            }
            row(L("电池", "Battery"), String(format: "%.2f V × %.2f A", s.batteryVolts, s.batteryAmps)
                + (s.temperature.map { String(format: L("，%.1f °C", ", %.1f °C"), $0) } ?? ""))
            if let h = s.health {
                row(L("健康度", "Health"), String(format: "%.0f%%", h * 100)
                    + (s.cycleCount.map { L("，循环 %@ 次", ", %@ cycles", "\($0)") } ?? ""))
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(Palette.caption)
            Spacer()
            Text(value).foregroundStyle(Palette.text).monospacedDigit()
        }
        .font(.system(size: 12))
    }
}
