import Foundation
import Observation

/// What the panel and Settings show about the charge limit. `holdingAt` is set only after the helper
/// confirmed a cut, so the UI never claims a limit that is not being held.
public struct ChargeLimitState: Equatable, Sendable {
    public var helperStatus: ChargeHelperStatus = .notInstalled
    public var holdingAt: Int?
    /// The confirmed cut is a discharge down to `holdingAt` (Automatic Discharge, battery above the limit).
    public var discharging = false
    public var chargingNotResumed = false
    /// The charger was just given back and macOS has not started charging yet (it can take a while).
    public var resuming = false
    public var commandFailed = false
    /// The latest battery level the runner saw, so the panel can offer Discharge only when it applies.
    public var level: Int?
    public var waitingForWake = false
    /// The limit the runner is working towards (100 while Top Up is on).
    public var target = 100
    /// Lower edge of the sailing range while a confirmed hold sails; nil without Sailing.
    public var sailFloor: Int?
    /// The confirmed cut is a heat pause (the limit alone would let it charge); the battery temperature that caused it.
    public var heatPausedAtC: Double?
    /// The limit is being kept by macOS's own charge limit: the Mac stays on the charger while it holds (no helper needed).
    public var native = false
    /// Charging above target is observable. The reason cannot be inferred from level alone.
    public var chargingAboveTarget = false
    public var gaugingDetected = false
    public var observed: NativeLimitReading?
    public var checkedAt: Date?
    public var plannedLimit: Int?
    public var unverified = false
    public var restorePending = false
    public var monitoring = false
    public var running = false
    public var heatRequested = false
    public var heatCooldown = false
    public var lastSample: Date?
    /// The confirmed hold is a charger cut, so macOS runs the Mac on its battery while it lasts and may dim the display
    /// ("Slightly dim the display on battery"). False for macOS-limit holds, discharges (asked for) and when nothing is held.
    public var holdRunsOnBattery = false
    /// A hold or pause is in place and the charger is cut for it (the Mac runs on its battery); false for macOS-limit holds.
    public var chargerCut: Bool { holdingAt != nil && !native }

    public init() {}

    public static let notResumedText = "Charging has not resumed. Unplug and replug the charger."
    /// Shown while a cut hold runs the Mac on its battery: macOS treats that as unplugged and may dim the screen.
    public static let dimmingTip = "While the limit holds, your Mac runs on its battery, so macOS may dim the screen. To stop that, turn off \"Slightly dim the display on battery\" in System Settings > Battery > Options."

    /// The confirmed hold in words, with its reason: heat, discharge, sailing range or the limit. Nil when nothing is held.
    public var holdText: String? {
        guard let n = holdingAt else { return nil }
        if let t = heatPausedAtC { return "Paused: battery is \(SystemText.temperature(t))" }
        if discharging { return "Discharging to \(n)%" }
        if let f = sailFloor, f < n { return "Sailing \(f)–\(n)%" }
        return "Holding at \(n)%"
    }

    /// Only explain a sustained overshoot while the evidence and the requested target still match.
    @MainActor public func excessChargingNote(settings: ChargeLimitSettings, at now: Date) -> String? {
        guard chargingAboveTarget, recent(now), !monitoring, !settings.monitorOnly,
              !restorePending, !waitingForWake, target < 100, target == settings.effectiveLimit else { return nil }
        if gaugingDetected {
            return "Charging past \(target)%. macOS requested a full charge to calibrate the battery estimate."
        }
        if recentLimit(at: now)?.overrideActive == true {
            return "Charging past \(target)%. macOS reports a temporary override of the limit."
        }
        return "Charging past \(target)%. The cause is unknown. Check the limit in Battery protection."
    }

