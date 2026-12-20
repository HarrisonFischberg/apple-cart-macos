import Foundation
import Testing
@testable import Core

/// macOS's own charge limit, faked: remembers what was set and reads it back like the real one.
final class FakeNative: NativeChargeLimit, @unchecked Sendable {
    private let lock = NSLock()
    var supported = true
    var readable = true
    /// What macOS has now (the person's own setting before Apple Cart touches it).
    var limit: NativeLimitReading = .off
    /// Accept writes but read back something else (macOS ignoring the write).
    var ignoreWrites = false
    private var _writes: [Int] = []
    var writes: [Int] { lock.lock(); defer { lock.unlock() }; return _writes }
    func clear() { lock.lock(); _writes = []; lock.unlock() }

    func isSupported() async -> Bool { supported }
    func current() async -> NativeLimitReading? { readable ? limit : nil }
    private func record(_ percent: Int) { lock.lock(); _writes.append(percent); lock.unlock() }
    func setLimit(_ percent: Int) async -> NativeLimitReading? {
        record(percent)
        if !ignoreWrites { limit = percent >= 100 ? .off : NativeLimitReading(enabled: true, limit: percent) }
        return limit
    }
}

private func reading(_ percent: Int, plugged: Bool = true, charging: Bool = false, temperature: Double? = nil) -> BatteryReading {
    var d: [String: Any] = ["CurrentCapacity": percent, "ExternalConnected": plugged ? 1 : 0, "IsCharging": charging ? 1 : 0]
    if let temperature { d["Temperature"] = Int(temperature * 100) }
    return BatteryReading(properties: d)!
}

@MainActor
private final class NativeRig {
    var clock = Date(timeIntervalSince1970: 2_000_000)
    let defaults = UserDefaults(suiteName: "native-" + UUID().uuidString)!
    lazy var settings = ChargeLimitSettings(defaults: defaults)
    let controller = FakeController()
    let native = FakeNative()
    lazy var limiter = ChargeLimiter(settings: settings, controller: controller, native: native,
                                     nativeSnapshot: NativeLimitSnapshotStore(defaults: defaults), now: { [unowned self] in self.clock })

    init(limit: Int = 80, status: ChargeHelperStatus = .ready) {
        settings.setLimit(limit)
        controller.helperStatus = status
    }

    func on() async { await limiter.setToolEnabled(true) }
    func feed(_ r: BatteryReading?, after seconds: TimeInterval = 0) async {
        clock += seconds
        var r = r
        r?.date = clock
        await limiter.evaluate(r)
    }
}

@MainActor
@Suite struct NativeChargeLimitTests {
    // MARK: The reported bug: a hold at 80% must not cut the charger (that puts macOS on battery and dims the screen).

    @Test func holdAtEightyUsesMacOSLimitAndNeverCutsTheCharger() async {
        let rig = NativeRig()
        await rig.on()
        await rig.feed(reading(70, charging: true))
        #expect(rig.native.writes == [80])
        #expect(rig.limiter.state.native)
        #expect(rig.limiter.state.reasonText == "Charging up to 80%")
        await rig.feed(reading(80), after: 10)
        #expect(rig.controller.calls.isEmpty) // no CHIE cut, ever
        #expect(rig.native.writes == [80])    // written once, not every sample
        #expect(rig.limiter.state.holdingAt == 80)
        #expect(rig.limiter.state.reasonText == "Holding at 80%")
        #expect(!rig.limiter.state.holdRunsOnBattery)
        #expect(!rig.limiter.state.chargerCut)
    }

    @Test func worksWithoutTheHelper() async {
        let rig = NativeRig(status: .notInstalled)
        await rig.on()
        await rig.feed(reading(80))
        #expect(rig.native.writes == [80])
        #expect(rig.limiter.state.holdingAt == 80)
        #expect(rig.limiter.state.reasonText == "Holding at 80%")
    }

    @Test func doesNotClaimAHoldWhileStillCharging() async {
        let rig = NativeRig(limit: 90)
        await rig.on()
        await rig.feed(reading(85, charging: true))
        #expect(rig.limiter.state.holdingAt == nil)
        #expect(rig.limiter.state.reasonText == "Charging up to 90%")
    }

