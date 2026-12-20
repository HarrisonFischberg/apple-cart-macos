import Foundation
import IOKit
import IOKit.ps
import Observation
import os

/// One reading of the battery, all values straight from the system.
extension BatteryReading {
    /// While the limiter holds the charger off, the Mac runs wholly from the battery. One telemetry sample can still say
    /// the battery is charging; the map shows the held truth: the battery covers the Mac's whole load, nothing charges.
    /// The charge to show people: the battery's own figure (macOS rounds and can lag by several points while the battery
    /// drains, for example in a hold), except that a full battery on a charger reads 100.
    public var shownPercent: Double {
        guard let m = measuredPercent else { return Double(percent) }
        if percent >= 100 && batteryWatts >= -0.5 { return 100 }
        return min(max(m, 0), 100)
    }
    /// `shownPercent` as text: one decimal, no decimal at exactly 100.
    public var shownPercentText: String { shownPercent >= 100 ? "100%" : String(format: "%.1f%%", shownPercent) }

    /// Unplugged, the battery is the only source: if no current was read yet the Mac is drawing power, the battery is
    /// giving what the Mac uses (never "idle", which would leave the Mac's power coming from nowhere). Called again when
    /// the sampler decides the charger has just gone, a second before macOS says so and while the current still reads 0.
    public mutating func fillUnpluggedDrain() {
        if !isPluggedIn, abs(batteryWatts) < 0.05, let load = systemWatts, load > 0.05 { batteryWatts = -load }
    }

    public func whileHeld() -> BatteryReading {
        guard isPluggedIn else { return self }
        var r = self
        r.batteryWatts = -(systemWatts ?? max(-batteryWatts, 0))
        r.isCharging = false
        r.adapterLossWatts = nil // a charger held off has no conversion loss to report
        return r
    }
}

public struct BatteryReading: Sendable, Equatable {
    public var date: Date
    public var percent: Int              // as macOS shows it
    public var measuredPercent: Double?  // raw charge / raw max, no rounding by macOS
    /// The level the charge limit compares against: the same figure the app shows (`shownPercent`), so the limit holds the
    /// number on screen. macOS's own percentage can sit several points above the battery's real charge, charging or not.
    public var limitLevel: Int { Int(shownPercent.rounded()) }
    public var isPluggedIn: Bool
    public var isCharging: Bool
    public var cycleCount: Int?
    public var temperatureC: Double?     // nil when neither the battery entry nor the SMC gives it
    public var magSafeLight: MagSafeLight = .notAvailable // read only, from the SMC (readWithSensors)
    public var capacityVsDesign: Double? // measured full charge / design capacity, 0...1
    public var batteryWatts: Double      // + charging, - discharging
    public var systemWatts: Double?      // what the Mac is using
    public var adapterWatts: Int?
    public var minutesRemaining: Int?
    public var adapterVolts: Double?     // the charger's negotiated voltage
    public var adapterAmps: Double?      // the charger's current limit
    public var usbOutWatts: Double?      // power this Mac hands to devices on its USB-C ports (PowerOutDetails), nil when not reported
    public var adapterLossWatts: Double? // lost as heat in the charger path (PowerTelemetryData.AdapterEfficiencyLoss)
    /// The iPhone or iPad this Mac is powering over USB, by the name it gives ("iPhone"). Filled by `BatteryReader.read()` from
    /// the USB tree, and only when exactly one port gives power and exactly one such device is attached, so it is never a guess.
    public var usbDeviceName: String?
    /// That device's own battery level, 0...100, as it reports it over USB-C power delivery (FedDetails). nil when it does not.
    public var usbDeviceCharge: Int?
    /// How many USB-C ports are giving power right now (PowerOutDetails entries above 0 W).
    public var usbPoweredPorts = 0
    /// Positive readings in report order. Index is not a physical port identifier.
    public private(set) var usbLoads: [Double] = []

