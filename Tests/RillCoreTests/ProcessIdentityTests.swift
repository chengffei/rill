import XCTest
@testable import RillCore

/// Only ever touches a child process it starts itself.
final class ProcessIdentityTests: XCTestCase {
    func testFollowsOneRunOfAProcess() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["60"]
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let pid = child.processIdentifier
        let id = try XCTUnwrap(ProcessIdentity(pid: pid))
        XCTAssertEqual(id.path, "/bin/sleep")
        XCTAssertTrue(id.canTerminateNow)
        // The same pid with another start time or program is another process.
        XCTAssertFalse(ProcessIdentity(pid: pid, path: id.path, started: id.started - 1).canTerminateNow)
        XCTAssertFalse(ProcessIdentity(pid: pid, path: "/bin/cat", started: id.started).canTerminateNow)
        child.terminate()
        child.waitUntilExit()
        XCTAssertFalse(id.canTerminateNow)
        XCTAssertNil(ProcessIdentity(pid: pid))
    }

    func testRillItselfIsNeverATarget() throws {
        XCTAssertFalse(try XCTUnwrap(ProcessIdentity(pid: getpid())).canTerminateNow)
    }
}
