import Testing
@testable import Core

@MainActor
private final class FakeAudio: AudioOutput {
    var level: Float? = 0.9
    var handlers: [Int: @MainActor () -> Void] = [:]
    var next = 1
    func volume() -> Float? { level }
    func setVolume(_ v: Float) { level = v }
    func observeDeviceChanges(_ handler: @escaping @MainActor () -> Void) -> Int { defer { next += 1 }; handlers[next] = handler; return next }
    func stopObserving(_ token: Int) { handlers[token] = nil }
    func plugInHeadphones() { handlers.values.forEach { $0() } }
}

@MainActor
@Suite struct VolumeGuardDeviceTests {
    @Test func volumeIsLoweredOnDeviceChangeButNeverRaised() {
        let a = FakeAudio()
        let g = VolumeGuard(audio: a, maxPercent: { 70 })
        g.start()
        a.plugInHeadphones()
        #expect(a.level == 0.7 && g.lastLowered?.from == 90 && g.lastLowered?.to == 70)
        a.level = 0.3
        a.plugInHeadphones()
        #expect(a.level == 0.3)
    }

    @Test func noVolumeControlMeansNothingHappens() {
        let a = FakeAudio(); a.level = nil
        let g = VolumeGuard(audio: a, maxPercent: { 50 })
        g.start(); a.plugInHeadphones()
        #expect(g.lastLowered == nil)
    }

    @Test func stoppingRemovesTheListener() {
        let a = FakeAudio()
        let g = VolumeGuard(audio: a, maxPercent: { 50 })
        g.start(); g.start()
        #expect(a.handlers.count == 1 && g.isWatching)
        g.stop()
        #expect(a.handlers.isEmpty && !g.isWatching)
        a.plugInHeadphones()
        #expect(a.level == 0.9)
    }
}