    /// Builds a reading from the AppleSmartBattery property dictionary (top level plus nested BatteryData).
    public init?(properties d: [String: Any], date: Date = Date()) {
        func int(_ x: Any?) -> Int? { (x as? NSNumber)?.intValue }
        guard let percent = int(d["CurrentCapacity"]) else { return nil }
        let bd = d["BatteryData"] as? [String: Any] ?? [:]
        self.date = date
        self.percent = percent
        isPluggedIn = int(d["ExternalConnected"]) == 1
        isCharging = int(d["IsCharging"]) == 1
        cycleCount = int(d["CycleCount"]) ?? int(bd["CycleCount"])
        if let t = int(d["Temperature"]), (1...90).contains(Double(t) / 100) { temperatureC = Double(t) / 100 } // same filter as the SMC path
        if let raw = int(bd["AppleRawCurrentCapacity"]), let max = int(bd["AppleRawMaxCapacity"]), max > 0 {
            measuredPercent = Double(raw) / Double(max) * 100
            if let design = int(bd["DesignCapacity"]), design > 0 { capacityVsDesign = Double(max) / Double(design) }
        }
        // InstantAmperage is a signed 64-bit value stored unsigned when negative. Some samples leave it at 0 while the
        // battery is plainly working; Amperage (the same signed form, averaged) is the fallback then.
        func signed(_ key: String) -> Int64 { Int64(truncatingIfNeeded: (d[key] as? NSNumber)?.uint64Value ?? 0) }
        let amps = signed("InstantAmperage") != 0 ? signed("InstantAmperage") : signed("Amperage")
        let volts = Double(int(d["Voltage"]) ?? 0)
        batteryWatts = Double(amps) * volts / 1_000_000
        if let t = d["PowerTelemetryData"] as? [String: Any] {
            if let load = int(t["SystemLoad"]) { systemWatts = Double(load) / 1000 }
            if let loss = int(t["AdapterEfficiencyLoss"]) { adapterLossWatts = Double(loss) / 1000 }
        }
        fillUnpluggedDrain()
        if let ports = d["PowerOutDetails"] as? [[String: Any]] {
            usbOutWatts = ports.reduce(0) { $0 + Double(int($1["Watts"]) ?? 0) } / 1000 // milliwatts
            usbLoads = ports.compactMap { port in
                guard let mw = int(port["Watts"]), mw > 0 else { return nil }
                return Double(mw) / 1000
            }
            usbPoweredPorts = usbLoads.count
        }
        // A device on a USB-C port that has a battery reports it here (measured on an M5 Mac with an iPhone: FedStateOfCharge
        // matched the phone and rose as it charged). Entries for empty ports and the charger are all zero. Only one powered
        // port and one battery entry name a level, so a level is never pinned on the wrong device.
        if usbPoweredPorts == 1, let fed = d["FedDetails"] as? [[String: Any]] {
            let levels = fed.compactMap { f -> Int? in
                guard (int(f["FedDesignCapacity"]) ?? 0) > 0, let soc = int(f["FedStateOfCharge"]), (0...100).contains(soc) else { return nil }
                return soc
            }
            if levels.count == 1 { usbDeviceCharge = levels[0] }
        }
        let adapter = d["AdapterDetails"] as? [String: Any]
        adapterWatts = int(adapter?["Watts"])
        adapterVolts = int(adapter?["AdapterVoltage"]).map { Double($0) / 1000 } // millivolts
        adapterAmps = int(adapter?["Current"]).map { Double($0) / 1000 }         // milliamps
        if let m = int(d["TimeRemaining"]), m != 65535 { minutesRemaining = m }
    }
}

extension BatteryReading {
    /// Plain-language state, shared by the panel and Shortcuts.
    /// What the USB tile is called: the device's name when it is known, otherwise "USB".
    public var usbLabel: String { usbDeviceName ?? "USB" }
    /// The USB tile's caption: the name plus the device's own battery level when it reports one, e.g. "iPhone 15%".
    public var usbCaption: String { usbDeviceCharge.map { "\(usbLabel) \($0)%" } ?? usbLabel }

    public var stateText: String { isCharging ? "Charging" : isPluggedIn ? "Plugged in, not charging" : "On battery" }
}

public enum BatteryReader {
    /// On-demand reads for previews, menu actions and Shortcuts.
    public static func snapshot(withSensors: Bool = false) async -> BatteryReading? {
        await Task.detached(priority: .userInitiated) { withSensors ? readWithSensors() : read() }.value
    }

