import AppKit
import Foundation
import Observation
import RillCore

/// Samples power every two seconds: live watts and temperature from the SMC,
/// percent, adapter and capacity from the battery registry every ten seconds.
///
/// Views see new values only while the panel or the Dashboard is showing.
/// Their SwiftUI trees live on in the closed popover and window, and a
/// change published to them re-ran layout every two seconds: 2.4 % of a core
/// hidden, against 0.65 % with nothing ever opened (2026-11-22). Per-app
/// energy is read every 4 s while something shows it and every 20 s otherwise.
/// With the display asleep or the screen locked nothing counts as showing,
/// and power is sampled every ten seconds.
@Observable @MainActor
final class PowerModel {
    private(set) var snapshot: PowerSnapshot?
    private(set) var history = PowerHistory(window: 10 * 60)
    /// Completed minute records for the last 8 days; changes once a minute.
    private(set) var minutes: [MinuteRecord] = []
    /// The minute in progress, for live totals.
    private(set) var partialMinute: MinuteRecord?
    /// Apps using significant energy (hung ones first).
    private(set) var heavyApps: [AppUsage] = []
    /// Every app with measurable activity, for the Apps table.
    private(set) var allApps: [AppUsage] = []
    /// Whole-machine CPU, load and memory; read only while the Dashboard shows.
    private(set) var systemLoad: SystemLoad?
    /// Total CPU % of recent readings (4 s apart), oldest first, for the sparkline.
    private(set) var cpuHistory: [Double] = []
    /// Dock apps holding ≥ 1 GB that haven't been in front for 30 minutes.
    private(set) var idleMemoryApps: [IdleMemoryApp] = []
    /// Memory pressure above normal or heavy swapping; the panel then
    /// suggests quitting `idleMemoryApps`.
    private(set) var memoryTight = false
    /// The Mac's draw by part; nil until first read or without the SMC.
    private(set) var breakdown: PowerBreakdown?
    /// The last sleep on battery.
    private(set) var lastSleep: SleepRecord?
    /// Apps keeping the Mac awake, as of the last energy reading.
    private(set) var sleepBlockers: [SleepBlocker] = []
    /// Today's use against the usual; changes once a minute.
    private(set) var today: TodayEnergy?
    /// False until the first two energy readings give a rate.
    private(set) var energyMeasured = false

    @ObservationIgnored private let energyReader = ProcessEnergyReader()
    @ObservationIgnored private var energyTracker = AppEnergyTracker(timeConstant: 20)
    @ObservationIgnored private let hangDetector = HangDetector()
    @ObservationIgnored private var idleTracker = IdleMemoryTracker(
        idleAfter: ProcessInfo.processInfo.environment["RILL_IDLE_MINUTES"].flatMap(Double.init).map { $0 * 60 } ?? IdleMemoryTracker.idleAfter)
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    /// Responsible pid and bundle path of apps the window server reports hung.
    @ObservationIgnored private var hung: [(pid: pid_t, key: String?)] = []
    @ObservationIgnored private var lastEnergyRead = Date.distantPast
    @ObservationIgnored private let loadReader = SystemLoadReader()
    @ObservationIgnored private var lastLoadRead = Date.distantPast
    @ObservationIgnored private var latestLoad: SystemLoad?
    @ObservationIgnored private var latestCPUHistory: [Double] = []
    static let cpuHistoryLength = 45
    /// The app lists need rebuilding from the tracker before the next publish.
    @ObservationIgnored private var appsDirty = false

    @ObservationIgnored private let store = HistoryStore(directory: ProcessInfo.processInfo.environment["RILL_HISTORY_DIR"].map { URL(fileURLWithPath: $0) })
    @ObservationIgnored private var aggregator = MinuteAggregator(interval: 2)
    @ObservationIgnored private var savedMinutes: [MinuteRecord] = []
    @ObservationIgnored private var minutesDirty = false

    @ObservationIgnored private var latest: PowerSnapshot?
    @ObservationIgnored private var latestHistory = PowerHistory(window: 10 * 60)
    @ObservationIgnored private var registry: PowerSnapshot?
    @ObservationIgnored private var registryDate = Date.distantPast
    @ObservationIgnored private let sensors = LiveSensors()
    @ObservationIgnored private var sleepTracker = SleepTracker()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var smoothed: LiveReading?