    public var reasonText: String {
        if chargingNotResumed { return Self.notResumedText }
        if restorePending { return "Could not verify the previous system limit. Check Battery settings." }
        if monitoring { return "Monitoring only" }
        if chargingAboveTarget && gaugingDetected { return "macOS logged a charge-to-full calibration request." }
        if chargingAboveTarget { return "Charging above the target. The reason is unknown." }
        if native {
            if observed?.overrideActive == true { return "macOS reports a temporary override." }
            if unverified { return "Charge limit unverified. Check Battery settings." }
            if let h = holdText { return h }
            if commandFailed { return "Could not set the macOS charge limit. Trying again." }
            return "Charging up to \(target)%"
        }
        switch helperStatus {
        case .notInstalled: return "Install the charging helper in Settings to use this."
        case .needsApproval: return "Approve Apple Cart in Login Items."
        case .outdated: return "The charging helper is out of date. Repair it in Settings."
        case .unreachable: return "The charging helper is not answering. Repair it in Settings."
        case .unsupported: return "Not supported on this Mac."
        case .ready:
            if let h = holdText { return h }
            if waitingForWake { return "Waiting for the Mac to wake." }
            if commandFailed { return "Could not reach the charging helper. Trying again." }
            return "Charging up to \(target)%"
        }
    }
}

/// The single writer to the helper. While the Battery tool is on it turns each battery reading into
/// ChargePolicy decisions: cut the adapter (renewed every 30 s on a 90 s helper lease) while holding,
/// restore it when allowed, then check that charging really resumed (the spike saw it stall until a replug).
@MainActor @Observable
public final class ChargeLimiter {
    public static let renewEvery: TimeInterval = 30
    /// A new cut is held at least this long before the limit may release it.
    public static let minHold: TimeInterval = 60
    public static let verifyWindow: TimeInterval = 180
    /// Re-send the restore at these points if charging has not resumed.
    public static let retryAt: [TimeInterval] = [60, 120]
    /// Right after a restore macOS can still report battery power for a few seconds.
    public static let unplugGrace: TimeInterval = 30
    /// During a cut, an unplugged reading longer than this is taken as a real unplug (unless cuts are known to hide the plug).
    public static let unplugDuringCutGrace: TimeInterval = 10
    /// Cuts are only started or renewed from a reading at most this old.
    public static let freshReading: TimeInterval = 15
    /// Released-for-unplug readings that came straight back as plugged before we believe the cut hides the plug.
    public static let hiddenPlugSightings = 2
    /// Unplugged this long with no cut active: it was a real unplug, so forget what we learned.
    public static let forgetHiddenPlugAfter: TimeInterval = 180
    public static let statusEvery: TimeInterval = 30
    /// The helper's own lease; past this a cut has certainly been undone by the helper.
    public static let leaseSeconds: TimeInterval = 90

    public private(set) var state = ChargeLimitState()
    public let protection: ProtectionLog
    public weak var fans: FanRunner?
    public weak var light: LEDRunner?
    public var checkGauging: (@Sendable () async -> Bool)?
    public var onWarning: ((String) -> Void)?
    public private(set) var switching = false
    private var suspended = false
    private var generation = 0
    private var appliedTarget: Int?
    private var recheck = true
    private var observedAt: Date?
    private var awaitingSampleSince: Date?
    private var lastWarning: String?
    private var alertsSent: [String:Date] = [:]
    private var overSince: Date?
    private var lastEvidence: Date?
    private var lastUserLimit: Int?
    private var externalChange = false
    private var wokeAt: Date?
    private var nextWakeCheck = false
    private var watchedTarget: Int?
    public func recheckNow() async {
        recheck = true
        statusCheckedAt = nil
        await reevaluate()
    }
    public func retryControl() async {
        guard !settings.monitorOnly else { return }
        externalChange = false
        appliedTarget = nil
        nativeRetryAt = nil
        await recheckNow()
    }
    public var needsPermissionToReapply: Bool { externalChange }