    /// nil on a Mac without a battery.
    public static func read() -> BatteryReading? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else { return nil }
        guard var r = BatteryReading(properties: dict) else { return nil }
        if r.usbPoweredPorts == 1 { r.usbDeviceName = iOSDeviceName() } // the USB tree is walked only while a port gives power
        return r
    }

    /// The name of the one iPhone, iPad or iPod on the Mac's USB ports ("SupportsIPhoneOS" in the USB tree). nil for none or several.
    static func iOSDeviceName() -> String? {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        func prop(_ s: io_object_t, _ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(s, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        var names: [String] = []
        var s = IOIteratorNext(it)
        while s != 0 {
            if (prop(s, "SupportsIPhoneOS") as? Bool) == true, let n = prop(s, "USB Product Name") as? String, !n.isEmpty { names.append(n) }
            IOObjectRelease(s)
            s = IOIteratorNext(it)
        }
        return names.count == 1 ? names[0] : nil
    }

    /// `read()` plus the SMC battery temperature (when the battery entry has none, as on Apple silicon) and the MagSafe light.
    /// The sampler uses it, and it runs only while something on the Battery tool shows or uses readings.
    public static func readWithSensors() -> BatteryReading? {
        guard var r = read() else { return nil }
        let s = BatterySensors.read()
        if r.temperatureC == nil { r.temperatureC = s.temperatureC }
        r.magSafeLight = s.light
        return r
    }
}

/// The chart needs only charge and time. Keep the first, low, high and last
/// actual reading per three-minute interval, in order. Never bridge long gaps.
/// This is separate from the five-minute protection evidence.
public struct BatteryHistory: Sendable, Equatable {
    public struct Point: Sendable, Equatable {
        public let date: Date
        public let percent: Int
        public let segment: Int
    }

    public static let window: TimeInterval = 24 * 3600
    public private(set) var samples: [Point] = []
    private var bucketStart = 0

    public init() {}

    public mutating func add(_ r: BatteryReading) {
        let date = r.date
        if let last = samples.last, date < last.date {
            samples.removeAll(keepingCapacity: true)
            bucketStart = 0
        }
        let last = samples.last
        let gap = last.map { date.timeIntervalSince($0.date) > 60 } ?? false
        let next = Point(date: date, percent: r.percent, segment: (last?.segment ?? 0) + (gap ? 1 : 0))
        if gap || samples.isEmpty || date.timeIntervalSince(samples[bucketStart].date) >= 180 {
            bucketStart = samples.count
        } else if last?.date == date {
            samples.removeLast()
        } else if samples.count - bucketStart >= 2 {
            // Retain extrema and endpoints, discarding redundant intermediate readings.
            let start = bucketStart
            var low = start, high = start
            for i in (start + 1)..<samples.count {
                if samples[i].percent < samples[low].percent { low = i }
                if samples[i].percent > samples[high].percent { high = i }
            }
            for i in stride(from: samples.count - 1, through: start + 1, by: -1) {
                if (i != low || next.percent <= samples[i].percent) &&
                    (i != high || next.percent >= samples[i].percent) { samples.remove(at: i) }
            }
        }
        samples.append(next)
        if let first = samples.first, date.timeIntervalSince(first.date) > Self.window {
            let expired = samples.prefix { date.timeIntervalSince($0.date) > Self.window }.count
            samples.removeFirst(expired)
            bucketStart = max(0, bucketStart - expired)
        }
    }
}

public struct EnergyUser: Sendable, Equatable, Identifiable {
    public var id: Int { pid }
    public let pid: Int
    public let name: String
    public let cpu: Double
    /// True when the process lives in an app bundle (a user app), false for daemons and bare tools.
    public var isApp = false
}

public enum EnergyUsers {
    /// Parses `ps -Ao pid=,pcpu=,comm=` output, busiest first. Names are the app bundle name when there is one.
    public static func parse(_ output: String, limit: Int = 5) -> [EnergyUser] {
        guard limit > 0 else { return [] }
        var byName: [String: EnergyUser] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int(parts[0]), let cpu = Double(parts[1]) else { continue }
            let path = parts[2]
            let components = path.split(separator: "/")
            let app = components.first { $0.hasSuffix(".app") }
            let name = app.map { String($0.dropLast(4)) } ?? String(components.last ?? path)
            let old = byName[name]
            byName[name] = EnergyUser(pid: old?.pid ?? pid, name: name, cpu: (old?.cpu ?? 0) + cpu,
                                      isApp: (old?.isApp ?? false) || app != nil)
        }
        return Array(byName.values.sorted { $0.cpu == $1.cpu ? $0.name < $1.name : $0.cpu > $1.cpu }.prefix(limit))
    }

    public static func current() -> [EnergyUser] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-Ao", "pid=,pcpu=,comm=", "-r"]
        let pipe = Pipe()
        p.standardOutput = pipe
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parse(String(decoding: data, as: UTF8.self), limit: 40) // the view filters and shows the top few
    }
}