    // MARK: macOS sets its own limit aside (battery gauging charges to full about every three weeks)

    @Test func macOSChargingPastItsLimitIsExplainedNotCut() async {
        let rig = NativeRig()
        await rig.on()
        await rig.feed(reading(80))
        #expect(rig.limiter.state.holdingAt == 80)
        // A one-off reading past the limit is not enough.
        await rig.feed(reading(81, charging: true), after: 10)
        #expect(rig.limiter.state.reasonText == "Charging up to 80%")
        await rig.feed(reading(84, charging: true), after: 60)
        #expect(rig.limiter.state.chargingAboveTarget)
        #expect(rig.limiter.state.reasonText.contains("reason is unknown"))
        #expect(rig.controller.calls.isEmpty) // never cuts the charger for it
        #expect(rig.limiter.state.native)
        #expect(rig.native.writes == [80])
        // Once macOS stops charging the note goes.
        await rig.feed(reading(100), after: 3600)
        #expect(!rig.limiter.state.chargingAboveTarget)
        #expect(rig.controller.calls.isEmpty)
    }

    @Test func excessChargingNoteUsesOnlyCurrentEvidence() async {
        let rig = NativeRig()
        await rig.on()
        await rig.feed(reading(82, charging: true))
        #expect(rig.limiter.state.excessChargingNote(settings: rig.settings, at: rig.clock) == nil)
        await rig.feed(reading(83, charging: true), after: 60)
        var state = rig.limiter.state
        func note() -> String? { state.excessChargingNote(settings: rig.settings, at: rig.clock) }
        #expect(note()?.contains("80%") == true)
        #expect(note()?.contains("unknown") == true)
        state.observed = NativeLimitReading(enabled: true, limit: 80)
        state.observed?.overrideActive = true
        state.checkedAt = rig.clock
        #expect(note()?.contains("temporary override") == true)
        state.checkedAt = rig.clock.addingTimeInterval(-46)
        #expect(note()?.contains("unknown") == true)
        let warning = state.issue(settings: rig.settings, reading: rig.limiter.latestEvidence, at: rig.clock)
        #expect(warning?.contains("unconfirmed") == true)
        state.gaugingDetected = true
        #expect(note()?.contains("calibrate") == true)
        #expect(state.excessChargingNote(settings: rig.settings, at: rig.clock.addingTimeInterval(16)) == nil)
        rig.settings.setTopUp(true)
        #expect(note() == nil)
        rig.settings.setTopUp(false)
        rig.settings.setLimit(90)
        #expect(note() == nil)
        await rig.feed(reading(93))
        #expect(rig.limiter.state.excessChargingNote(settings: rig.settings, at: rig.clock) == nil)
    }

    // MARK: Sailing

    @Test func sailingNoteOnlyWhenMacOSControlsTheEntireRange() async {
        let rig = NativeRig(limit: 80)
        await rig.on()
        await rig.feed(reading(80))
        #expect(rig.limiter.sailingManagementNote == nil)
        rig.settings.setSailing(true)
        rig.settings.setSailingDifference(5)
        #expect(rig.limiter.sailingManagementNote == "Sailing managed by macOS")
        rig.settings.setTopUp(true)
        #expect(rig.limiter.sailingManagementNote == nil)
        rig.settings.setTopUp(false)
        rig.settings.setLimit(85)
        #expect(rig.limiter.sailingManagementNote == nil)
        #expect(rig.limiter.shownSailFloor == 80)
        rig.settings.setLimit(75)
        #expect(rig.limiter.sailingManagementNote == nil)
    }