    /// Set by the app delegate while the popover or the Dashboard is on screen.
    @ObservationIgnored var popoverVisible = false { didSet { visibilityChanged() } }
    @ObservationIgnored var dashboardVisible = false { didSet { visibilityChanged() } }
    var isVisible: Bool { !screenOff && (popoverVisible || dashboardVisible) }
    /// The display is asleep or the screen is locked: nobody can see Rill.
    @ObservationIgnored private var screenOff = false
    @ObservationIgnored private var interval: TimeInterval = 2
    /// Called after every sample with the latest reading, shown or not.
    @ObservationIgnored var onUpdate: ((PowerSnapshot?) -> Void)?

    /// Seconds between per-app energy readings while something shows them, and while nothing does.
    static let energyIntervalShown: TimeInterval = 4
    static let energyIntervalHidden: TimeInterval = 20
    /// Seconds between samples with the screen off; six still make up a minute record.
    static let screenOffInterval: TimeInterval = 10

    /// A day more than the History page's longest range, so "today against
    /// the last seven days" has seven whole days to look back on.
    private static let minutesKept: TimeInterval = 8 * 86400

    func start(interval: TimeInterval = 2) {
        store.prune()
        savedMinutes = store.load(since: Date().addingTimeInterval(-Self.minutesKept))
        minutes = savedMinutes
        today = TodayEnergy(records: savedMinutes)
        lastSleep = store.loadSleep() ?? SleepRecord.latest(in: savedMinutes)
        watchApps()
        watchSleep()
        watchScreen()
        self.interval = interval
        sample()
        schedule()
    }

    /// Seconds to the next sample at the current pace.
    private var spacing: TimeInterval { screenOff ? Self.screenOffInterval : interval }

    /// Common modes, so an open menu or alert doesn't stop the menu bar
    /// reading and the minute records.
    private func schedule() {
        timer?.invalidate()
        let t = Timer(timeInterval: spacing, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        // Checked again at every slow sample, in case the notification that
        // the screen is back never came.
        if screenOff, !Self.isScreenOff() { setScreenOff(false) } else { sample() }
    }

    private func setScreenOff(_ off: Bool) {
        guard off != screenOff else { return }
        screenOff = off
        schedule()
        guard !off else { return }
        sample()
        visibilityChanged()
    }

    private func watchScreen() {
        let workspace = NSWorkspace.shared.notificationCenter
        // Not documented, but what menu bar apps rely on for the lock screen.
        let system = DistributedNotificationCenter.default()
        let watch: (NotificationCenter, Notification.Name, @escaping @MainActor () -> Bool) -> NSObjectProtocol = { [weak self] center, name, off in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { self?.setScreenOff(off()) }
            }
        }
        // The display can wake to a screen that is still locked.
        workspaceObservers += [
            watch(workspace, NSWorkspace.screensDidSleepNotification) { true },
            watch(workspace, NSWorkspace.screensDidWakeNotification) { Self.isLocked() },
            watch(system, Notification.Name("com.apple.screenIsLocked")) { true },
            watch(system, Notification.Name("com.apple.screenIsUnlocked")) { !Self.isDisplayOn() },
        ]
    }

    private static func isScreenOff() -> Bool { !isDisplayOn() || isLocked() }

    private static func isLocked() -> Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    private static func isDisplayOn() -> Bool {
        NSScreen.screens.contains { screen in
            let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return id.map { CGDisplayIsAsleep($0.uint32Value) == 0 } ?? false
        }
    }

