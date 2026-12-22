import Foundation
import Testing
@testable import Core

/// Hands the sampler prepared snapshots, one per tick.
final class FakeSystemSource: SystemSource, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [SystemSnapshot]
    init(_ snaps: [SystemSnapshot]) { queue = snaps }
    func snapshot() -> SystemSnapshot {
        lock.lock(); defer { lock.unlock() }
        return queue.count > 1 ? queue.removeFirst() : queue[0]
    }
}

@Suite struct SystemStatsTests {
    @Test func historyKeepsTheNewestSamples() {
        var h = SampleHistory(capacity: 3)
        #expect(h.summary == "No history yet")
        for v in [10.0, 20, 30, 40] { h.add(v) }
        #expect(h.values == [20, 30, 40])
        #expect(h.summary == "Now 40 percent, low 20, high 40, average 30")
        h.clear(); #expect(h.values.isEmpty)
    }

    @Test func percentFromCounterDeltas() {
        let p = UsageDelta.percents(from: [1: 100, 2: 500, 3: 0], to: [1: 600, 2: 400, 4: 50], elapsed: 1000)
        #expect(p == [1: 50]) // 2 went backwards (pid reused), 3 ended, 4 is new
        #expect(UsageDelta.percents(from: [1: 0], to: [1: 10], elapsed: 0).isEmpty)
    }

    @Test func pressureLevelsMapToStatus() {
        #expect(MemoryPressure(level: 1) == .normal)
        #expect(MemoryPressure(level: 0) == .normal)
        #expect(MemoryPressure(level: 2) == .warning)
        #expect(MemoryPressure(level: 4) == .critical)
        #expect(MemoryPressure(level: -1) == nil)
        #expect(MemoryPressure.warning.title == "Warning")
    }

    @Test func textFormats() {
        let gb: UInt64 = 1_073_741_824
        #expect(SystemText.bytes(512 * 1_048_576) == "512 MB")
        #expect(SystemText.bytes(UInt64(1.24 * Double(gb))) == "1.24 GB")
        #expect(SystemText.bytes(UInt64(11.1 * Double(gb))) == "11.1 GB")
        #expect(SystemText.bytes(16 * gb) == "16 GB")
        #expect(SystemText.uptime(86_400 + 22 * 3600 + 59) == "Up for 1d 22h")
        #expect(SystemText.uptime(5 * 3600 + 12 * 60) == "Up for 5h 12m")
        #expect(SystemText.uptime(30) == "Up for 0m")
        #expect(SystemText.percent(25.4) == "25%")
        #expect(SystemText.appPercent(3.25) == "3.2%" || SystemText.appPercent(3.25) == "3.3%")
        #expect(SystemText.appPercent(42.6) == "43%")
        let c = SystemText.temperature(48, locale: Locale(identifier: "en_GB"))
        #expect(c.contains("48") && c.contains("°C"))
        let f = SystemText.temperature(48, locale: Locale(identifier: "en_US"))
        #expect(f.contains("118") && f.contains("°F"))
    }

    @Test func appsGroupSortAndCap() {
        let items = [AppUsage(name: "Safari", bundlePath: "/Applications/Safari.app", value: 3), AppUsage(name: "Mail", value: 9),
                     AppUsage(name: "Safari", value: 7), AppUsage(name: "Idle", value: 0.01)]
        let r = AppUsage.ranked(items, minimum: 0.05)
        #expect(r.map(\.name) == ["Safari", "Mail"])
        #expect(r[0].value == 10 && r[0].bundlePath == "/Applications/Safari.app")
        let many = (0..<12).map { AppUsage(name: "A\($0)", value: Double($0 + 1)) }
        #expect(AppUsage.ranked(many).count == SystemSampler.appRows)
        #expect(AppUsage.ranked(many).first?.name == "A11")
    }

    @Test func temperatureKeysAndAverage() {
        let keys = ChipTemperatures.keys(in: [("Tp00", "flt "), ("Te04", "flt "), ("Tg0C", "flt "), ("TG0B", "ioft"), ("TPD0", "flt "), ("TB0T", "flt ")])
        #expect(keys == .init(cpu: ["Tp00", "Te04"], gpu: ["Tg0C"]))
        #expect(ChipTemperatures.keys(in: [("TB0T", "flt ")]) == nil)
        #expect(ChipTemperatures.average(["Tp00": 50, "Tp04": 60, "Tz11": 0]) == 55)
        #expect(ChipTemperatures.average(["Tz11": 0]) == nil)
    }

