import AppKit
import Charts
import Core
import SwiftUI

/// A shared view for Battery settings and the panel's shield popover.
public struct ProtectionDashboard: View {
    let settings: ChargeLimitSettings
    let limiter: ChargeLimiter
    let fan: FanRunner?
    let led: LEDRunner?
    @State private var clear = false
    @State private var temperature = false
    @State private var saveError = false
    @State private var exporting = false
    @State private var showEvents = false

    public init(settings: ChargeLimitSettings, limiter: ChargeLimiter, fan: FanRunner? = nil, led: LEDRunner? = nil) {
        self.settings = settings
        self.limiter = limiter
        self.fan = fan
        self.led = led
    }

    private var log: ProtectionLog { limiter.protection }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TimelineView(.periodic(from: .now, by: 5)) { context in
                status(context.date)
            }
            SettingsCard {
                SettingsRow(
                    "Monitor only",
                    detail:
                        "Let macOS control charging and MagSafe. Monitoring continues. Fan settings stay unchanged."
                ) {
                    Toggle(
                        "Monitor only",
                        isOn: Binding(
                            get: { settings.monitorOnly },
                            set: { value in
                                Task {
                                    await limiter.changeMonitoring(value)
                                    if limiter.light == nil { await led?.evaluate() }
                                }
                            })
                    ).disabled(limiter.switching)
                }
                SettingsRow(
                    "Protection alerts",
                    detail: "Get alerts if charging stays above the limit, protection stops or a restore fails."
                ) {
                    Toggle("Protection alerts", isOn: Binding(get: { settings.alerts }, set: { settings.alerts = $0 }))
                }
                SettingsRow(
                    "Seven-day history",
                    detail:
                        "Save readings every 5 minutes and recent events locally. Turning this off erases both."
                ) {
                    Toggle(
                        "Seven-day history",
                        isOn: Binding(
                            get: { log.enabled },
                            set: { value in
                                if value { log.setEnabled(true) } else { clear = true }
                            }))
                }
            }
            .toggleStyle(.switch).labelsHidden()
            .confirmationDialog("Turn off history and erase recorded samples and events?", isPresented: $clear) {
                Button("Erase and turn off", role: .destructive) { log.setEnabled(false) }
            }
            if log.enabled { history }
        }
        .tint(Palette.accent)
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(Palette.secondary)
            Spacer(minLength: 10)
            Text(value).fontWeight(.medium).monospacedDigit().multilineTextAlignment(.trailing)
        }.accessibilityElement(children: .combine)
    }

    private var fans: String {
        guard let state = fan?.state, state.reading != nil else { return "Not sampled" }
        if state.noFan { return "Fanless" }
        if state.otherAppControls { return "Another controller" }
        if state.fanNotResponding || state.commandFailed { return "Check Fan speed" }
        return state.subtitle
    }

    private func status(_ time: Date) -> some View {
        let state = limiter.state
        let reading = state.recent(time) ? limiter.latestEvidence : nil
        let warning = state.issue(settings: settings, reading: reading, at: time)
        let headline =
            !state.running
            ? "Off"
            : warning != nil
                ? "Check"
                : settings.monitorOnly
                    ? "Monitor only"
                    : state.chargerCut
                        ? "Paused" : state.holdingAt != nil ? "Holding" : state.native ? "Managing" : "Watching"
        let heat = state.heatStatus(settings, reading: reading, at: time)
        let temperature = reading?.temperatureC.map { String(format: "%.1f °C", $0) } ?? "Unavailable"
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("Battery protection", systemImage: "shield.lefthalf.filled").font(.headline)
                Spacer()
                Text(headline)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(warning == nil ? Palette.accent : Palette.amberText)
                    .padding(.vertical, 4).padding(.horizontal, 9).background(Palette.raised, in: Capsule())
            }
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.amberText)
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            row("Charge", reading?.shownPercentText ?? "—")
            row("Saved target", "\(settings.limit)%" + (settings.topUpActive ? " · Top Up" : ""))
            row("macOS limit", state.systemLimit(at: time))
            if let plan = state.plannedLimit, plan != settings.limit { row("Requested now", "\(plan)%") }
            row(
                "Power source",
                state.chargerCut
                    ? "Battery · adapter paused"
                    : reading.map { $0.isPluggedIn ? "Power adapter" : "Battery" } ?? "Unknown")
            row("Battery power", reading.map { String(format: "%+.1f W", $0.batteryWatts) } ?? "—")
            Divider()
            row("Battery temperature", temperature)
            row(settings.heatProtection ? "Heat protection · \(Int(settings.heatMaxC)) °C" : "Heat protection", heat)
            row("Charging helper", state.running ? state.helperLabel : "Not checked")
            row("Fan control", fans)
            if let checked = state.checkedAt {
                row("Last limit check", checked.formatted(date: .omitted, time: .standard))
            }
            row("Last reading", state.lastSample?.formatted(date: .omitted, time: .standard) ?? "Waiting")
            HStack {
                if let url = DimmingTip.batterySettings { Link("macOS Battery settings", destination: url) }
                Spacer()
                if limiter.needsPermissionToReapply && !settings.monitorOnly {
                    Button("Reapply target") { Task { await limiter.retryControl() } }
                } else {
                    Button("Check now") { Task { await limiter.recheckNow() } }
                }
            }.font(.callout).disabled(!state.running)
        }
        .toolCard()
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Last seven days").font(.headline)
                Spacer()
                Button(exporting ? "Exporting…" : "Export CSV", action: export).disabled(exporting || log.points.isEmpty)
            }
            if log.saveFailed {
                Label("History could not be saved. Export CSV before quitting.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Palette.amberText)
            }
            if log.points.isEmpty {
                Text("Waiting for the first reading.").hint()
            } else {
                Picker("Metric", selection: $temperature) {
                    Text("Charge %").tag(false)
                    Text("Temperature °C").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                Chart(log.points, id: \.date) { point in
                    if let value = temperature ? point.celsius : Double(point.percent) {
                        PointMark(x: .value("Time", point.date), y: .value(temperature ? "°C" : "%", value))
                            .symbolSize(12).foregroundStyle(point.charging ? Palette.accent : Palette.secondary)
                    }
                }.frame(height: 125)
                ProgressView(value: log.fraction)
                let hours = min(168, Int(log.elapsed / 3600))
                row("Time elapsed", "\(hours) of 168 hours")
                row("Readings", "\(log.points.count) of 2,016 expected")
                row("Verified limit samples", String(log.points.filter(\.verified).count))
                let peak = log.points.compactMap(\.celsius).max().map { String(format: "%.1f °C", $0) } ?? "—"
                row("Peak temperature", peak)
                row("Charging samples", String(log.points.filter(\.charging).count))
                row("Hold samples", String(log.points.filter(\.held).count))
                row("Above target while charging", String(log.points.filter(\.over).count))
                Text(
                    "Green dots indicate charging. Elapsed time includes gaps and doesn’t confirm sleep, wake or holds."
                )
                .font(.caption).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !log.events.isEmpty {
                DisclosureGroup("Recent events", isExpanded: $showEvents) {
                    ForEach(Array(log.events.suffix(20).reversed().enumerated()), id: \.offset) { _, event in
                        row(event.date.formatted(date: .numeric, time: .shortened), event.message).font(.caption)
                            .padding(.vertical, 3)
                    }
                }
            }
        }.toolCard()
            .alert("Could not save the history.", isPresented: $saveError) { Button("OK") {} }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Battery history.csv"
        if panel.runModal() == .OK, let url = panel.url {
            exporting = true
            Task {
                defer { exporting = false }
                do { try await log.export(to: url) } catch { saveError = true }
            }
        }
    }
}
