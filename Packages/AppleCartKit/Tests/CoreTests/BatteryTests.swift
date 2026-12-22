import Foundation
import Synchronization
import Testing
@testable import Core

private func props(percent: Int = 80, amps: Int64 = 0, plugged: Int = 1) -> [String: Any] {
    ["CurrentCapacity": percent, "ExternalConnected": plugged, "IsCharging": 0, "CycleCount": 98,
     "Voltage": 12000, "InstantAmperage": NSNumber(value: UInt64(bitPattern: amps)), "TimeRemaining": 65535,
     "PowerTelemetryData": ["SystemLoad": 14655], "AdapterDetails": ["Watts": 94],
     "BatteryData": ["AppleRawCurrentCapacity": 4545, "AppleRawMaxCapacity": 5751, "DesignCapacity": 6249]]
}

private final class LockedProps: @unchecked Sendable {
    private let lock = NSLock()
    private var d: [String: Any]
    init(_ d: [String: Any]) { self.d = d }
    var value: [String: Any] { lock.withLock { d } }
    func edit(_ f: (inout [String: Any]) -> Void) { lock.withLock { f(&d) } }
}

@MainActor
@Suite struct BatteryTests {
    @Test func readsTheValuesTheSystemReports() throws {
        let r = try #require(BatteryReading(properties: props()))
        #expect(r.percent == 80 && r.isPluggedIn && r.cycleCount == 98 && r.adapterWatts == 94)
        #expect(abs(r.measuredPercent! - 79.03) < 0.01)
        #expect(abs(r.capacityVsDesign! - 0.9202) < 0.001)
        #expect(r.systemWatts == 14.655)
        #expect(r.temperatureC == nil && r.minutesRemaining == nil)
    }

    @Test func dischargingAmperageIsNegativeWatts() throws {
        let r = try #require(BatteryReading(properties: props(amps: -1500, plugged: 0)))
        #expect(abs(r.batteryWatts - -18) < 0.001)
    }

    @Test func implausibleBatteryTemperatureIsIgnored() {
        #expect(BatteryReading(properties: ["CurrentCapacity": 50, "Temperature": 3050])?.temperatureC == 30.5)
        #expect(BatteryReading(properties: ["CurrentCapacity": 50, "Temperature": 65535])?.temperatureC == nil)
        #expect(BatteryReading(properties: ["CurrentCapacity": 50, "Temperature": 0])?.temperatureC == nil)
    }

    @Test func noBatteryDataMeansNoReading() {
        #expect(BatteryReading(properties: [:]) == nil)
    }