    @Test func sailingFollowsTheBatteryDownThenChargesAtTheFloor() async {
        let rig = NativeRig(limit: 90)
        rig.settings.setSailing(true); rig.settings.setSailingDifference(5) // floor 85
        await rig.on()
        await rig.feed(reading(90))
        #expect(rig.native.writes == [90])
        #expect(rig.limiter.state.reasonText == "Sailing 85–90%")
        // Unplugged use drains it: macOS's limit follows the level so replugging does not top it up.
        await rig.feed(reading(88, plugged: false), after: 600)
        #expect(rig.native.writes == [90, 88])
        await rig.feed(reading(87), after: 600)
        #expect(rig.native.writes == [90, 88, 87])
        #expect(rig.limiter.state.holdingAt == 90)
        #expect(rig.limiter.state.reasonText == "Sailing 85–90%")
        // At the floor the limit goes back up and charging resumes.
        await rig.feed(reading(85), after: 600)
        #expect(rig.native.writes == [90, 88, 87, 90])
        await rig.feed(reading(87, charging: true), after: 60)
        #expect(rig.native.writes == [90, 88, 87, 90]) // keeps charging to the limit
        #expect(rig.controller.calls.isEmpty)
    }

    @Test func sailingNeverAsksMacOSForLessThanEighty() async {
        let rig = NativeRig(limit: 80)
        rig.settings.setSailing(true); rig.settings.setSailingDifference(10) // would be 70
        #expect(rig.settings.nativeSailFloor == 80)
        await rig.on()
        #expect(rig.limiter.shownSailFloor == 80)
        await rig.feed(reading(80))
        await rig.feed(reading(76, plugged: false), after: 600)
        await rig.feed(reading(72), after: 600)
        #expect(rig.native.writes.allSatisfy { $0 >= 80 })
        #expect(rig.controller.calls.isEmpty)
    }

    @Test func planFloorAndTarget() {
        #expect(NativeChargePlan.floor(limit: 90, sailFloor: 85) == 85)
        #expect(NativeChargePlan.floor(limit: 80, sailFloor: 75) == 80)
        #expect(NativeChargePlan.floor(limit: 90, sailFloor: nil) == 90)
        var latched = false
        #expect(NativeChargePlan.target(level: 70, limit: 90, floor: 85, latched: &latched) == 90)
        #expect(NativeChargePlan.target(level: 91, limit: 90, floor: 85, latched: &latched) == 90)
        #expect(latched)
        #expect(NativeChargePlan.target(level: 86, limit: 90, floor: 85, latched: &latched) == 86)
        #expect(NativeChargePlan.target(level: 85, limit: 90, floor: 85, latched: &latched) == 90)
        #expect(!latched)
        #expect(NativeChargePlan.target(level: 50, limit: 100, floor: 85, latched: &latched) == 100)
        #expect(NativeChargePlan.target(level: nil, limit: 85, floor: 80, latched: &latched) == 85)
    }

    // MARK: Other routes still cut the charger

    @Test func limitsBelowEightyStillCutAndShowTheDimmingTip() async {
        let rig = NativeRig(limit: 70)
        await rig.on()
        await rig.feed(reading(70))
        #expect(rig.native.writes.isEmpty)
        #expect(rig.controller.calls == [.hold(70)])
        #expect(!rig.limiter.state.native)
        #expect(rig.limiter.state.holdRunsOnBattery)
        #expect(rig.limiter.state.chargerCut)
    }

    @Test func dischargeStillUsesTheCutAndIsNotADimmingHold() async {
        let rig = NativeRig(limit: 80)
        rig.settings.setAutoDischarge(true)
        await rig.on()
        await rig.feed(reading(90))
        #expect(rig.controller.calls == [.discharge(80)])
        #expect(rig.limiter.state.reasonText == "Discharging to 80%")
        #expect(!rig.limiter.state.holdRunsOnBattery)
        // Back at the limit: the cut is released and macOS's limit holds.
        rig.controller.clear()
        await rig.feed(reading(80), after: 120)
        #expect(rig.controller.calls == [.allow])
        #expect(rig.native.writes.last == 80)
        #expect(rig.limiter.state.native)
    }

    @Test func unsupportedMacFallsBackToTheCut() async {
        let rig = NativeRig()
        rig.native.supported = false
        await rig.on()
        await rig.feed(reading(80))
        #expect(rig.native.writes.isEmpty)
        #expect(rig.controller.calls == [.hold(80)])
        #expect(rig.limiter.state.holdRunsOnBattery)
        #expect(!rig.limiter.usesMacOSLimit)
    }