    @ObservationIgnored private let settings: ChargeLimitSettings
    @ObservationIgnored private let controller: ChargeController
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var toolEnabled = false
    @ObservationIgnored private var cutStartedAt: Date?     // when the current run of cuts began
    @ObservationIgnored private var lastCut: Date?          // the helper confirmed a cut at this time
    @ObservationIgnored private var maybeCutUntil: Date?    // a cut was sent and may be live until then (even unconfirmed)
    @ObservationIgnored private var restoredAt: Date? { didSet { state.resuming = restoredAt != nil } } // checking that charging resumed since then
    @ObservationIgnored private var retries = 0
    @ObservationIgnored private var unpluggedInCutSince: Date?
    @ObservationIgnored private var releasedForUnplugAt: Date?
    /// Learned this session: our cut makes macOS report "unplugged" even with the charger in.
    @ObservationIgnored private(set) var cutHidesPlug = false
    @ObservationIgnored private var plugCameBack = 0
    @ObservationIgnored private var unpluggedWithoutCutSince: Date?
    /// A known cut was outstanding when the helper stopped being ready; check charging when it is back.
    @ObservationIgnored private var cutUndoneWhileAway = false
    @ObservationIgnored private var statusCheckedAt: Date?
    @ObservationIgnored private var lastReading: BatteryReading?
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var again = false
    @ObservationIgnored private var heat = HeatGuard()
    /// macOS's own charge limit, used for holds at 80% and up so the Mac stays on the charger (nil: cuts only).
    @ObservationIgnored private let native: NativeChargeLimit?
    @ObservationIgnored private let nativeSnapshot: NativeLimitSnapshotStore
    /// Nil until checked; false after the check or repeated failed writes (then holds fall back to cuts).
    @ObservationIgnored private(set) var nativeSupported: Bool?
    /// The macOS limit value we last confirmed by reading it back.
    @ObservationIgnored private var nativeConfirmed: Int?
    @ObservationIgnored private var nativeFailures = 0
    @ObservationIgnored private var nativeRetryAt: Date?
    @ObservationIgnored private var nativeSailing = false
    /// Require sustained readings, not a single percentage wobble.
    public static let nativeOvershootAfter: TimeInterval = 60
    /// Writes that fail this many times in a row stop the macOS-limit route for this session.
    public static let nativeMaxFailures = 3
    public static let nativeRetryAfter: TimeInterval = 30

    public init(settings: ChargeLimitSettings, controller: ChargeController, native: NativeChargeLimit? = nil,
                nativeSnapshot: NativeLimitSnapshotStore = NativeLimitSnapshotStore(), now: @escaping () -> Date = Date.init) {
        self.settings = settings
        protection = ProtectionLog(defaults: settings.defaults)
        self.controller = controller
        self.native = native
        self.nativeSnapshot = nativeSnapshot
        self.now = now
    }

    public var latestEvidence: BatteryReading? { lastReading }
    public var wantsReadings: Bool {
        toolEnabled && (settings.monitorOnly || settings.limit < 100 || settings.topUpActive || settings.heatProtection || lastCut != nil || cutMayBeLive || restoredAt != nil)
    }

    private var cutMayBeLive: Bool { maybeCutUntil.map { now() < $0 } ?? false }

    public func setToolEnabled(_ on: Bool) async {
        generation += 1
        toolEnabled = on
        state.running = on
        state.monitoring = settings.monitorOnly
        if on {
            suspended = false
            if !settings.monitorOnly, nativeSnapshot.load() != nil && nativeSnapshot.requested == nil { nativeSnapshot.clear() }
            recheck = true
            awaitingSampleSince = now()
            lastWarning = nil
            protection.begin(at: now())
            if nativeSupported == nil, let native { nativeSupported = await native.isSupported() }
            await refreshHelperStatus()
            await evaluate(lastReading)
        } else {
            if !settings.monitorOnly { await handBack() }
            overSince = nil; state.chargingAboveTarget = false; state.gaugingDetected = false
            protection.end(at: now())
            lastReading = nil
            state.lastSample = nil
            await protection.flush()
        }
    }

    private func handBack() async {
        clearCommandState()
        heat = HeatGuard()
        await leaveNative(force: true)
        if await controller.resetAll() == .applied { maybeCutUntil = nil }
        else if cutMayBeLive { state.restorePending = true }
    }

    /// A one-time handoff releases our own controls before read-only operation.
    public func changeMonitoring(_ enabled: Bool) async {
        guard enabled != settings.monitorOnly, !switching else { return }
        switching = true
        generation += 1
        if enabled {
            if toolEnabled { await handBack() }
            settings.setTopUp(false)
            settings.setDischarge(false)
        }
        settings.setMonitorOnly(enabled)
        await light?.evaluate()
        externalChange = false
        state.heatPausedAtC = nil
        state.monitoring = enabled
        recheck = true
        appliedTarget = nil
        overSince = nil
        state.chargingAboveTarget = false
        state.gaugingDetected = false
        state.commandFailed = false
        switching = false
        protection.event(enabled ? "Monitoring only" : "Charge control enabled", at: now())
        await reevaluate()
    }