    @Test func processNamesUseTheirApp() {
        #expect(ProcessReader.name(path: "/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper")
                == ("Claude", "/Applications/Claude.app"))
        #expect(ProcessReader.name(path: "/usr/sbin/cfprefsd") == ("cfprefsd", nil))
        #expect(GPUReader.pid(fromCreator: "pid 680, Safari") == 680)
        #expect(GPUReader.pid(fromCreator: "WindowServer") == nil)
    }

    @MainActor @Test func samplerTurnsSnapshotsIntoRatesAndApps() {
        let s = SystemSampler(source: FakeSystemSource([]))
        let mem = MemoryStats(used: 8, total: 16)
        s.ingest(SystemSnapshot(at: 0, ticks: .init(busy: 0, total: 0), memory: mem, pressureLevel: 1, cpuTemperature: 48, gpuUtilization: 30,
                                gpuClients: [GPUClient(pid: 7, name: "Game", gpuNanos: 0)],
                                processes: [ProcessSample(pid: 7, name: "Game", cpuNanos: 0, footprint: 300), ProcessSample(pid: 8, name: "Mail", cpuNanos: 0, footprint: 500)],
                                uptime: 100))
        #expect(s.latest?.cpuPercent == nil && !s.hasRates)
        #expect(s.memoryApps.map(\.name) == ["Mail", "Game"])
        #expect(s.gpuHistory.values == [30] && s.memoryHistory.values == [50] && s.cpuHistory.values.isEmpty)
        s.ingest(SystemSnapshot(at: 2_000_000_000, ticks: .init(busy: 25, total: 100), memory: mem, pressureLevel: 2, gpuUtilization: 40,
                                gpuClients: [GPUClient(pid: 7, name: "Game", gpuNanos: 600_000_000)],
                                processes: [ProcessSample(pid: 7, name: "Game", cpuNanos: 1_000_000_000, footprint: 300),
                                            ProcessSample(pid: 8, name: "Mail", cpuNanos: 200_000_000, footprint: 500)]))
        #expect(s.latest?.cpuPercent == 25 && s.latest?.pressure == .warning && s.latest?.cpuTemperature == nil)
        #expect(s.cpuApps == [AppUsage(name: "Game", value: 50), AppUsage(name: "Mail", value: 10)])
        #expect(s.gpuApps == [AppUsage(name: "Game", value: 30)])
        #expect(s.cpuHistory.values == [25])
        s.ingest(SystemSnapshot(at: 2_000_000_000))
        #expect(!s.hasRates && s.cpuApps.isEmpty && s.latest?.cpuPercent == nil)
        #expect(s.cpuHistory.values == [25])
    }

    @MainActor @Test func perAppGPUUnavailableIsNil() {
        let s = SystemSampler(source: FakeSystemSource([]))
        s.ingest(SystemSnapshot(at: 0)); s.ingest(SystemSnapshot(at: 1_000))
        #expect(s.gpuApps == nil)
    }

    @MainActor @Test func releaseStopsAndForgets() async {
        let s = SystemSampler(interval: .milliseconds(5), source: FakeSystemSource([SystemSnapshot(at: 0, gpuUtilization: 10)]))
        s.hold("view")
        for _ in 0..<100 where s.latest == nil { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(s.latest?.gpuPercent == 10 && !s.gpuHistory.values.isEmpty)
        s.hold("other")
        s.release("other")
        #expect(s.isSampling && s.latest?.gpuPercent == 10)
        s.release("view")
        #expect(s.latest == nil)
        #expect(!s.isSampling && s.gpuHistory.values.isEmpty)
    }

    @Test func liveSourceReadsThisMac() {
        let snap = LiveSystemSource().snapshot()
        #expect(snap.ticks != nil && snap.memory != nil && !snap.processes.isEmpty)
        #expect(snap.memory!.used <= snap.memory!.total)
    }
}