    @Test func macOSIgnoringTheWriteFallsBackAfterThreeTries() async {
        let rig = NativeRig()
        rig.native.ignoreWrites = true
        await rig.on()
        await rig.feed(reading(80))
        #expect(rig.limiter.state.reasonText == "Could not set the macOS charge limit. Trying again.")
        #expect(rig.limiter.state.holdingAt == nil)
        await rig.feed(reading(80), after: 31)
        await rig.feed(reading(80), after: 31)
        #expect(!rig.limiter.usesMacOSLimit)
        await rig.feed(reading(80), after: 1)
        #expect(rig.controller.calls == [.hold(80)])
    }

    // MARK: Giving the person's own setting back

    @Test func toolOffRestoresThePersonsOwnLimit() async {
        let rig = NativeRig(limit: 85)
        rig.native.limit = NativeLimitReading(enabled: true, limit: 95) // set in System Settings
        await rig.on()
        await rig.feed(reading(85))
        #expect(rig.native.limit == NativeLimitReading(enabled: true, limit: 85))
        await rig.limiter.setToolEnabled(false)
        #expect(rig.native.limit == NativeLimitReading(enabled: true, limit: 95))
        #expect(NativeLimitSnapshotStore(defaults: rig.defaults).load() == nil)
    }

    @Test func limitOffOrBelowEightyTurnsMacOSLimitBackOff() async {
        let rig = NativeRig(limit: 80)
        await rig.on()
        await rig.feed(reading(80))
        #expect(rig.native.limit.enabled)
        rig.settings.setLimit(100)
        await rig.feed(reading(80), after: 5)
        #expect(rig.native.limit == .off)
        rig.settings.setLimit(80)
        await rig.feed(reading(80), after: 40)
        #expect(rig.native.limit.enabled)
        rig.settings.setLimit(60)
        await rig.feed(reading(80), after: 5)
        #expect(rig.native.limit == .off)
    }

    @Test func topUpLiftsMacOSLimitAndPutsItBack() async {
        let rig = NativeRig(limit: 80)
        await rig.on()
        await rig.feed(reading(80))
        rig.settings.setTopUp(true)
        await rig.limiter.reevaluate()
        #expect(rig.native.writes == [80, 100])
        #expect(rig.limiter.state.reasonText == "Charging up to 100%")
        #expect(rig.controller.calls.isEmpty)
        rig.settings.setTopUp(false)
        await rig.limiter.reevaluate()
        #expect(rig.native.writes == [80, 100, 80])
    }

    // MARK: pmset

    @Test func readsTheManualLimitFromPmset() {
        let text = """
        Battery limit:
        {
            chargeSocLimitReason = optimizedBatteryCharging;
            chargeSocLimitSoc = 80;
        }
        {
            chargeSocLimitReason = manualChargeLimit;
            chargeSocLimitSoc = 85;
        }
        """
        #expect(NativeChargeLimits.manualLimit(fromPmset: text) == 85)
        #expect(NativeChargeLimits.manualLimit(fromPmset: "chargeSocLimitReason = manualChargeLimit;\nchargeSocLimitSoc = 90;") == 90)
        #expect(NativeChargeLimits.manualLimit(fromPmset: "{\n chargeSocLimitReason = optimizedBatteryCharging;\n chargeSocLimitSoc = 80;\n}") == nil)
        #expect(NativeChargeLimits.manualLimit(fromPmset: "") == nil)
    }

    @Test func readingConfirms() {
        #expect(NativeLimitReading(enabled: true, limit: 80).confirms(80))
        #expect(!NativeLimitReading(enabled: true, limit: 85).confirms(80))
        #expect(NativeLimitReading.off.confirms(100))
        #expect(!NativeLimitReading(enabled: true, limit: 80).confirms(100))
    }
}