/// Samples while at least one consumer (open battery view, menu bar readout) holds it. No holders, no timer.
@MainActor @Observable
public final class BatterySampler {
    public private(set) var latest: BatteryReading?
    public private(set) var readingUnavailable = false
    public private(set) var history = BatteryHistory()
    public private(set) var energyUsers: [EnergyUser] = []
    @ObservationIgnored private var holders: Set<String> = []
    public static let policyHolder = "chargeLimiter"
    /// Energy ranking is requested separately by the visible widget.
    public static let viewHolder = "batteryView"
    @ObservationIgnored private var timer: Task<Void, Never>?
    public nonisolated static let log = Logger(subsystem: "app.rarecreatures.applecart", category: "power")
    @ObservationIgnored private var powerSource: CFRunLoopSource?
    @ObservationIgnored private var notePort: IONotificationPortRef?
    @ObservationIgnored private var note: io_object_t = 0
    @ObservationIgnored private var adapterSeen = false
    @ObservationIgnored private var settle: Task<Void, Never>?
    @ObservationIgnored public var interval: Duration {
        didSet {
            if timer != nil, effectiveInterval(oldValue) != samplingInterval { restartTimer() }
        }
    }
    var samplingInterval: Duration { effectiveInterval(interval) }
    private func effectiveInterval(_ requested: Duration) -> Duration {
        holders.contains(Self.policyHolder) ? min(requested, .seconds(5)) : requested
    }
    @ObservationIgnored private var sensorTask: Task<Void, Never>?
    @ObservationIgnored private var session = 0
    private var publishedSession: Int?

    /// Exclude the cached sample after a failed read or while a new session starts.
    public var currentReading: BatteryReading? {
        publishedSession == session && !readingUnavailable ? latest : nil
    }
    @ObservationIgnored private var pendingRead = false
    @ObservationIgnored private var wantsHistory = false
    @ObservationIgnored private var wantsEnergy = false
    @ObservationIgnored private var energyTask: Task<Void, Never>?
    @ObservationIgnored private var energyVisible = false
    @ObservationIgnored private let readEnergy: @Sendable () -> [EnergyUser]
    @ObservationIgnored private let read: @Sendable () -> BatteryReading?

    public init(interval: Duration = .seconds(5), read: @escaping @Sendable () -> BatteryReading? = BatteryReader.readWithSensors,
                readEnergy: @escaping @Sendable () -> [EnergyUser] = EnergyUsers.current) {
        self.interval = interval
        self.readEnergy = readEnergy
        self.read = read
    }

    public var isSampling: Bool { timer != nil }

    public func hold(_ name: String) {
        let previous = samplingInterval
        guard holders.insert(name).inserted else { return }
        if timer == nil {
            sample()
            watchPowerSource()
            restartTimer()
        } else {
            if previous != samplingInterval { restartTimer() }
            if name == Self.viewHolder || name == Self.policyHolder {
                if let latest, !readingUnavailable, abs(latest.date.timeIntervalSinceNow) < 1 {
                    refreshEnergy()
                } else { sample(addToHistory: false) }
            }
        }
    }