extension SystemStatsTests {
    @MainActor @Test func samplingFollowsEveryFourStepSubscriberTrace() {
        for trace in 0..<256 {
            let s = SystemSampler(source: FakeSystemSource([SystemSnapshot(at: 0)]))
            var active = Set<String>()
            var n = trace
            for step in 0..<4 {
                let name = n.isMultiple(of: 2) ? "menu" : "panel"
                if n % 4 < 2 {
                    active.insert(name)
                    s.hold(name)
                    s.ingest(SystemSnapshot(at: UInt64(step), gpuUtilization: 25))
                } else {
                    active.remove(name)
                    s.release(name)
                }
                #expect(s.isSampling == !active.isEmpty)
                #expect((s.latest == nil) == active.isEmpty)
                #expect(s.gpuHistory.values.isEmpty == active.isEmpty)
                n /= 4
            }
            for name in active { s.release(name) }
        }
    }
}

extension SystemStatsTests {
    @Test func emptyLimitsProduceEmptyResults() {
        for limit in [Int.min, -1, 0] {
            var h = SampleHistory(capacity: limit)
            h.add(50)
            #expect(h.values.isEmpty)
            #expect(AppUsage.ranked([AppUsage(name: "A", value: 1)], limit: limit).isEmpty)
        }
    }

    @Test func totalCPURequiresConsistentDeltas() {
        let boundaries: [UInt64] = [0, 1, 2, 100, .max - 1, .max]
        for total in boundaries {
            for busy in boundaries where busy <= total {
                for nextTotal in boundaries {
                    for nextBusy in boundaries where nextBusy <= nextTotal {
                        let value = CPUTicks.percent(from: .init(busy: busy, total: total),
                                                     to: .init(busy: nextBusy, total: nextTotal))
                        let valid = nextTotal > total && nextBusy >= busy && nextTotal - nextBusy >= total - busy
                        #expect((value != nil) == valid)
                        if let value { #expect((0...100).contains(value)) }
                    }
                }
            }
        }
    }
}

extension SystemStatsTests {
    @MainActor @Test func restartedSamplerMatchesFreshSamplerEvenWithReusedPID() {
        func sample(_ n: UInt64, gpu: Bool) -> SystemSnapshot {
            SystemSnapshot(at: n * 100, ticks: .init(busy: n * 20, total: n * 50),
                           memory: .init(used: n, total: 100), gpuUtilization: Double(n),
                           gpuClients: gpu ? [.init(pid: 42, name: "Fake", gpuNanos: n * 10)] : nil,
                           processes: [.init(pid: 42, name: "Fake", cpuNanos: n * 30, footprint: n)])
        }
        // No actor suspension. Only the injected snapshots can run between holds.
        for count in [2, SystemSampler.historyLength, SystemSampler.historyLength + 1] {
            for before in [false, true] {
                for after in [false, true] {
                    for first in ["panel", "menu"] {
                        let source = FakeSystemSource([SystemSnapshot(at: 0)])
                        let s = SystemSampler(source: source), fresh = SystemSampler(source: source)
                        let last = first == "menu" ? "panel" : "menu"
                        s.hold(first); s.hold(last)
                        for i in 1...count { s.ingest(sample(UInt64(i), gpu: before)) }
                        s.release(first)
                        #expect(s.hasRates && !s.cpuApps.isEmpty && !s.memoryApps.isEmpty)
                        s.release(last)
                        for step in 0...2 {
                            if step == 1 { s.hold(first) }
                            if step > 0 {
                                let snap = sample(UInt64(count + step), gpu: after)
                                s.ingest(snap); fresh.ingest(snap)
                            }
                            #expect(s.latest == fresh.latest)
                            #expect(s.hasRates == fresh.hasRates)
                            #expect(s.cpuHistory == fresh.cpuHistory)
                            #expect(s.memoryHistory == fresh.memoryHistory)
                            #expect(s.gpuHistory == fresh.gpuHistory)
                            #expect(s.cpuApps == fresh.cpuApps)
                            #expect(s.memoryApps == fresh.memoryApps)
                            #expect(s.gpuApps == fresh.gpuApps)
                        }
                        s.release(first)
                    }
                }
            }
        }
    }
}