    private func sample() {
        let now = Date()
        // Also the pace for looking again on a Mac without a battery.
        if now.timeIntervalSince(registryDate) >= 10 {
            registry = BatteryReader.read(date: now)
            registryDate = now
        }
        var s = registry
        if let base = s, let raw = sensors?.read() {
            let live = smooth(raw)
            s = base.merging(live, date: now)
        } else {
            s?.date = now
        }
        latest = s
        // The timer fires with up to 0.5 s of slack, so the interval is
        // checked with a little margin.
        let energyInterval = isVisible ? Self.energyIntervalShown : Self.energyIntervalHidden
        if now.timeIntervalSince(lastEnergyRead) >= energyInterval - 1 {
            readEnergy(at: now)
        }
        if let s {
            latestHistory.append(s)
            if let done = aggregator.add(s, spacing: spacing) {
                store.append(done)
                savedMinutes.append(done)
                let cutoff = now.addingTimeInterval(-Self.minutesKept)
                if let first = savedMinutes.first, first.t < cutoff {
                    savedMinutes.removeAll { $0.t < cutoff }
                }
                minutesDirty = true
            }
        }
        followSleep(at: now)
        // Views stay as they are under an open menu, alert or drag, as before.
        if isVisible, RunLoop.main.currentMode == .default { publish() }
        onUpdate?(s)
    }

