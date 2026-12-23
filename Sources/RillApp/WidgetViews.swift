import RillCore
import SwiftUI

/// A widget's first line: title on the left, its main figure on the right.
private struct WidgetHeader: View {
    let title: String
    let value: String
    var tint: Color = .primary

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint)
        }
    }
}

private struct WidgetNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The Mac's draw split into chip, display, USB ports and the rest.
struct BreakdownWidget: View {
    let breakdown: PowerBreakdown?
    let systemWatts: Double

    private struct Part: Identifiable {
        let name: String
        let watts: Double
        let color: Color
        var id: String { name }
    }

    private func parts(_ b: PowerBreakdown) -> [Part] {
        var out: [Part] = []
        if let w = b.chip { out.append(Part(name: L("芯片", "Chip"), watts: w, color: Palette.system)) }
        if let w = b.display, w >= 0.05 { out.append(Part(name: L("屏幕", "Display"), watts: w, color: .teal)) }
        // Idle ports read about 0.1 W; list them once something draws power.
        if let w = b.usb, w >= 0.5 { out.append(Part(name: "USB", watts: w, color: .orange)) }
        out.append(Part(name: L("其他", "Other"), watts: max(0, systemWatts - out.reduce(0) { $0 + $1.watts }), color: .gray))
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(title: PanelWidget.breakdown.title, value: PowerFormat.watts(systemWatts))
            if let b = breakdown, !b.isEmpty {
                let parts = parts(b)
                let total = max(parts.reduce(0) { $0 + $1.watts }, 0.1)
                GeometryReader { g in
                    HStack(spacing: 0) {
                        ForEach(parts) { p in
                            Rectangle().fill(p.color).frame(width: g.size.width * p.watts / total)
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 6)
                HStack(spacing: 12) {
                    ForEach(parts) { p in
                        HStack(spacing: 4) {
                            Circle().fill(p.color).frame(width: 6, height: 6)
                            Text(p.name).foregroundStyle(Color.secondary)
                            Text(PowerFormat.watts(p.watts)).monospacedDigit()
                        }
                        .lineLimit(1)
                    }
                }
                .font(.system(size: 11))
                .minimumScaleFactor(0.8)
            } else {
                WidgetNote(L("这台 Mac 没有提供分项读数", "This Mac doesn’t report power by part"))
            }
        }
        .help(L("来自系统传感器。「其他」包括内存、硬盘、无线、扬声器和供电损耗。",
                "From the Mac’s own sensors. Other covers memory, storage, wireless, speakers and conversion losses."))
    }
}

/// The last sleep on battery: points lost, when, and the hourly rate.
struct SleepWidget: View {
    let sleep: SleepRecord?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let s = sleep {
                WidgetHeader(title: PanelWidget.sleep.title, value: String(format: "%.1f%%", s.lost),
                             tint: s.isHigh ? .orange : .primary)
                WidgetNote(L("%1$@，每小时 %2$@", "%1$@, %2$@ per hour", interval(s), String(format: "%.1f%%", s.lostPerHour)))
                if s.isHigh {
                    WidgetNote(L("比正常快，合盖前看看哪些应用在阻止睡眠", "Faster than normal. Check what prevents sleep before closing the lid"))
                }
            } else {
                WidgetHeader(title: PanelWidget.sleep.title, value: "–", tint: .secondary)
                WidgetNote(L("用电池睡眠超过 30 分钟后显示", "Appears after 30 minutes asleep on battery"))
            }
        }
        .help(L("最近一次用电池的睡眠。接着充电器的睡眠和不到 30 分钟的不算。",
                "The last sleep on battery. Sleeps on a charger or under 30 minutes don’t count."))
    }

    private func interval(_ s: SleepRecord) -> String {
        let f = DateIntervalFormatter()
        f.locale = Locale(identifier: AppSettings.current == .zh ? "zh-Hans" : AppSettings.current.rawValue)
        f.dateTemplate = "MdHm"
        return f.string(from: s.start, to: s.end)
    }
}

/// Apps holding the Mac or its display awake. Click one to quit it.
struct SleepBlockersWidget: View {
    let blockers: [SleepBlocker]
    private static let limit = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(PanelWidget.blockers.title).font(.system(size: 13, weight: .semibold))
                Spacer()
                if blockers.isEmpty {
                    Text(L("没有", "None"))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondary)
                } else if blockers.count > Self.limit {
                    Text("+\(blockers.count - Self.limit)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.secondary)
                }
            }
            ForEach(blockers.prefix(Self.limit)) { b in
                let info = AppIdentity.info(for: AppUsage(key: b.key, responsiblePID: b.responsiblePID, watts: 0))
                Button { AppActions.showMenu(for: b) } label: {
                    HStack(spacing: 6) {
                        Image(nsImage: info.icon).resizable().frame(width: 18, height: 18)
                        Text(info.name)
                        if let tool = b.tool {
                            Text(tool.name).foregroundStyle(Color.secondary)
                        }
                        Spacer(minLength: 8)
                        Text((b.keepsDisplayOn ? L("屏幕常亮，", "Display on, ") : "") + IdleFormat.since(b.since))
                            .foregroundStyle(Color.secondary)
                            .monospacedDigit()
                    }
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .help(L("这些应用让 Mac 闲置时不自动睡眠，时间是已持续多久。合上盖子通常仍会睡眠。",
                "These apps keep the Mac from sleeping when idle, and for how long so far. Closing the lid usually still puts it to sleep."))
    }
}

/// Energy used today, against the same time on the last seven days.
struct TodayWidget: View {
    let today: TodayEnergy?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            WidgetHeader(title: PanelWidget.today.title, value: today.map { EnergyStats.format(wh: $0.wh) } ?? "–")
            WidgetNote(note)
        }
    }

    private var note: String {
        guard let change = today?.change else {
            return L("记录满 3 天后和平时对比", "Compared with your usual after 3 days of records")
        }
        let percent = "\(Int((abs(change) * 100).rounded()))%"
        if abs(change) < 0.05 { return L("和近 7 天同一时刻差不多", "About the same as the last 7 days by this time") }
        return change > 0 ? L("比近 7 天同一时刻多 %@", "%@ more than the last 7 days by this time", percent)
                          : L("比近 7 天同一时刻少 %@", "%@ less than the last 7 days by this time", percent)
    }
}
