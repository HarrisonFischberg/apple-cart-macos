import Foundation
import Testing
@testable import Core

@MainActor
struct HistorySelectionTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func point(_ offset: TimeInterval) -> ProtectionLog.Point {
        .init(date: start + offset, percent: 75, celsius: nil, watts: -3, plugged: false,
              charging: false, monitoring: false, target: 80, observed: nil,
              held: false, over: false, verified: false, gauging: false)
    }

    @Test func selectsOnlyRecordedSamplesAcrossSleepAndAtBounds() {
        let samples = [point(0), point(300), point(3900)]
        func index(_ seconds: TimeInterval) -> Int? {
            ProtectionLog.nearestIndex(to: start + seconds, in: samples)
        }
        #expect(ProtectionLog.nearestIndex(to: start, in: []) == nil)
        #expect(ProtectionLog.nearestIndex(to: start + 1, in: [point(0)]) == 0)
        #expect(index(-60) == 0)
        #expect(index(149) == 0)
        #expect(index(150) == 1)
        #expect(index(300) == 1)
        #expect(index(2099) == 1)
        #expect(index(2101) == 2)
        #expect(index(4500) == 2)
    }

    @Test func nearbyEventsIncludeFiveMinuteBoundariesAndSimultaneousChanges() {
        let events = [-301, -300, 0, 0, 300, 301].enumerated().map { index, seconds in
            ProtectionLog.Event(date: start + Double(seconds), message: String(index))
        }
        #expect(ProtectionLog.nearbyEvents(at: start, in: events).map(\.message) == ["1", "2", "3", "4"])
    }
}