    public func systemWillSleep() {
        guard toolEnabled else { return }
        generation += 1
        suspended = true
        state.lastSample = nil
        lastReading = nil
        state.holdingAt = nil
        state.checkedAt = nil
        state.observed = nil
        nativeConfirmed = nil
        overSince = nil
        state.chargingAboveTarget = false
        state.gaugingDetected = false
        protection.event("Sleep", at: now())
    }

    /// The Mac woke. If we had a cut, the helper undid it before sleep: check that charging resumes.
    /// Without a cut of ours nothing is checked, so macOS's own holds (Optimized Battery Charging) never warn.
    public func systemDidWake() async {
        guard toolEnabled else { return }
        suspended = false
        recheck = true
        overSince = nil
        wokeAt = now()
        awaitingSampleSince = wokeAt
        nextWakeCheck = true
        protection.event("Wake", at: now())
        if lastCut != nil || cutMayBeLive { helperUndidCut() }
        statusCheckedAt = nil
        await evaluate(lastReading)
    }

    /// After install, repair or approval: ask the helper again right away.
    public func refreshHelperStatus() async {
        statusCheckedAt = now()
        let report = await controller.status()
        state.helperStatus = report.status
        guard !settings.monitorOnly else { return }
        guard report.status == .ready else { return }
        if cutUndoneWhileAway { cutUndoneWhileAway = false; restoredAt = now(); retries = 0 }
        if report.adapterCut == false, lastCut != nil {
            helperUndidCut() // lease, sleep or restart: stop claiming a hold and check charging resumes
        } else if report.adapterCut == true, lastCut == nil, !cutMayBeLive {
            maybeCutUntil = now().addingTimeInterval(Self.leaseSeconds) // a cut we do not know about: restore it if not holding
        }
    }

    /// Re-run the policy now (Top Up or the limit changed).
    public func reevaluate() async { await evaluate(lastReading) }

    /// Feed every battery reading and power event in. Calls are serialized; a call that arrives while one is
    /// running is folded into one more pass with the newest reading.
    public func evaluate(_ reading: BatteryReading?) async {
        if let reading, !suspended, wokeAt.map({ reading.date >= $0 }) ?? true { lastReading = reading }
        guard !busy else { again = true; return }
        busy = true
        defer { busy = false }
        repeat {
            again = false
            let epoch = generation
            await step(lastReading)
            if toolEnabled && !switching && !suspended && generation == epoch { recordEvidence() }
        } while again
    }

    /// Before quit or delete-all: adapter on, whatever state we were in.
    public func shutdown() async { await setToolEnabled(false) }

    private func helperUndidCut() {
        lastCut = nil; maybeCutUntil = nil; state.holdingAt = nil; state.holdRunsOnBattery = false
        restoredAt = now(); retries = 0
    }

    private func clearCommandState() {
        lastCut = nil; restoredAt = nil; unpluggedInCutSince = nil; releasedForUnplugAt = nil; cutStartedAt = nil
        heat = HeatGuard()
        state.holdingAt = nil; state.chargingNotResumed = false; state.commandFailed = false; state.waitingForWake = false
        state.holdRunsOnBattery = false
    }

