import Darwin
import Foundation

/// Which processes Rill offers to quit or kill. Only the user's own processes
/// are reachable anyway (no privileged helper); on top of that, macOS's own
/// user-session pieces (Finder, Dock, loginwindow, daemons) are left alone,
/// since killing them logs out, blanks the desktop or just respawns them.
public enum ProcessGuard {
    static let protectedPrefixes = [
        "/System/",
        "/usr/libexec/",
        "/usr/sbin/",
        "/sbin/",
        "/Library/Apple/",
    ]

    public static func canTerminate(path: String?, pid: pid_t, selfPID: pid_t = getpid()) -> Bool {
        guard pid > 1, pid != selfPID, let path, path.hasPrefix("/") else { return false }
        return !protectedPrefixes.contains { path.hasPrefix($0) }
    }

    /// Part of macOS itself: under /System, /usr/libexec and the like.
    public static func isSystem(path: String) -> Bool {
        protectedPrefixes.contains { path.hasPrefix($0) }
    }
}

/// One particular run of a process. A pid alone is not enough to act on after
/// a menu or a confirmation: the process may have exited and its pid gone to
/// another one meanwhile.
public struct ProcessIdentity: Equatable, Sendable {
    public let pid: pid_t
    let path: String
    /// Mach ticks at which the process started.
    let started: UInt64

    init(pid: pid_t, path: String, started: UInt64) {
        self.pid = pid
        self.path = path
        self.started = started
    }

    /// The process that has `pid` now; nil when there is none or it isn't the user's.
    public init?(pid: pid_t) {
        var info = rusage_info_v6()
        let ok = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        } == 0
        guard ok, let path = ProcessEnergyReader.path(pid) else { return nil }
        self.init(pid: pid, path: path, started: info.ri_proc_start_abstime)
    }

    /// Still the same process, and one Rill may end.
    public var canTerminateNow: Bool {
        ProcessIdentity(pid: pid) == self && ProcessGuard.canTerminate(path: path, pid: pid)
    }
}