@MainActor
@Suite struct ProtectionChecks {
    @Test func decodeNativeEvidenceWithoutGuessing() {
        #expect(NativeChargeLimits.resolve(status:0,value:100,listed:nil) == .off)
        #expect(NativeChargeLimits.resolve(status:1,value:80,listed:nil)?.confirms(80) == true)
        #expect(NativeChargeLimits.resolve(status:3,value:100,listed:nil)?.overrideActive == true)
        #expect(NativeChargeLimits.resolve(status:2,value:80,listed:80) == nil)
        #expect(NativeChargeLimits.resolve(status:1,value:80,listed:95) == nil)
        #expect(NativeChargeLimits.resolve(status:0,value:100,listed:85) == nil)
        #expect(NativeChargeLimits.resolve(status:nil,value:nil,listed:nil) == nil)
        #expect(NativeChargeLimits.resolve(status:1,value:255,listed:nil) == nil)
    }

    @Test func readOnlyModeAndShutdownNeverWrite() async {
        let rig = NativeRig()
        rig.settings.setMonitorOnly(true)
        rig.settings.setHeatProtection(true)
        rig.native.limit = NativeLimitReading(enabled:true,limit:85)
        await rig.on()
        await rig.feed(reading(93, charging:true, temperature:42))
        rig.limiter.systemWillSleep()
        await rig.limiter.systemDidWake()
        #expect(rig.limiter.state.observed?.limit == 85)
        await rig.limiter.shutdown()
        #expect(rig.controller.calls.isEmpty)
        #expect(rig.native.writes.isEmpty)
        #expect(ChargeLimitSettings(defaults:rig.defaults).monitorOnly)
    }

    @Test func handBackExactlyOnce() async {
        let rig = NativeRig()
        rig.native.limit = NativeLimitReading(enabled:true,limit:90)
        await rig.on()
        await rig.limiter.changeMonitoring(true)
        await rig.feed(reading(80),after:31)
        await rig.limiter.shutdown()
        #expect(rig.native.writes == [80,90])
        #expect(rig.controller.calls == [.reset])
    }

    @Test func changesWhileAsleepAreNotOverwritten() async {
        let rig = NativeRig()
        await rig.on()
        await rig.feed(reading(80))
        rig.limiter.systemWillSleep()
        rig.native.limit = NativeLimitReading(enabled:true,limit:90)
        await rig.limiter.systemDidWake()
        #expect(rig.limiter.state.holdingAt == nil)
        #expect(rig.limiter.state.unverified)
        await rig.feed(reading(85),after:31)
        await rig.limiter.shutdown()
        #expect(rig.native.writes == [80])
        #expect(rig.native.limit.limit == 90)
    }

    @Test func pollDetectsDriftWithoutFightingIt() async {
        let rig = NativeRig()
        await rig.on()
        await rig.feed(reading(80))
        rig.native.limit = .off
        await rig.feed(reading(80),after:31)
        #expect(rig.limiter.state.unverified)
        #expect(rig.limiter.state.holdingAt == nil)
        #expect(rig.native.writes == [80])
        await rig.limiter.retryControl()
        #expect(rig.native.writes == [80,80])
        #expect(rig.limiter.state.holdingAt == 80)
    }

    @Test func overrideDoesNotTriggerFallbackOrClaimCalibration() async {
        let rig = NativeRig()
        rig.native.limit = NativeChargeLimits.resolve(status:3,value:100,listed:nil)!
        await rig.on()
        for _ in 1...5 { await rig.feed(reading(84, charging:true),after:31) }
        #expect(rig.limiter.state.chargingAboveTarget)
        #expect(!rig.limiter.state.reasonText.contains("recalibrat"))
        #expect(rig.native.writes.isEmpty && rig.controller.calls.isEmpty)
    }

    @Test func noPriorValueNoWrite() async {
        let rig = NativeRig()
        rig.native.readable = false
        await rig.on()
        for _ in 1...5 { await rig.feed(reading(80),after:31) }
        #expect(rig.limiter.state.unverified)
        #expect(rig.native.writes.isEmpty && rig.controller.calls.isEmpty)
        #expect(NativeLimitSnapshotStore(defaults:rig.defaults).load() == nil)
    }