    private func step(_ r: BatteryReading?) async {
        guard toolEnabled, !switching, !suspended else { return }
        let epoch = generation
        state.lastSample = r?.date
        if lastUserLimit != settings.effectiveLimit {
            lastUserLimit = settings.effectiveLimit
            externalChange = false
        }
        state.heatRequested = false
        state.heatCooldown = false
        if statusCheckedAt.map({ now().timeIntervalSince($0) >= Self.statusEvery }) ?? true { await refreshHelperStatus() }
        guard epoch == generation else { return }
        if settings.monitorOnly {
            state.target = settings.limit
            if let native, needsRead { await observe(native) }
            return
        }
        let cut = lastCut != nil
        // Our own cut (or its aftermath) makes macOS report battery power, so only a plugged reading may end Top Up then.
        if let r, abs(now().timeIntervalSince(r.date)) <= Self.freshReading, (!cut && restoredAt == nil) || r.isPluggedIn { settings.observe(r) }
        state.target = settings.effectiveLimit
        if let r { state.level = r.percent }
        let useNative = nativeEligible
        if !useNative, nativeConfirmed != nil || nativeSnapshot.load() != nil { await leaveNative() }
        if !useNative, let native, needsRead { await observe(native) }
        guard epoch == generation else { return }
        let helperReady = state.helperStatus == .ready
        if !helperReady {
            // Nothing can be commanded safely. If a cut may still be live, ask for the restore anyway.
            if lastCut != nil || cutMayBeLive { cutUndoneWhileAway = true }
            if cutMayBeLive, await controller.resetAll() == .applied { maybeCutUntil = nil }
            clearCommandState()
            guard generation == epoch else { return }
            // macOS's own limit needs no helper.
            guard useNative else { state.native = false; return }
        }
        if !cut, let r { learnPlug(r) }
        let seen = plugAdjusted(r, cut: cut)
        var decision = ChargePolicy.decide(reading: seen, settings: settings)
        // Charging takes a while to start after a restore; "not charging" in that wait must not re-cut below the limit.
        if case .holdCharging = decision, restoredAt != nil, let seen, seen.limitLevel < settings.effectiveLimit { decision = .allowCharging }
        // A cut that has only just begun is not released for a one-point wobble of the reading (the battery's own figure
        // jitters by a point or two): holding for a minute first keeps it from switching on and off every few seconds.
        if decision == .allowCharging, lastCut != nil, let started = cutStartedAt, now().timeIntervalSince(started) < Self.minHold,
           let seen, seen.isPluggedIn, seen.limitLevel > settings.effectiveLimit - 3, settings.effectiveLimit < 100,
           seen.limitLevel > ChargePolicy.emergencyFloor { // the floor's "charge now" always wins
            decision = .holdCharging(at: settings.effectiveLimit)
        }
        let freshReading = r.map { abs(now().timeIntervalSince($0.date)) <= Self.freshReading } ?? false
        let hot = heat.update(temperatureC: freshReading ? seen?.temperatureC : nil, maxC: settings.heatMaxC, enabled: settings.heatProtection,
                              pluggedIn: seen?.isPluggedIn ?? false, now: now())
        state.heatRequested = hot
        state.heatCooldown = heat.mustChargeUntil.map { $0 > now() } ?? false
        let limitDecision = decision
        decision = ChargePolicy.applyingHeat(decision, paused: hot, reading: seen, limit: settings.effectiveLimit)
        let heatC = decision != limitDecision ? seen?.temperatureC : nil
        // Holds at 80% and up go to macOS's own limit, so the Mac stays on the charger. A discharge (asked for) and a heat
        // pause still need the charger cut: both mean running on the battery.
        if useNative, heatC == nil, !decision.isDischarge {
            await holdNatively(freshReading ? r : nil)
            return
        }
        state.native = false; state.plannedLimit = nil
        guard helperReady else { return }
        switch decision {
        case .holdCharging(let at), .discharge(to: let at):
            await hold(decision, at: at, reading: r, heatC: heatC)
        case .allowCharging:
            await allow(r)
        }
    }

    /// We released a cut for an "unplug" and the plug came straight back: our cut probably hides the charger.
    /// A real quick unplug and replug looks the same once, so it takes two sightings; a long real unplug forgets it.
    private func learnPlug(_ r: BatteryReading) {
        if r.isPluggedIn { unpluggedWithoutCutSince = nil } else {
            let since = unpluggedWithoutCutSince ?? now()
            unpluggedWithoutCutSince = since
            if now().timeIntervalSince(since) > Self.forgetHiddenPlugAfter { cutHidesPlug = false; plugCameBack = 0 }
        }
        guard let released = releasedForUnplugAt else { return }
        if r.isPluggedIn {
            if now().timeIntervalSince(released) <= Self.unplugGrace {
                plugCameBack += 1
                if plugCameBack >= Self.hiddenPlugSightings { cutHidesPlug = true }
            }
            releasedForUnplugAt = nil
        } else if now().timeIntervalSince(released) > Self.unplugGrace {
            releasedForUnplugAt = nil
        }
    }

    /// While our cut is active macOS may report battery power. AdapterDetails (already folded into isPluggedIn by the
    /// sampler) is the first signal; failing that, an unplugged reading is given a short grace, then taken as real.
    private func plugAdjusted(_ r: BatteryReading?, cut: Bool) -> BatteryReading? {
        guard cut, var x = r, !x.isPluggedIn else { unpluggedInCutSince = nil; return r }
        if cutHidesPlug { x.isPluggedIn = true; return x }
        let since = unpluggedInCutSince ?? now()
        unpluggedInCutSince = since
        if now().timeIntervalSince(since) < Self.unplugDuringCutGrace { x.isPluggedIn = true; return x }
        releasedForUnplugAt = now()
        return r
    }

