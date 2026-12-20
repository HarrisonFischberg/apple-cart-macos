import Foundation
import Observation

extension ChargeLimitState {
    public var helperLabel: String {
        switch helperStatus {
        case .ready: "Ready"
        case .notInstalled: "Not installed"
        case .needsApproval: "Approval needed"
        case .outdated: "Update needed"
        case .unreachable: "Unreachable"
        case .unsupported: "Unsupported"
        }
    }

    public func recent(_ now: Date) -> Bool {
        running && lastSample.map { abs(now.timeIntervalSince($0)) <= 15 } == true
    }

    func recentLimit(at now: Date) -> NativeLimitReading? {
        guard let checkedAt, abs(now.timeIntervalSince(checkedAt)) <= 45 else { return nil }
        return observed
    }

    public func systemLimit(at now: Date) -> String {
        guard let observed = recentLimit(at: now) else { return "Unverified" }
        if observed.overrideActive == true { return "Temporary override" }
        if !observed.enabled { return "Off" }
        guard let value = observed.limit else { return "Unverified" }
        return "\(value)%" + (native && plannedLimit == value && !unverified ? " · Verified" : "")
    }

    @MainActor public func heatStatus(_ settings: ChargeLimitSettings, reading r: BatteryReading?, at time: Date)
        -> String
    {
        if monitoring || settings.monitorOnly { return "Monitoring only" }
        if !settings.heatProtection { return "Off" }
        guard recent(time), let r, r.temperatureC != nil else { return "No fresh temperature" }
        guard helperStatus == .ready else { return "Helper unavailable" }
        if commandFailed || waitingForWake { return "Unverified" }
        if heatPausedAtC != nil && chargerCut { return "Charging paused" }
        if !r.isPluggedIn { return "On battery" }
        if r.limitLevel <= ChargePolicy.heatFloor { return "Low charge exception" }
        if heatCooldown { return "Resume interval" }
        return heatRequested ? "Above threshold" : "Watching"
    }

    @MainActor public func issue(settings: ChargeLimitSettings, reading r: BatteryReading?, at time: Date) -> String? {
        if restorePending { return "Previous charging settings could not be confirmed." }
        guard running else { return nil }
        guard recent(time), let r else { return "Waiting for fresh battery data." }
        if monitoring || settings.monitorOnly { return nil }
        if chargingNotResumed { return Self.notResumedText }
        if chargingAboveTarget {
            if gaugingDetected { return "macOS logged a calibration request and suspended the limit." }
            if recentLimit(at: time)?.overrideActive == true { return "Charging past the limit during a macOS override." }
            return "Charging above \(target)%. The cause is unconfirmed."
        }
        if settings.heatProtection {
            if r.temperatureC == nil { return "Heat protection unavailable. No temperature reading." }
            if helperStatus != .ready { return "Heat protection unavailable. Check the helper." }
        }
        if commandFailed || waitingForWake { return reasonText }
        if native {
            if recentLimit(at: time)?.overrideActive == true { return "macOS reports a temporary charge override." }
            if unverified || checkedAt.map({ abs(time.timeIntervalSince($0)) > 45 }) ?? true {
                return "Charge limit unverified. Check macOS Battery settings."
            }
        } else if settings.effectiveLimit < 100 && helperStatus != .ready {
            return reasonText
        }
        return nil
    }
}

