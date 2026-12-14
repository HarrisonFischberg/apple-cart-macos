import AppKit
import Core
import SwiftUI

/// The tools' own models that the Settings window needs for options.
public struct SettingsTools {
    public var clipboard: ClipboardHistory
    public var quickToggles: QuickToggles
    public var chargeLimit: ChargeLimitSettings?
    public var chargeLimiter: ChargeLimiter?
    public var chargeHelper: ChargeHelperActions?
    public var battery: BatterySampler?
    public var fanRunner: FanRunner?
    public var ledRunner: LEDRunner?
    public init(clipboard: ClipboardHistory, quickToggles: QuickToggles,
                chargeLimit: ChargeLimitSettings? = nil, chargeLimiter: ChargeLimiter? = nil, fanRunner: FanRunner? = nil,
                ledRunner: LEDRunner? = nil, chargeHelper: ChargeHelperActions? = nil, battery: BatterySampler? = nil) {
        self.clipboard = clipboard; self.quickToggles = quickToggles
        self.chargeLimit = chargeLimit; self.chargeLimiter = chargeLimiter; self.chargeHelper = chargeHelper; self.battery = battery
        self.fanRunner = fanRunner; self.ledRunner = ledRunner
    }
}

/// Install, repair and remove the root charging helper (SMAppService lives in the app). Each returns an error message or nil.
public struct ChargeHelperActions {
    public var install: @MainActor () async -> String?
    public var repair: @MainActor () async -> String?
    public var remove: @MainActor () async -> String?
    public var openLoginItems: @MainActor () -> Void
    public init(install: @escaping @MainActor () async -> String?, repair: @escaping @MainActor () async -> String?,
                remove: @escaping @MainActor () async -> String?, openLoginItems: @escaping @MainActor () -> Void) {
        self.install = install; self.repair = repair; self.remove = remove; self.openLoginItems = openLoginItems
    }
}

/// One tool's page: big switch on top, then only that tool's options (dimmed while it is off).
struct ToolSettingsPage: View {
    let id: FeatureID
    let registry: FeatureRegistry
    let permissions: PermissionsModel
    let tools: SettingsTools
    let open: (URL) -> Void

    var body: some View {
        let available = registry.isAvailable(id)
        let on = registry.isEnabled(id)
        VStack(alignment: .leading, spacing: 12) {
            header(available: available)
            if id == .battery, let s = tools.chargeLimit, let limiter = tools.chargeLimiter {
                ProtectionDashboard(settings:s, limiter:limiter, fan:tools.fanRunner, led:tools.ledRunner)
            }
            VStack(alignment: .leading, spacing: 12) {
                options
                if let s = id.shortcut {
                    SettingsCard("Shortcut") { SettingsRow(s.label) { Text(s.keys).font(.system(.body, design: .rounded)).foregroundStyle(Palette.secondary) } }
                }
                permissionCard
            }
            .disabled(!on).opacity(on ? 1 : 0.8)
            if available && !on { Text("Enable this tool to edit settings.").hint() }
            // Outside the dimmed group: removing the helper must work with the tool off too.
            if id == .battery, let limiter = tools.chargeLimiter, let actions = tools.chargeHelper {
                ChargeHelperCard(status: limiter.state.helperStatus, refresh: { await limiter.refreshHelperStatus() }, actions: actions)
            }
            if id == .fanSafeMode, let runner = tools.fanRunner, let actions = tools.chargeHelper {
                ChargeHelperCard(status: runner.state.helperStatus, refresh: { await runner.refreshHelperStatus() }, actions: actions, fans: true)
            }
        }
        .task { await permissions.refresh() }
    }

    private func header(available: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: id.symbol).font(.system(size: 16)).foregroundStyle(Palette.accent)
                .frame(width: 34, height: 34).background(Palette.wash, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(id.title).font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(available ? id.blurb : "Unavailable").hint()
            }
            Spacer(minLength: 8)
            Toggle(id.title, isOn: Binding(get: { registry.isEnabled(id) }, set: { registry.setEnabled($0, for: id) }))
                .toggleStyle(.switch).controlSize(.regular).labelsHidden().tint(Palette.accent)
                .disabled(!available)
                .accessibilityHint(id.blurb)
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder private var options: some View {
        switch id {
        case .battery:
            if let s = tools.chargeLimit {
                ChargeControlOptions(settings: s, limiter: tools.chargeLimiter, battery: tools.battery, led: tools.ledRunner).disabled(s.monitorOnly)
            } else {
                Text("Set the charge limit in the panel.").hint()
            }
            BatteryEnergySettings()
        case .keepAwake: note("Choose a duration and stop conditions in the panel.")
        case .clipboard: ClipboardOptions(history: tools.clipboard)
        case .cleaningMode: CleaningOptions()
        case .mouseMover: MouseMoverOptionsCard()
        case .volumeGuard: VolumeOptions()
        case .quickToggles: QuickToggleOptions(toggles: tools.quickToggles)
        case .system, .copyText: EmptyView()
        case .fanSafeMode:
            if let runner = tools.fanRunner { FanOptions(settings: runner.settings) } else { note("Fan speed is set from the panel.") }
        case .notifications: note("Unavailable.")
        }
    }