    private func hold(_ decision: ChargeDecision, at: Int, reading r: BatteryReading?, heatC: Double?) async {
        // On this Mac hold and discharge are the same adapter cut; only the wording differs.
        let discharging = decision != .holdCharging(at: at)
        let sailFloor = settings.effectiveSailing ? settings.sailFloor : nil
        guard let r, abs(now().timeIntervalSince(r.date)) <= Self.freshReading else {
            // Never start or renew a cut from a stale reading; let the lease lapse instead.
            if let last = lastCut, now().timeIntervalSince(last) >= Self.leaseSeconds { lastCut = nil; state.holdingAt = nil }
            return
        }
        if let last = lastCut, now().timeIntervalSince(last) < Self.renewEvery {
            state.holdingAt = at; state.discharging = discharging; state.sailFloor = sailFloor; state.heatPausedAtC = heatC
            state.holdRunsOnBattery = !discharging
            return
        }
        let wasCut = lastCut != nil
        if !wasCut { cutStartedAt = now() }
        maybeCutUntil = now().addingTimeInterval(Self.leaseSeconds)
        let result = await controller.apply(decision)
        guard toolEnabled && !settings.monitorOnly && !switching && !suspended else { if await controller.resetAll() == .applied { maybeCutUntil = nil }; return }
        if result == .applied {
            lastCut = now(); restoredAt = nil
            state.holdingAt = at; state.discharging = discharging; state.sailFloor = sailFloor; state.heatPausedAtC = heatC
            state.holdRunsOnBattery = !discharging
            state.chargingNotResumed = false
            state.commandFailed = false; state.waitingForWake = false
        } else if result == .sleeping {
            // Refused before anything was written: the helper restored for sleep and blocks cuts until power-on.
            lastCut = nil; maybeCutUntil = nil; state.holdingAt = nil; state.holdRunsOnBattery = false; state.waitingForWake = true
            if wasCut { restoredAt = now(); retries = 0 } // our cut was undone by the helper: still check charging resumes
        } else {
            // Failed or timed out: the cut may still have landed. Ask for the restore now, and keep asking while it may be live.
            lastCut = nil; state.holdingAt = nil; state.holdRunsOnBattery = false; state.commandFailed = true
            if await controller.resetAll() == .applied { maybeCutUntil = nil }
            if wasCut { restoredAt = now(); retries = 0 }
            await refreshHelperStatus()
        }
    }

    private func allow(_ r: BatteryReading?) async {
        state.holdingAt = nil; state.holdRunsOnBattery = false
        if lastCut != nil || cutMayBeLive {
            let result = await controller.apply(.allowCharging)
            if result == .applied || !cutMayBeLive {
                lastCut = nil; maybeCutUntil = nil; unpluggedInCutSince = nil
                restoredAt = now(); retries = 0; state.commandFailed = false
            } else {
                state.commandFailed = true // a cut may be live: send the restore again next pass
            }
            return
        }
        state.waitingForWake = false
        if let start = restoredAt { await verifyResume(r, since: start) }
    }

    // MARK: macOS's own charge limit

    /// Limits of 80% and up use macOS's limit when this Mac has it (Top Up keeps the route and lifts it to 100).
    public var usesMacOSLimit: Bool { nativeEligible }
    /// "Will sail to X%": macOS's limit cannot sail below 80%.
    public var shownSailFloor: Int { nativeEligible ? settings.nativeSailFloor : settings.sailFloor }

    /// At the native minimum there is no separate lower target for Apple Cart to set.
    public var sailingManagementNote: String? {
        guard settings.effectiveSailing, !settings.monitorOnly, nativeEligible,
              settings.nativeSailFloor == settings.limit else { return nil }
        return "Sailing managed by macOS"
    }

    private var nativeEligible: Bool {
        guard native != nil, nativeSupported == true else { return false }
        return settings.limit >= NativeChargeLimits.minimum && settings.limit < 100
    }