/// Local, bounded records. Five-minute observations are distinct from events.
/// Missing data stays missing, including sleep, quit and missed samples.
@MainActor @Observable public final class ProtectionLog {
    public struct Point: Codable, Sendable {
        public let date: Date
        public let percent: Int
        public let celsius: Double?
        public let watts: Double
        public let plugged, charging, monitoring: Bool
        public let target: Int
        public let observed: Int?
        public let held, over: Bool
        public let verified, gauging: Bool
    }
    public struct Event: Codable, Sendable {
        public let date: Date
        public let message: String
    }
    private static let week: TimeInterval = 7 * 86400
    private let defaults: UserDefaults
    public private(set) var points: [Point] = []
    public private(set) var events: [Event] = []
    public private(set) var started: Date?
    public private(set) var enabled: Bool
    private let key = "battery.history.v1"
    // The v1 array remains a readable checkpoint. Between checkpoints save
    // only the latest hour of samples, anchored to the exact base it extends.
    private struct Tail: Codable, Sendable {
        let base: Date
        let samples: [Point]
    }
    @ObservationIgnored private var base: Date?
    @ObservationIgnored private var pending: [Point] = []
    @ObservationIgnored private var writer: Task<Void, Never>?
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var checkpointRequested = false
    public private(set) var saveFailed = false

    public var elapsed: TimeInterval {
        guard let started, let latest = points.last else { return 0 }
        return max(0, latest.date.timeIntervalSince(started))
    }
    public var fraction: Double { min(1, elapsed / Self.week) }

    public func begin(at time: Date) {
        guard enabled else { return }
        if defaults.bool(forKey: key + ".running") {
            event("Prior session ended without a recorded stop", at: time)
        }
        defaults.set(true, forKey: key + ".running")
        event("Battery tool started", at: time)
    }

    public func end(at time: Date) {
        guard enabled else { return }
        defaults.removeObject(forKey: key + ".running")
        event("Battery tool stopped", at: time)
    }
    private var prior: String?
    public init(defaults: UserDefaults) {
        self.defaults = defaults
        enabled = defaults.object(forKey: "battery.record") as? Bool ?? true
        guard enabled else { return }
        let decoder = PropertyListDecoder()
        if let data = defaults.data(forKey: key), let stored = try? decoder.decode([Point].self, from: data) {
            points = stored
            base = stored.last?.date
            if let bytes = defaults.data(forKey: key + ".tail"),
               let tail = try? decoder.decode(Tail.self, from: bytes), tail.base == base {
                pending = tail.samples.filter { $0.date > tail.base }
                points.append(contentsOf: pending)
            }
        }
        if let data = defaults.data(forKey: key + ".events"), let stored = try? decoder.decode([Event].self, from: data)
        {
            events = stored
        }
        started = defaults.object(forKey: key + ".start") as? Date
        prune(.now)
        if let base, base > Date.now || points.isEmpty {
            self.base = nil
            pending = []
        }
    }

    public func setEnabled(_ on: Bool) {
        enabled = on
        defaults.set(on, forKey: "battery.record")
        if !on { clear() }
    }
    public func clear() {
        // Detached work only produces bytes. A cancelled writer cannot repopulate defaults.
        writer?.cancel()
        writer = nil
        dirty = false
        checkpointRequested = false
        saveFailed = false
        base = nil
        pending = []
        points = []
        events = []
        started = nil
        prior = nil
        for suffix in ["", ".tail", ".events", ".start", ".running"] { defaults.removeObject(forKey: key + suffix) }
    }
    private func prune(_ now: Date) {
        let earliest = now.addingTimeInterval(-Self.week)
        if let first = points.first, let last = points.last, first.date <= earliest || last.date > now {
            if last.date > now { checkpointRequested = true }
            points.removeAll { $0.date <= earliest || $0.date > now }
        }
        events.removeAll { $0.date < earliest || $0.date > now }
    }
    public func event(_ message: String, at time: Date) {
        guard enabled else { return }
        prune(time)
        events.append(Event(date: time, message: message))
        if events.count > 300 { events.removeFirst(events.count - 300) }
        defaults.set(try? PropertyListEncoder().encode(events), forKey: key + ".events")
    }
    public func sample(_ r: BatteryReading, state: ChargeLimitState, at time: Date) {
        guard enabled, abs(time.timeIntervalSince(r.date)) <= 15 else { return }
        let phase =
            state.chargerCut ? "Charger paused" : r.isCharging ? "Charging" : r.isPluggedIn ? "AC power" : "On battery"
        if phase != prior {
            event(phase, at: time)
            prior = phase
        }
        if let previous = points.last, (0..<300).contains(time.timeIntervalSince(previous.date)) { return }
        if started == nil || started! > time {
            started = time
            defaults.set(time, forKey: key + ".start")
        }
        if let previous = points.last, time.timeIntervalSince(previous.date) > 600 {
            event("Sampling gap · \(Int(time.timeIntervalSince(previous.date)/60)) min", at: time)
        }
        prune(time)
        let point = Point(
                date: time, percent: r.percent, celsius: r.temperatureC, watts: r.batteryWatts,
                plugged: r.isPluggedIn, charging: r.isCharging, monitoring: state.monitoring,
                target: state.target, observed: state.observed?.limit,
                held: state.holdingAt != nil, over: state.chargingAboveTarget,
                verified: state.native && !state.unverified && state.plannedLimit != nil
                    && state.observed?.limit == state.plannedLimit,
                gauging: state.gaugingDetected)
        points.append(point)
        pending.append(point)
        enqueue()
    }