    /// The app-in-front clock for `idleMemoryApps`. Running apps start
    /// counting now; activations, launches and quits come by notification,
    /// so a brief switch between energy reads still counts.
    private func watchApps() {
        let now = Date()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let key = Self.key(app) { idleTracker.noteSeen(key, at: now) }
        }
        if let front = NSWorkspace.shared.frontmostApplication, let key = Self.key(front) {
            idleTracker.noteActive(key, at: now)
        }
        let center = NSWorkspace.shared.notificationCenter
        let handle: (Notification.Name, @escaping (inout IdleMemoryTracker, String) -> Void) -> NSObjectProtocol = { name, apply in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let key = Self.key(app) else { return }
                MainActor.assumeIsolated { if let self { apply(&self.idleTracker, key) } }
            }
        }
        workspaceObservers = [
            handle(NSWorkspace.didActivateApplicationNotification) { $0.noteActive($1, at: Date()) },
            handle(NSWorkspace.didLaunchApplicationNotification) { $0.noteSeen($1, at: Date()) },
            handle(NSWorkspace.didTerminateApplicationNotification) { $0.forget($1) },
        ]
    }

    private func watchSleep() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers += [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let level = self.sensors?.level() else { return }
                    self.sleepTracker.willSleep(at: Date(), level: level, plugged: self.latest?.externalConnected ?? false)
                }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sleepTracker.didWake() }
            },
        ]
    }

    /// A display that is on tells a real wake from the Mac waking itself.
    private func followSleep(at now: Date) {
        guard sleepTracker.isAsleep, let level = sensors?.level() else { return }
        if let s = sleepTracker.sample(at: now, level: level, plugged: latest?.externalConnected ?? false, displayOn: Self.isDisplayOn()) {
            store.saveSleep(s)
            lastSleep = s
        }
    }

    /// The same key the energy reader groups by: the outermost .app.
    private static func key(_ app: NSRunningApplication) -> String? {
        app.executableURL.map { ProcessEnergyReader.appKey(forExecutable: $0.path) }
    }

    /// Reading ~550 processes costs about a millisecond.
    private func readEnergy(at now: Date) {
        lastEnergyRead = now
        energyTracker.ingest(energyReader.read(), at: now)
        hung = hangDetector.check().map { ($0.processIdentifier, $0.bundleURL?.path) }
        readLoad(at: now)
        appsDirty = true
    }

    /// A few syscalls; also taken at the hidden cadence so that on opening
    /// the CPU share covers at most the last 20 s. The sparkline restarts
    /// after a gap instead of joining across it.
    private func readLoad(at now: Date) {
        if now.timeIntervalSince(lastLoadRead) > 3 * Self.energyIntervalShown {
            latestCPUHistory = []
        }
        lastLoadRead = now
        let load = loadReader.read()
        if let cpu = load.cpuTotal {
            latestCPUHistory.append(cpu)
            if latestCPUHistory.count > Self.cpuHistoryLength { latestCPUHistory.removeFirst() }
        }
        latestLoad = load
    }

    /// Averages the last two samples (about 4 s) to steady the readings.
    /// The Mac's draw is derived from input and battery in `merging`, so the
    /// flow always adds up.
    private func smooth(_ r: LiveReading) -> LiveReading {
        guard let p = smoothed else { smoothed = r; return r }
        // Plugging or unplugging is a step, not noise.
        if (p.inputWatts > 0.5) != (r.inputWatts > 0.5) { smoothed = r; return r }
        var m = r
        m.inputWatts = (p.inputWatts + r.inputWatts) / 2
        m.systemWatts = (p.systemWatts + r.systemWatts) / 2
        m.batteryAmps = (p.batteryAmps + r.batteryAmps) / 2
        smoothed = r
        return m
    }

    /// On opening, the views get everything current at once; the energy
    /// reading is refreshed too when the slower hidden cadence left it stale.
    private func visibilityChanged() {
        // Something opened: don't wait for the next slow sample to notice the screen is back.
        if screenOff, popoverVisible || dashboardVisible, !Self.isScreenOff() { return setScreenOff(false) }
        guard isVisible else { return }
        let now = Date()
        if now.timeIntervalSince(lastEnergyRead) >= Self.energyIntervalShown - 1 {
            readEnergy(at: now)
        }
        appsDirty = true
        breakdown = nil  // don't blend with a reading from the last opening
        publish()
    }

    private func publish() {
        snapshot = latest
        history = latestHistory
        partialMinute = aggregator.partial()
        if minutesDirty {
            minutes = savedMinutes
            today = TodayEnergy(records: savedMinutes)
            minutesDirty = false
        }
        if popoverVisible {
            let parts = sensors?.breakdown().smoothed(from: breakdown)
            if parts != breakdown { breakdown = parts }
        }
        if appsDirty {
            refreshApps()
            appsDirty = false
        }
    }

    /// Rebuilds the app lists from the tracker, once per energy reading.
    private func refreshApps() {
        let all = energyTracker.usages().map(markHung)
        let stuck = hungUsages(from: all)
        let stuckKeys = Set(stuck.map(\.key))
        // Hung apps first: they need attention even at 0 W.
        let heavy = stuck + all.filter { energyTracker.isHeavy($0.key) && !stuckKeys.contains($0.key) }
        if heavy != heavyApps { heavyApps = heavy }
        if !energyMeasured, !all.isEmpty { energyMeasured = true }
        let dock = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
        // Activation is notified once; an app kept in front for hours is still in use.
        if let front = NSWorkspace.shared.frontmostApplication, let key = Self.key(front) {
            idleTracker.noteActive(key, at: Date())
        }
        let idle = idleTracker.idle(among: all.filter { dock.contains($0.responsiblePID) && AppActions.canQuit($0) }, at: Date())
        if idle != idleMemoryApps { idleMemoryApps = idle }
        let tight = latestLoad?.memoryTight ?? false
        if tight != memoryTight { memoryTight = tight }
        // The panel shows memory too, so the load goes out whenever anything is visible.
        if latestLoad != systemLoad { systemLoad = latestLoad }
        if popoverVisible {
            let blockers = SleepBlockers.read()
            if blockers != sleepBlockers { sleepBlockers = blockers }
        }
        if dashboardVisible {
            if latestCPUHistory != cpuHistory { cpuHistory = latestCPUHistory }
            let everything = stuck + all.filter { !stuckKeys.contains($0.key) }
            if everything != allApps { allApps = everything }
        }
        AppIdentity.keepOnly(Set(all.map(\.key)).union(stuckKeys).union(sleepBlockers.map(\.key)))
    }

    private func markHung(_ u: AppUsage) -> AppUsage {
        var u = u
        u.unresponsive = hung.contains { $0.pid == u.responsiblePID || $0.key == u.key }
        return u
    }

    /// One entry per hung app, taken from the tracker when it has one.
    private func hungUsages(from all: [AppUsage]) -> [AppUsage] {
        hung.map { h in
            if let u = all.first(where: { $0.unresponsive && ($0.responsiblePID == h.pid || $0.key == h.key) }) { return u }
            var u = AppUsage(key: h.key ?? "pid \(h.pid)", responsiblePID: h.pid, watts: 0)
            u.unresponsive = true
            return u
        }
    }
}