    private func restartTimer() {
        timer?.cancel()
        timer = Task { [weak self, delay = samplingInterval] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: delay) } catch { return }
                guard let self else { return }
                self.sample()
            }
        }
    }

    public func release(_ name: String) {
        let previous = samplingInterval
        guard holders.remove(name) != nil else { return }
        if name == Self.viewHolder { setEnergyVisible(false) }
        if !holders.isEmpty, previous != samplingInterval { restartTimer() }
        if holders.isEmpty {
            session += 1
            pendingRead = false
            wantsHistory = false
            wantsEnergy = false
            timer?.cancel(); timer = nil
            settle?.cancel(); settle = nil
            if let src = powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes); powerSource = nil }
            if note != 0 { IOObjectRelease(note); note = 0 }
            if let port = notePort { IONotificationPortDestroy(port); notePort = nil }
        }
    }

    /// macOS tells us the moment the charger is plugged in or removed, so the icon follows at once
    /// instead of waiting for the next timer tick.
    private func watchPowerSource() {
        guard powerSource == nil else { return }
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let me = Unmanaged<BatterySampler>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { me.powerChanged() }
        }, ctx)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        powerSource = src
        // The battery's own registry entry speaks about a second before macOS flips "plugged in".
        // Measured on this Mac: the adapter details vanish ~1.0 s before ExternalConnected goes to 0.
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        var n: io_object_t = 0
        let ok = IOServiceAddInterestNotification(port, service, kIOGeneralInterest, { ctx, _, _, _ in
            guard let ctx else { return }
            let me = Unmanaged<BatterySampler>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { me.sample(withEnergyUsers: false, addToHistory: false) }
        }, ctx, &n)
        if ok == KERN_SUCCESS {
            notePort = port; note = n
        } else {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
            IONotificationPortDestroy(port)
        }
    }

    /// The adapter details disappear before macOS flips ExternalConnected on unplug (and appear before it on plug-in).
    /// Only trusted once this adapter has been seen with details, so an adapter that never reports them still works.
    private func adjusted(_ raw: BatteryReading) -> BatteryReading {
        var r = raw
        let present = raw.adapterWatts != nil
        if raw.isPluggedIn && !present && adapterSeen { r.isPluggedIn = false; r.isCharging = false; r.fillUnpluggedDrain() }
        else if !raw.isPluggedIn && present { r.isPluggedIn = true }
        // Stay "seen" through the about-one-second window where the flag still lags; forget only once macOS agrees.
        if present { adapterSeen = true } else if !raw.isPluggedIn { adapterSeen = false }
        return r
    }

    /// Read now, then again as the charger's numbers settle (charging state and watts lag the plug by a second or two).
    private func powerChanged() {
        Self.log.debug("power notification")
        sample(withEnergyUsers: false, addToHistory: false)
        settle?.cancel()
        settle = Task { [weak self] in
            for ms in [400, 800, 1500] {
                try? await Task.sleep(for: .milliseconds(ms))
                guard !Task.isCancelled else { return }
                self?.sample(withEnergyUsers: false, addToHistory: false)
            }
        }
    }

    private func sample(withEnergyUsers: Bool = true, addToHistory: Bool = true) {
        guard !holders.isEmpty else { return }
        pendingRead = true
        wantsHistory = wantsHistory || addToHistory
        wantsEnergy = wantsEnergy || withEnergyUsers
        guard sensorTask == nil else { return }
        sensorTask = Task {
            while pendingRead {
                let epoch = session
                let history = wantsHistory, energy = wantsEnergy
                pendingRead = false
                wantsHistory = false
                wantsEnergy = false
                let raw = await Task.detached(priority: .userInitiated) { [read] in read() }.value
                guard session == epoch, !holders.isEmpty else { continue }
                publish(raw, withEnergyUsers: energy, addToHistory: history)
            }
            sensorTask = nil
        }
    }

    /// Wait briefly for an in-flight sample, never indefinitely for hardware.
    /// A missed deadline leaves the normal stale-reading guards in charge.
    public func policyReading() async -> BatteryReading? {
        let epoch = session
        for _ in 0..<10 {
            guard sensorTask != nil, epoch == session, !Task.isCancelled else { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        guard epoch == session, publishedSession == session, !Task.isCancelled, !readingUnavailable else { return nil }
        return latest
    }

    func finishSampling() async { await sensorTask?.value }

    private func publish(_ raw: BatteryReading?, withEnergyUsers: Bool, addToHistory: Bool) {
        guard let raw else {
            readingUnavailable = true
            return
        }
        if publishedSession != session { publishedSession = session }
        readingUnavailable = false
        let r = adjusted(raw)
        Self.log.debug("sample plugged=\(r.isPluggedIn) charging=\(r.isCharging) energyUsers=\(withEnergyUsers)")
        if r != latest { latest = r }
        if addToHistory { history.add(r) }
        if withEnergyUsers { refreshEnergy() }
    }

    public func setEnergyVisible(_ visible: Bool) {
        guard energyVisible != visible else { return }
        energyVisible = visible
        if visible { refreshEnergy() } else { energyUsers = [] }
    }

    private func refreshEnergy() {
        guard energyVisible, holders.contains(Self.viewHolder), energyTask == nil else { return }
        energyTask = Task { [weak self, readEnergy] in
            if self?.energyVisible == true {
                let users = await Task.detached(priority: .utility) { readEnergy() }.value
                if self?.energyVisible == true { self?.energyUsers = users }
            }
            self?.energyTask = nil
        }
    }
}