    /// One pass of the macOS-limit route: make sure no cut of ours is live, keep macOS's limit on the planned value
    /// (Sailing lets it follow the battery down to the floor), and claim a hold only once macOS read it back.
    private var needsRead: Bool {
        recheck || observedAt.map { abs(now().timeIntervalSince($0)) >= Self.statusEvery } ?? true
    }

    private func observe(_ client: NativeChargeLimit) async {
        let epoch = generation
        let actual = await client.current()
        guard epoch == generation else { return }
        recheck = false
        observedAt = now()
        state.checkedAt = now()
        state.observed = actual
    }

    private func holdNatively(_ r: BatteryReading?) async {
        guard let native else { return }
        let epoch = generation
        state.native = true
        state.discharging = false; state.heatPausedAtC = nil; state.holdRunsOnBattery = false; state.chargingNotResumed = false
        // A cut from before (a discharge, a heat pause, a limit below 80) goes away: on this route the charger stays on.
        if lastCut != nil || cutMayBeLive {
            if state.helperStatus == .ready, await controller.apply(.allowCharging) == .applied || !cutMayBeLive {
                lastCut = nil; maybeCutUntil = nil; unpluggedInCutSince = nil; cutStartedAt = nil
            }
        }
        restoredAt = nil
        guard epoch == generation else { return }
        let limit = settings.effectiveLimit
        let floor = NativeChargePlan.floor(limit: limit, sailFloor: settings.effectiveSailing ? settings.sailFloor : nil)
        // macOS's limit works on macOS's own percentage, so the plan does too.
        let target = NativeChargePlan.target(level: r?.percent, limit: limit, floor: floor, latched: &nativeSailing)
        let targetChanged = state.plannedLimit != target
        state.plannedLimit = target
        state.holdingAt = nil
        if needsRead || targetChanged {
            await observe(native)
            guard epoch == generation else { return }
        }
        guard let actual = state.observed, actual.overrideActive != true,
              !actual.enabled || actual.limit != nil else {
            state.unverified = true
            nativeConfirmed = nil
            return
        }
        state.unverified = false
        if let owned = nativeSnapshot.requested, !actual.confirms(owned),
           nativeFailures == 0 && !state.commandFailed {
            // Includes an external change while the app was asleep or offline.
            nativeSnapshot.clear()
            externalChange = true
        }
        if actual.confirms(target) {
            externalChange = false
            state.restorePending = false
            nativeConfirmed = target
            appliedTarget = target
            nativeFailures = 0
            nativeRetryAt = nil
            state.commandFailed = false
        } else if externalChange || appliedTarget == target {
            // Another controller or the user changed it. Never fight them.
            nativeConfirmed = nil
            state.unverified = true
            externalChange = true
            nativeSnapshot.clear()
            return
        } else if nativeRetryAt.map({ now() >= $0 }) ?? true {
            if nativeSnapshot.load() == nil { nativeSnapshot.save(actual) }
            nativeSnapshot.record(target)
            let back = await native.setLimit(target)
            guard generation == epoch else { return }
            state.observed = back
            state.checkedAt = now()
            observedAt = now()
            if back?.confirms(target) == true {
                state.restorePending = false
                nativeConfirmed = target; appliedTarget = target
                nativeFailures = 0; nativeRetryAt = nil; state.commandFailed = false
            } else {
                nativeConfirmed = nil
                state.commandFailed = true
                nativeRetryAt = now().addingTimeInterval(Self.nativeRetryAfter)
                guard let back, back.overrideActive != true else {
                    state.unverified = true
                    return
                }
                nativeFailures += 1
                if nativeFailures >= Self.nativeMaxFailures {
                    nativeSupported = false
                    await leaveNative(force: true)
                    state.native = false; state.commandFailed = false
                    return
                }
            }
        }
        state.waitingForWake = false
        let holding = nativeConfirmed == target && target < 100 && (r.map { $0.isPluggedIn && !$0.isCharging && $0.percent >= target - 1 && $0.percent <= target + 1 } ?? false)
        state.holdingAt = holding ? limit : nil
        state.sailFloor = holding && floor < limit ? floor : nil
    }