    @Test func heatNeedsFreshSensorAndHelper() async {
        let rig = NativeRig()
        rig.settings.setHeatProtection(true)
        await rig.on()
        await rig.feed(reading(60))
        #expect(rig.limiter.state.heatStatus(rig.settings,reading:rig.limiter.latestEvidence,at:rig.clock) == "No fresh temperature")
        await rig.feed(reading(60,charging:true,temperature:37))
        #expect(rig.limiter.state.heatPausedAtC == 37)
        #expect(!rig.limiter.state.recent(rig.clock.addingTimeInterval(16)))
        rig.controller.helperStatus = .unreachable
        await rig.feed(reading(60,temperature:37),after:35)
        #expect(rig.limiter.state.heatStatus(rig.settings,reading:rig.limiter.latestEvidence,at:rig.clock) == "Helper unavailable")
    }

    @Test func missingInitialSampleWarnsOnlyWhenExpected() async {
        let rig = NativeRig()
        var messages: [String] = []
        rig.limiter.onWarning = { messages.append($0) }
        await rig.on()
        await rig.feed(nil, after: 10)
        #expect(messages.isEmpty)
        await rig.feed(nil, after: 10)
        #expect(messages == ["Waiting for fresh battery data."])
        await rig.feed(reading(80))
        rig.settings.setLimit(100)
        rig.limiter.protection.setEnabled(false)
        await rig.feed(nil, after: 360)
        #expect(messages.count == 1)
    }

    @Test func sustainedOvershootAlertsOnce() async {
        let rig = NativeRig()
        var messages: [String] = []
        rig.limiter.onWarning = { messages.append($0) }
        await rig.on()
        await rig.feed(reading(82,charging:true))
        #expect(messages.isEmpty)
        await rig.feed(reading(85,charging:true),after:60)
        await rig.feed(reading(86,charging:true),after:10)
        #expect(messages.count == 1)
        #expect(messages.first?.contains("unconfirmed") == true)
        await rig.feed(reading(100),after:5)
        #expect(rig.limiter.state.holdingAt == nil)
    }

    @Test func historyRecoversBetweenCheckpointsAndRejectsDuplicateTail() async throws {
        let rig = NativeRig()
        let log = rig.limiter.protection
        let key = "battery.history.v1"
        var r = reading(80)
        let start = Date.now.addingTimeInterval(-4800)
        for i in 0...11 {
            r.date = start.addingTimeInterval(Double(i) * 300)
            log.sample(r, state: ChargeLimitState(), at: r.date)
            await log.flush(checkpoint: false)
        }
        let first = try #require(rig.defaults.data(forKey: key))
        #expect(try PropertyListDecoder().decode([ProtectionLog.Point].self, from: first).count == 1)
        let tail = try #require(rig.defaults.data(forKey: key + ".tail"))
        let resumed = ProtectionLog(defaults: rig.defaults)
        #expect(resumed.report == log.report)
        r.date = start.addingTimeInterval(3600)
        resumed.sample(r, state: ChargeLimitState(), at: r.date)
        await resumed.flush(checkpoint: false)
        #expect(rig.defaults.data(forKey: key + ".tail") == nil)
        rig.defaults.set(tail, forKey: key + ".tail")
        let restored = ProtectionLog(defaults: rig.defaults)
        #expect(restored.points.count == 13 && restored.report == resumed.report)
    }

    @Test func clearingWhileEncodingCannotRestoreDeletedHistory() async {
        let rig = NativeRig()
        let log = rig.limiter.protection
        let r = reading(80)
        log.sample(r, state: ChargeLimitState(), at: r.date)
        await Task.yield()
        log.setEnabled(false)
        log.setEnabled(true)
        var next = reading(77)
        next.date = Date.now
        log.sample(next, state: ChargeLimitState(), at: next.date)
        await log.flush()
        #expect(ProtectionLog(defaults: rig.defaults).points.map(\.percent) == [77])
        #expect(rig.defaults.object(forKey: "battery.history.v1.tail") == nil)
    }