    private func enqueue() {
        dirty = true
        guard writer == nil else { return }
        writer = Task {
            while dirty {
                dirty = false
                let full = checkpointRequested || base == nil || pending.count >= 12
                checkpointRequested = false
                let batch = full ? points : pending
                let anchor = full ? nil : base
                let count = pending.count
                let data = await Task.detached(priority: .utility) {
                    let encoder = PropertyListEncoder()
                    if let anchor { return try? encoder.encode(Tail(base: anchor, samples: batch)) }
                    return try? encoder.encode(batch)
                }.value
                guard !Task.isCancelled else { return }
                guard let data else {
                    saveFailed = true
                    checkpointRequested = true
                    continue
                }
                saveFailed = false
                if full {
                    defaults.set(data, forKey: key)
                    // A crash between these operations leaves a mismatched tail, ignored on open.
                    defaults.removeObject(forKey: key + ".tail")
                    base = batch.last?.date
                    pending.removeFirst(count)
                } else {
                    defaults.set(data, forKey: key + ".tail")
                }
            }
            writer = nil
        }
    }

    /// Finish a clean shutdown with every reading available to older builds.
    public func flush(checkpoint: Bool = true) async {
        await writer?.value
        if checkpoint && enabled && !pending.isEmpty {
            checkpointRequested = true
            enqueue()
            await writer?.value
        }
    }

    public var report: String { Self.csv(points) }

    public func export(to url: URL) async throws {
        try await Task.detached(priority: .utility) { [points] in
            try Self.csv(points).write(to: url, atomically: true, encoding: .utf8)
        }.value
    }

    private nonisolated static func csv(_ points: [Point]) -> String {
        var lines = [
            "time,charge_percent,battery_c,battery_w,ac,charging,monitor_only,target_percent,system_limit_percent,held,above_target,verified_limit,gauging_event"
        ]
        let iso = ISO8601DateFormatter()
        for p in points {
            let t = p.celsius.map { String($0) } ?? ""
            let limit = p.observed.map { String($0) } ?? ""
            lines.append(
                "\(iso.string(from:p.date)),\(p.percent),\(t),\(p.watts),\(p.plugged),\(p.charging),\(p.monitoring),\(p.target),\(limit),\(p.held),\(p.over),\(p.verified),\(p.gauging)"
            )
        }
        return lines.joined(separator: "\n")
    }
}

/// Require both an explicit gauging request and subsequent active suspension.
/// Missing, redacted, ambiguous and later inactive messages are inconclusive.
public enum GaugingEvidence {
    public static func confirmed(_ messages: String) -> Bool {
        var requested = false
        var active = false
        for line in messages.split(whereSeparator: \.isNewline) {
            if line.contains("periodicChargeToFullCheck run gauging mitigation policy") {
                requested = true
                active = false
            }
            if let range = line.range(of: "SOC limit policy suspend due to mitigation active:") {
                let value = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
                active = requested && value == "1"
                if !active { requested = false }
            }
        }
        return active
    }
}
