import Foundation
import Testing
@testable import Core

@MainActor
private final class FakeBlocker: InputBlocker {
    var canBlock = true, startOK = true, started = 0, stopped = 0
    var exit: (@MainActor () -> Void)?
    func start(onExitHeld: @escaping @MainActor () -> Void) -> Bool { started += 1; exit = onExitHeld; return startOK }
    func stop() { stopped += 1 }
}

@MainActor
@Suite struct CleaningModeTests {
    @Test func cleaningModeNeedsPermissionThenLocksAndExitsOnHold() {
        let blk = FakeBlocker(); blk.canBlock = false
        let c = CleaningMode(blocker: blk, sleep: { _ in try await Task.sleep(for: .seconds(3600)) })
        c.start(seconds: 60)
        #expect(c.phase == .needsAccessibility && blk.started == 0)
        blk.canBlock = true
        var changes: [Bool] = []; c.onChange = { changes.append($0) }
        c.start(seconds: 60)
        #expect(c.isActive && blk.started == 1)
        blk.exit?()
        #expect(c.phase == .idle && blk.stopped == 1 && changes == [true, false])
    }

    @Test func cleaningModeEndsOnItsOwnAndHasAHardCap() async throws {
        let blk = FakeBlocker()
        let c = CleaningMode(blocker: blk, sleep: { _ in })  // timer fires immediately
        c.start(seconds: 99_999)
        try await Task.sleep(for: .milliseconds(100))
        #expect(c.phase == .idle && blk.stopped == 1)
        let c2 = CleaningMode(blocker: blk, sleep: { _ in try await Task.sleep(for: .seconds(3600)) })
        c2.start(seconds: 99_999)
        if case .active(let end) = c2.phase { #expect(end.timeIntervalSinceNow <= Double(CleaningMode.maxSeconds) + 1) }
        c2.stop()
        blk.startOK = false; c2.start(seconds: 30)
        #expect(c2.phase == .failed)
    }
}