    @Test func historyKeepsOnlyTheLast24Hours() throws {
        var h = BatteryHistory()
        let now = Date()
        for hoursAgo in [30, 25, 23, 1, 0] {
            h.add(try #require(BatteryReading(properties: props(), date: now.addingTimeInterval(Double(-hoursAgo) * 3600))))
        }
        #expect(h.samples.count == 3)
    }

    @Test func fullDayChartBoundsWorkAndKeepsExtremes() throws {
        var h = BatteryHistory()
        var reading = try #require(BatteryReading(properties: props()))
        let start = reading.date
        for tick in 0..<43_200 {
            reading.date = start.addingTimeInterval(Double(tick * 2))
            reading.percent = [80, 82, 77, 79][tick % 4]
            h.add(reading)
        }
        #expect(h.samples.count <= 480 * 4)
        #expect(h.samples.first?.date == start && h.samples.last?.date == reading.date)
        #expect(h.samples.map(\.percent).min() == 77 && h.samples.map(\.percent).max() == 82)
        #expect(h.samples.map(\.date) == h.samples.map(\.date).sorted())
        reading.date += 3600
        h.add(reading)
        #expect(h.samples.last?.segment == 1)
        #expect(h.samples.allSatisfy { reading.date.timeIntervalSince($0.date) <= BatteryHistory.window })
        reading.date = start
        h.add(reading)
        #expect(h.samples.count == 1)
    }

    @Test func chargeControlKeepsFreshReadingsAtSlowMenuRefresh() {
        let s = BatterySampler(interval: .seconds(20), read: { BatteryReading(properties: props()) })
        s.hold("menuBar")
        defer { s.release("menuBar") }
        #expect(s.samplingInterval == .seconds(20))
        s.hold(BatterySampler.policyHolder)
        #expect(s.samplingInterval == .seconds(5))
        s.interval = .seconds(2)
        #expect(s.samplingInterval == .seconds(2))
        s.interval = .seconds(18)
        s.release(BatterySampler.policyHolder)
        #expect(s.samplingInterval == .seconds(18))
    }

    @Test func processListRunsOnlyForVisibleEnergyWidget() async throws {
        let calls = Mutex(0)
        let s = BatterySampler(interval: .seconds(60), read: { BatteryReading(properties: props()) }, readEnergy: {
            calls.withLock { $0 += 1 }
            return [EnergyUser(pid: 1, name: "Sample", cpu: 6)]
        })
        s.hold(BatterySampler.viewHolder)
        defer { s.release(BatterySampler.viewHolder) }
        try await Task.sleep(for: .milliseconds(20))
        #expect(calls.withLock { $0 } == 0)
        s.setEnergyVisible(true)
        s.setEnergyVisible(true)
        for _ in 0..<100 where s.energyUsers.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(s.energyUsers.first?.name == "Sample")
        #expect(calls.withLock { $0 } == 1)
        s.setEnergyVisible(false)
        #expect(s.energyUsers.isEmpty)
    }

    @Test func psOutputSumsAppsAndSortsBusiestFirst() {
        let out = """
          10 50.0 /Applications/Foo.app/Contents/MacOS/Foo
          11 30.0 /Applications/Foo.app/Contents/Frameworks/Foo Helper.app/Contents/MacOS/Foo Helper
          12 70.0 /usr/sbin/WindowServer
          13 bad line
        """
        let u = EnergyUsers.parse(out)
        #expect(u.map(\.name) == ["Foo", "WindowServer"])
        #expect(u[0].cpu == 80)
    }

    @Test func blockedReadDoesNotBlockPolicyOrPublishAfterRelease() async throws {
        let gate = DispatchSemaphore(value: 0)
        let began = Mutex(false)
        let sampler = BatterySampler(interval: .seconds(60), read: {
            began.withLock { $0 = true }
            _ = gate.wait(timeout: .now() + 5)
            return BatteryReading(properties: props())
        })
        sampler.hold(BatterySampler.policyHolder)
        for _ in 0..<100 where !began.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(began.withLock { $0 })
        let result = await sampler.policyReading()
        #expect(result == nil)
        sampler.release(BatterySampler.policyHolder)
        gate.signal()
        await sampler.finishSampling()
        #expect(sampler.latest == nil && sampler.history.samples.isEmpty)
    }

    @Test func samplerRunsOnlyWhileSomeoneHoldsIt() async {
        let s = BatterySampler(interval: .milliseconds(5)) { BatteryReading(properties: props()) }
        #expect(!s.isSampling)
        s.hold("panel"); s.hold("menubar")
        await s.finishSampling()
        #expect(s.isSampling && s.latest != nil)
        s.release("panel")
        #expect(s.isSampling)
        s.release("menubar")
        #expect(!s.isSampling)
    }

    @Test func unplugShowsAsSoonAsTheAdapterDetailsVanish() async throws {
        let box = LockedProps(props())
        let s = BatterySampler(interval: .seconds(60)) { BatteryReading(properties: box.value) }
        s.hold("t")
        await s.finishSampling()
        #expect(s.latest?.isPluggedIn == true)
        box.edit { $0["AdapterDetails"] = nil }            // macOS still says ExternalConnected = 1 for about a second
        s.release("t"); s.hold("t")
        await s.finishSampling()
        #expect(s.latest?.isPluggedIn == false && s.latest?.isCharging == false)
        s.release("t"); s.hold("t")                        // a second sample in the same lagging window stays unplugged
        await s.finishSampling()
        #expect(s.latest?.isPluggedIn == false)
        box.edit { $0["ExternalConnected"] = 0; $0["AdapterDetails"] = ["Watts": 94] }  // plug back in: details appear before the flag
        s.release("t"); s.hold("t")
        await s.finishSampling()
        #expect(s.latest?.isPluggedIn == true)
        s.release("t")
    }

    @Test func anAdapterThatNeverReportsDetailsFollowsTheFlag() async {
        var d = props()
        d["AdapterDetails"] = nil
        let box = LockedProps(d)
        let s = BatterySampler(interval: .seconds(60)) { BatteryReading(properties: box.value) }
        s.hold("t")
        await s.finishSampling()
        #expect(s.latest?.isPluggedIn == true)
        s.release("t")
    }
}

extension BatteryTests {
    @Test func replacingLastTimestampPreservesEarlierExtrema() throws {
        var r = try #require(BatteryReading(properties: props()))
        let start = r.date
        // Every ordering, including ties, of four distinct timestamps and a correction.
        for code in 0..<3125 {
            var h = BatteryHistory()
            var n = code, expected: [Int] = []
            for tick in [0, 1, 2, 3, 3] {
                r.date = start.addingTimeInterval(Double(tick))
                r.percent = 48 + n % 5
                n /= 5
                if tick == expected.count { expected.append(r.percent) }
                else { expected[tick] = r.percent }
                h.add(r)
            }
            let actual = h.samples.map(\.percent)
            #expect(actual.first == expected.first && actual.last == expected.last)
            #expect(actual.min() == expected.min() && actual.max() == expected.max(), "input \(expected)")
            #expect(actual.count <= 4)
        }
    }
}
