import Foundation
import Synchronization
import Testing
@testable import Core

@MainActor @Suite struct ReviewStateTests {
    @Test func missingBatteryRetriesWithoutChangingTheLastReading() async throws {
        let reading = try #require(BatteryReading(properties: [
            "CurrentCapacity": 62, "ExternalConnected": 1, "IsCharging": 1,
            "InstantAmperage": 1300, "Voltage": 12000, "AdapterDetails": ["Watts": 96],
            "PowerTelemetryData": ["SystemLoad": 14200]
        ]))
        let feed = Mutex<BatteryReading?>(nil)
        let s = BatterySampler(read: { feed.withLock { $0 } })
        s.hold("review")
        await s.finishSampling()
        #expect(s.readingUnavailable && s.latest == nil && s.isSampling)
        s.release("review")
        feed.withLock { $0 = reading }
        s.hold("review")
        await s.finishSampling()
        #expect(!s.readingUnavailable && s.latest?.percent == 62)
        #expect(s.currentReading?.percent == 62)
        let supply = FlowExplain.make(.charger, reading: s.latest, pausedAt: nil, streams: [])
        #expect(supply.value == "29.8 W")
        #expect(supply.facts.contains("Charger rating: 96 W"))
        s.release("review")
        feed.withLock { $0 = nil }
        s.hold("review")
        #expect(s.currentReading == nil)
        await s.finishSampling()
        #expect(s.currentReading == nil)
        #expect(s.readingUnavailable && s.latest?.percent == 62)
        s.release("review")
        #expect(!s.isSampling)
    }
}