    private func note(_ text: String) -> some View { Text(text).hint() }

    @ViewBuilder private var permissionCard: some View {
        let needed = Permission.allCases.filter { $0.usedBy.contains(id) }
        if !needed.isEmpty {
            SettingsCard("Permissions") {
                ForEach(needed, id: \.self) { p in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(p.title)
                            status(permissions.status(p), checked: permissions.statuses[p] != nil).font(.callout)
                        }
                        Spacer()
                        Button("Open Settings") { open(p.settingsURL) }
                            .buttonStyle(.plain).foregroundStyle(Palette.accent)
                            .accessibilityLabel("Open \(p.title) settings").frame(minHeight: 32)
                    }
                }
            }
        }
    }

    @ViewBuilder private func status(_ s: PermissionStatus, checked: Bool) -> some View {
        switch s {
        case .granted: Label("Granted", systemImage: "checkmark.circle.fill").symbolRenderingMode(.multicolor)
        case .notGranted: Label("Not granted", systemImage: "circle").foregroundStyle(Palette.secondary)
        case .unknown: Text(checked ? "Status unavailable" : "Checking…").foregroundStyle(Palette.secondary)
        }
    }
}

/// Charge Control: typed limit, below-80 rule, Automatic Discharge, Sailing Mode, Heat Protection, the MagSafe light and
/// Indicate charge limit.
struct ChargeControlOptions: View {
    let settings: ChargeLimitSettings
    let limiter: ChargeLimiter?
    let battery: BatterySampler?
    var led: LEDRunner?

    var body: some View {
        SettingsCard("Charge control") {
            SettingsRow("Charge limit", detail: "0–100% in 5% steps. On supported Macs, macOS can hold limits of 80% or more on adapter power.") {
                HStack(spacing: 4) {
                    TextField("Charge limit", value: Binding(get: { settings.limit }, set: { settings.setLimit($0); changed() }), format: .number)
                        .multilineTextAlignment(.trailing).frame(width: 56).textFieldStyle(.roundedBorder)
                        .accessibilityValue("\(settings.limit) percent")
                    Text("%").foregroundStyle(Palette.secondary)
                }
            }
            SettingsRow("Automatic discharge", detail: "Run on battery down to the limit while plugged in. Holds below 80% also use battery power.") {
                Toggle("Automatic discharge", isOn: Binding(get: { settings.autoDischarge }, set: { settings.setAutoDischarge($0); changed() }))
                    .toggleStyle(.switch).labelsHidden()
            }
            SettingsRow("Sailing mode", detail: "Let the battery drop below the limit before recharging.") {
                Toggle("Sailing mode", isOn: Binding(get: { settings.sailing }, set: { settings.setSailing($0); changed() }))
                    .toggleStyle(.switch).labelsHidden()
            }
            if settings.sailing {
                SettingsRow("Charge drop", detail: settings.topUpActive ? "Paused during Top Up." : limiter?.sailingManagementNote ?? "Resume charging at \(limiter?.shownSailFloor ?? settings.sailFloor)%") {
                    Stepper("\(settings.sailingDifference)%", value: Binding(get: { settings.sailingDifference }, set: { settings.setSailingDifference($0); changed() }),
                            in: ChargeLimitSettings.sailingRange).fixedSize()
                }
            }
            if limiter != nil, settings.limit < 100, limiter?.usesMacOSLimit != true {
                DimmingTip()
            }
            heat
            if let r = battery?.latest, r.magSafeLight != .notAvailable {
                SettingsRow("MagSafe light", detail: settings.indicateChargeLimit
                            ? "macOS controls the light between pauses."
                            : "macOS controls the light.") {
                    Text(r.magSafeLight.text(pluggedIn: r.isPluggedIn)).foregroundStyle(Palette.secondary)
                        .accessibilityLabel("MagSafe light")
                }
                SettingsRow("Indicate charge limit", detail: led?.helperStatus == .outdated
                            ? "Choose Repair under Charging helper."
                            : "Green at the limit, orange during a heat pause. Requires the charging helper.") {
                    Toggle("Indicate charge limit", isOn: Binding(get: { settings.indicateChargeLimit },
                                                                  set: { settings.setIndicateChargeLimit($0); Task { await led?.evaluate() } }))
                        .toggleStyle(.switch).labelsHidden()
                }
            }
        }
        .task {
            battery?.hold("chargeSettings") // for the current temperature
        }
        .onDisappear { battery?.release("chargeSettings") }
    }