    @Test func historyIsBoundedExportableAndRemovable() async throws {
        let rig = NativeRig()
        let log = rig.limiter.protection
        var r = reading(70,charging:true,temperature:32)
        let date = Date.now
        for offset in [-700000,-600,-580,0] {
            r.date = date.addingTimeInterval(TimeInterval(offset))
            log.sample(r,state:ChargeLimitState(),at:r.date)
        }
        #expect(log.points.count == 2)
        #expect(log.report.contains("32.0"))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        defer { try? FileManager.default.removeItem(at: file) }
        try await log.export(to: file)
        #expect(try String(contentsOf: file, encoding: .utf8) == log.report)
        await log.flush()
        #expect(ProtectionLog(defaults:rig.defaults).points.count == 2)
        log.setEnabled(false)
        log.sample(r,state:ChargeLimitState(),at:date)
        let other = ProtectionLog(defaults:rig.defaults)
        #expect(other.points.isEmpty && other.events.isEmpty)
    }
}

@MainActor @Suite struct ProtectionRecoveryTests {
    @Test func calibrationRequiresBothPowerEventsInOrder() {
        let request = "periodicChargeToFullCheck run gauging mitigation policy"
        let active = "SOC limit policy suspend due to mitigation active:1"
        let ended = "SOC limit policy suspend due to mitigation active:0"
        #expect(!GaugingEvidence.confirmed(request))
        #expect(!GaugingEvidence.confirmed(active))
        #expect(!GaugingEvidence.confirmed(active + "\n" + request))
        #expect(GaugingEvidence.confirmed(request + "\n" + active))
        #expect(!GaugingEvidence.confirmed([request,active,ended].joined(separator:"\n")))
    }

    @Test func rebootPreservesOriginalOwnershipAndFlagsMissingStop() async {
        let rig = NativeRig()
        rig.native.limit = .init(enabled:true,limit:95)
        await rig.on()
        let after = ChargeLimiter(settings:ChargeLimitSettings(defaults:rig.defaults), controller:rig.controller,
                                  native:rig.native, nativeSnapshot:NativeLimitSnapshotStore(defaults:rig.defaults))
        await after.setToolEnabled(true)
        #expect(after.protection.events.contains { $0.message.contains("without a recorded stop") })
        await after.shutdown()
        #expect(rig.native.writes == [80,95])
    }

    @Test func immediateExternalChangeSurvivesQuit() async {
        let rig = NativeRig()
        await rig.on()
        rig.native.limit = .init(enabled:true,limit:90)
        await rig.limiter.shutdown()
        #expect(rig.native.writes == [80])
        #expect(rig.native.limit.limit == 90)
    }

    @Test func staleTelemetryCannotBecomeAHoldAfterWake() async {
        let rig = NativeRig()
        await rig.on()
        await rig.feed(reading(80))
        let old = rig.limiter.latestEvidence
        rig.limiter.systemWillSleep()
        rig.clock += 5
        await rig.limiter.systemDidWake()
        await rig.limiter.evaluate(old)
        #expect(!rig.limiter.state.recent(rig.clock))
        #expect(rig.limiter.state.holdingAt == nil)
        await rig.feed(reading(80),after:5)
        #expect(rig.limiter.state.holdingAt == 80)
        #expect(rig.limiter.protection.events.contains { $0.message.contains("after wake") })
    }

    @Test func elapsedWeekWithGapsIsNotContinuousCoverage() {
        let rig = NativeRig()
        let log = rig.limiter.protection
        var r = reading(78)
        let start = Date.now.addingTimeInterval(-604800)
        for offset in [0,300,604800] {
            r.date = start.addingTimeInterval(Double(offset))
            log.sample(r,state:ChargeLimitState(),at:r.date)
        }
        #expect(log.fraction == 1)
        #expect(log.points.count <= 3)
        #expect(log.events.contains { $0.message.contains("gap") })
        #expect(log.report.split(separator:"\n").allSatisfy { $0.split(separator:",",omittingEmptySubsequences:false).count == 13 })
    }
}
