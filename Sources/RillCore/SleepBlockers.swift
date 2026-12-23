import Foundation
import IOKit.pwr_mgt

/// An app keeping the Mac or its display from sleeping when idle.
public struct SleepBlocker: Equatable, Identifiable, Sendable {
    /// Same key as `AppUsage`: the outermost .app, else the executable.
    public var key: String
    public var responsiblePID: pid_t
    /// The process holding the assertion, when it isn't part of the app
    /// itself (a terminal's `caffeinate`).
    public var tool: (pid: pid_t, name: String)?
    public var keepsDisplayOn: Bool
    public var since: Date
    public var id: String { key }

    public static func == (a: Self, b: Self) -> Bool {
        a.key == b.key && a.responsiblePID == b.responsiblePID && a.tool?.pid == b.tool?.pid
            && a.keepsDisplayOn == b.keepsDisplayOn && a.since == b.since
    }
}

public enum SleepBlockers {
    /// What one held assertion says, from IOKit's dictionary.
    struct Held {
        var pid: pid_t
        var type: String
        var since: Date

        init?(_ d: [String: Any], owner: pid_t) {
            guard let type = d["AssertType"] as? String, (d["AssertLevel"] as? Int ?? 255) > 0 else { return nil }
            self.type = type
            // Audio playback is held by coreaudiod for the app that plays.
            pid = (d["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value ?? owner
            since = d["AssertStartWhen"] as? Date ?? Date()
        }
    }

    private static let displayTypes: Set = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]
    private static let systemTypes: Set = ["PreventUserIdleSystemSleep", "PreventSystemSleep", "NoIdleSleepAssertion"]

    /// Reading needs no privileges.
    public static func read() -> [SleepBlocker] {
        var out: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&out) == kIOReturnSuccess,
              let all = out?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        let held = all.flatMap { owner, list in list.compactMap { Held($0, owner: owner.int32Value) } }
        return group(held, selfPID: getpid(), path: ProcessEnergyReader.path, owner: ProcessEnergyReader.responsiblePID)
    }

    /// One entry per app: those keeping the display on first, then the
    /// longest-running. macOS's own daemons hold assertions all the time
    /// (Handoff, powerd) and are left out; its apps (Music) are not.
    static func group(_ held: [Held], selfPID: pid_t, path: (pid_t) -> String?, owner: (pid_t) -> pid_t) -> [SleepBlocker] {
        var apps: [String: SleepBlocker] = [:]
        for h in held where h.pid != selfPID && (displayTypes.contains(h.type) || systemTypes.contains(h.type)) {
            guard let own = path(h.pid),
                  own.hasPrefix("/System/Applications/") || !ProcessGuard.isSystem(path: own) else { continue }
            let app = owner(h.pid)
            let key = ProcessEnergyReader.appKey(forExecutable: path(app) ?? own)
            let isTool = h.pid != app && !own.hasPrefix(key + "/")
            let b = SleepBlocker(key: key, responsiblePID: app,
                                 tool: isTool ? (h.pid, ProcessEnergyReader.displayName(forExecutable: own)) : nil,
                                 keepsDisplayOn: displayTypes.contains(h.type), since: h.since)
            guard var e = apps[key] else { apps[key] = b; continue }
            e.keepsDisplayOn = e.keepsDisplayOn || b.keepsDisplayOn
            if b.since < e.since { e.since = b.since; e.tool = b.tool }
            apps[key] = e
        }
        return apps.values.sorted {
            $0.keepsDisplayOn != $1.keepsDisplayOn ? $0.keepsDisplayOn : ($0.since, $0.key) < ($1.since, $1.key)
        }
    }
}