    private func recordEvidence() {
        let time = now()
        let fresh = lastReading.flatMap { abs($0.date.timeIntervalSince(time)) <= Self.freshReading ? $0 : nil }
        let chargingOver = !settings.monitorOnly && settings.effectiveLimit < 100 && fresh.map {
            $0.isPluggedIn && $0.isCharging && $0.percent > settings.effectiveLimit
        } == true
        if watchedTarget != settings.effectiveLimit { overSince = nil; watchedTarget = settings.effectiveLimit }
        if let lastEvidence, time.timeIntervalSince(lastEvidence) > 75 { overSince = nil }
        lastEvidence = time
        overSince = chargingOver ? (overSince ?? time) : nil
        let alreadyOver = state.chargingAboveTarget
        state.chargingAboveTarget = overSince.map { time.timeIntervalSince($0) >= Self.nativeOvershootAfter } ?? false
        if !state.chargingAboveTarget { state.gaugingDetected = false }
        if !alreadyOver, state.chargingAboveTarget, let checkGauging {
            let beginning = overSince
            let epoch = generation
            Task { [weak self] in
                guard await checkGauging(), let self, self.generation == epoch,
                      self.overSince == beginning, self.state.chargingAboveTarget else { return }
                self.state.gaugingDetected = true
                self.protection.event("macOS logged a gauging override", at: self.now())
            }
        }
        let warning = state.issue(settings: settings, reading: fresh, at: time)
        let sampling = wantsReadings || protection.enabled
        if !sampling { awaitingSampleSince = time }
        let overdue = awaitingSampleSince.map { time.timeIntervalSince($0) > Self.freshReading } ?? false
        if warning != lastWarning, state.restorePending || (sampling && (fresh != nil || overdue)) {
            if let warning {
                protection.event(warning, at: time)
                if settings.alerts, alertsSent[warning].map({time.timeIntervalSince($0) >= 300}) ?? true {
                    alertsSent[warning] = time
                    onWarning?(warning)
                }
            } else if lastWarning != nil { protection.event("Warning cleared", at: time) }
            lastWarning = warning
        }
        if let fresh {
            if nextWakeCheck {
                protection.event("First sample after wake · " + state.systemLimit(at:time), at:time)
                nextWakeCheck = false
            }
            protection.sample(fresh, state: state, at: time)
        }
    }

    /// Give macOS's limit back to what the person had before Apple Cart changed it. A failed restore keeps the snapshot and
    /// is tried again on a later pass (at most every `nativeRetryAfter`), or at the next launch.
    private func leaveNative(force: Bool = false) async {
        nativeConfirmed = nil; nativeSailing = false; appliedTarget = nil; recheck = true
        state.native = false; state.plannedLimit = nil; state.observed = nil; state.checkedAt = nil; state.unverified = false
        guard let native, let before = nativeSnapshot.load() else { nativeRetryAt = nil; return }
        if !force, let t = nativeRetryAt, now() < t { return }
        state.restorePending = true
        guard before.overrideActive != true, !before.enabled || before.limit != nil else { return }
        let value = before.enabled ? before.limit! : 100
        guard let live = await native.current(), live.overrideActive != true else { return }
        guard nativeSnapshot.requested.map({ live.confirms($0) }) == true else {
            // The OS or user changed this setting. The saved value is no longer ours to restore.
            nativeSnapshot.clear(); nativeRetryAt = nil; state.restorePending = false
            return
        }
        if live.confirms(value) {
            nativeSnapshot.clear(); nativeRetryAt = nil; state.restorePending = false
            return
        }
        if let back = await native.setLimit(value), back.confirms(value) {
            nativeSnapshot.clear(); nativeRetryAt = nil; state.restorePending = false
        } else {
            nativeRetryAt = now().addingTimeInterval(Self.nativeRetryAfter)
        }
    }

    private func verifyResume(_ r: BatteryReading?, since start: Date) async {
        guard let r else { return }
        let elapsed = now().timeIntervalSince(start)
        let resumed = (r.isPluggedIn && r.isCharging) || r.percent >= settings.effectiveLimit
        let reallyUnplugged = !r.isPluggedIn && elapsed >= Self.unplugGrace
        if resumed || reallyUnplugged {
            restoredAt = nil; state.chargingNotResumed = false
            return
        }
        if elapsed >= Self.verifyWindow { state.chargingNotResumed = true; return }
        if retries < Self.retryAt.count, elapsed >= Self.retryAt[retries] {
            retries += 1
            _ = await controller.apply(.allowCharging)
        }
    }
}