    @ViewBuilder private var heat: some View {
        if let t = battery?.latest?.temperatureC {
            SettingsRow("Heat protection", detail: "Pause charging for at least 5 minutes if the battery gets too warm. Currently \(Self.temp(t)).") {
                Toggle("Heat protection", isOn: Binding(get: { settings.heatProtection }, set: { settings.setHeatProtection($0); changed() }))
                    .toggleStyle(.switch).labelsHidden()
            }
            if settings.heatProtection {
                SettingsRow("Max temperature") {
                    Stepper(Self.temp(settings.heatMaxC), value: Binding(get: { settings.heatMaxC }, set: { settings.setHeatMaxC($0); changed() }),
                            in: ChargeLimitSettings.heatRangeC, step: 1).fixedSize()
                }
            }
        } else {
            SettingsRow("Heat protection", detail: "Unavailable without a battery temperature reading.") {
                Toggle("Heat protection", isOn: Binding(get: { settings.heatProtection }, set: { settings.setHeatProtection($0); changed() })).toggleStyle(.switch).labelsHidden().disabled(!settings.heatProtection)
            }
        }
    }

    /// Stored in Celsius, shown in the user's unit.
    static func temp(_ c: Double) -> String {
        Measurement(value: c, unit: UnitTemperature.celsius).formatted(.measurement(width: .abbreviated, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    private func changed() { Task { await limiter?.reevaluate() } }
}

/// Install, repair and remove the root helper. It is shared: the Battery page shows it for the charge limit, the Fan
/// speed page for the fans (a version 2 helper still charges but is out of date for fans).
struct ChargeHelperCard: View {
    let status: ChargeHelperStatus
    let refresh: @MainActor () async -> Void
    let actions: ChargeHelperActions
    var fans = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        SettingsCard(fans ? "Helper" : "Charging helper") {
            SettingsRow("Status", detail: detail(status)) {
                HStack(spacing: 10) {
                    if status == .notInstalled {
                        button("Install", actions.install)
                    } else {
                        if status == .needsApproval { Button("Open Login Items") { actions.openLoginItems() }.buttonStyle(ChipStyle()).frame(width: 150) }
                        if status == .outdated || status == .unreachable { button("Repair", actions.repair) }
                        button("Remove", actions.remove)
                    }
                }
                .disabled(working)
            }
        }
        if let error { Text(error).hint() }
        Text("This local helper controls charging, MagSafe and fans without network access. Control returns to macOS if Apple Cart stops or you remove the helper.").hint()
            .task { await refresh() }
    }

    private func detail(_ s: ChargeHelperStatus) -> String {
        switch s {
        case .notInstalled: fans ? "Required for manual fan control." : "Install to pause charging or control MagSafe."
        case .needsApproval: "Approve Apple Cart in Login Items."
        case .ready: "Ready"
        case .outdated: "Outdated. Repair installs the bundled version."
        case .unreachable: "Not responding. Try Repair. Requires a build signed by the Apple Cart team."
        case .unsupported: fans ? "Fan control is not supported on this Mac." : "This Mac doesn’t support helper-based charge control."
        }
    }

    private func button(_ title: String, _ action: @escaping @MainActor () async -> String?) -> some View {
        Button(title) {
            working = true
            Task {
                error = await action()
                await refresh()
                working = false
            }
        }
        .buttonStyle(ChipStyle()).frame(width: 110)
    }
}

/// Fan speed: Resume and the safety rules. The mode and speed are set in the panel.
private struct FanOptions: View {
    let settings: FanSettings

    var body: some View {
        SettingsCard {
            SettingsRow("Mode", detail: "Choose System or Manual in the panel.") { Text(settings.active.title).foregroundStyle(Palette.secondary) }
            SettingsRow("Resume after restart or sleep", detail: "When off, macOS keeps control until you reapply a speed.") {
                Toggle("Resume after restart or sleep", isOn: Binding(get: { settings.resume }, set: { settings.setResume($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
        }
        Text("macOS takes over if the Mac overheats or a fan stops responding.").hint()
        DisclosureGroup("Fan safety limits") {
            VStack(alignment: .leading, spacing: 6) {
                Text("macOS takes over on quit, sleep, missing temperature readings or errors, including a fan missing its target for 15 seconds.")
                Text("At 90 °C on any chip sensor or under thermal pressure, macOS takes over for at least 2 minutes and until the chip cools below 80 °C.")
                Text("Manual speeds can’t go below the fan’s minimum running speed.")
            }.font(.callout).foregroundStyle(Palette.secondary)
        }
    }
}

private struct BatteryEnergySettings: View {
    @AppStorage(MenuBarReadout.hardwarePercentKey) private var hardware = false
    @AppStorage(EnergyThreshold.storageKey) private var threshold = EnergyThreshold.medium.rawValue
    @AppStorage(EnergyThreshold.backgroundKey) private var background = false

    var body: some View {
        SettingsCard("Percentage") {
            SettingsRow("Show hardware percentage", detail: "Appears beside the macOS percentage in the panel and menu bar.") {
                Toggle("Show hardware percentage", isOn: $hardware).toggleStyle(.switch).labelsHidden()
            }
        }
        SettingsCard("Energy use") {
            SettingsRow("Minimum CPU usage", detail: "Percentage of one CPU core.") {
                Picker("Minimum CPU usage", selection: $threshold) {
                    ForEach(EnergyThreshold.allCases, id: \.rawValue) { Text("\($0.title) · \(Int($0.cpuPercent))%").tag($0.rawValue) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            SettingsRow("Include background processes", detail: "Includes helpers and system processes.") {
                Toggle("Include background processes", isOn: $background).toggleStyle(.switch).labelsHidden()
            }
        }
    }
}

private struct ClipboardOptions: View {
    let history: ClipboardHistory

    var body: some View {
        SettingsCard("History") {
            SettingsRow("Keep items for", detail: "Pinned items stay.") {
                Stepper("\(history.retentionDays) day\(history.retentionDays == 1 ? "" : "s")",
                        value: Binding(get: { history.retentionDays }, set: { history.setRetention($0) }), in: 1...90).fixedSize()
            }
            SettingsRow("Remove tracking from copied links") {
                Toggle("Remove tracking from copied links", isOn: Binding(get: { history.cleanLinks }, set: { history.setCleanLinks($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
            SettingsRow("Clear clipboard after 1 minute or on lock") {
                Toggle("Clear clipboard after 1 minute or on lock", isOn: Binding(get: { history.autoClear }, set: { history.setAutoClear($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
        }
        Text("Items marked sensitive by the source app are never saved.").hint()
        SettingsCard("Excluded apps") {
            ForEach(history.excluded.sorted(), id: \.self) { id in
                SettingsRow(id) { Button("Allow again") { history.allowAgain(id) } }
            }
            SettingsRow("Exclude an app", detail: "Uses the active app when you copy.") { Button("Choose…") { pickApp() } }
        }
        SettingsCard("Saved items") {
            SettingsRow("Clear history", detail: "Keeps pinned items.") {
                Button("Clear", role: .destructive) { history.clearAll() }
            }
            if !history.lastDeleted.isEmpty {
                SettingsRow("Removed \(history.lastDeleted.count).") { Button("Undo") { history.undoDelete() } }
            }
        }
    }

    private func pickApp() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications"); p.allowedContentTypes = [.application]
        NSApp.activate()
        if p.runModal() == .OK, let u = p.url, let id = Bundle(url: u)?.bundleIdentifier { history.neverStore(from: id) }
    }
}

private struct CleaningOptions: View {
    @AppStorage("cleaning.seconds") private var seconds = 120

    var body: some View {
        SettingsCard {
            SettingsRow("Duration") {
                Picker("Duration", selection: $seconds) {
                    ForEach([60, 120, 180, 300], id: \.self) { Text("\($0 / 60) min").tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            }
        }
        Text("Hold Esc for 3 seconds to exit early.").hint()
    }
}

private struct VolumeOptions: View {
    @AppStorage("volumeGuard.max") private var maxPercent = 70

    var body: some View {
        SettingsCard {
            SettingsRow("Highest volume", detail: "Only lowers volume when the audio output changes.") {
                HStack {
                    Slider(value: Binding(get: { Double(maxPercent) }, set: { maxPercent = Int($0.rounded()) }), in: 10...100, step: 5)
                        .frame(width: 160).accessibilityLabel("Highest volume")
                    Text("\(maxPercent)%").monospacedDigit().foregroundStyle(Palette.secondary).frame(width: 44, alignment: .trailing)
                }
            }
        }
    }
}

private struct QuickToggleOptions: View {
    let toggles: QuickToggles

    var body: some View {
        SettingsCard {
            ForEach(QuickToggle.allCases, id: \.self) { t in
                SettingsRow(t.title) {
                    Toggle(t.title, isOn: Binding(get: { toggles.states[t] ?? false }, set: { toggles.set(t, on: $0) }))
                        .toggleStyle(.switch).labelsHidden()
                }
            }
        }
        Text("Changes briefly restart Finder or the Dock.").hint()
            .onAppear { toggles.refresh() }
    }
}
