import AppKit
import Core
import SwiftUI

/// Top row of the panel while Battery is on: Limit on the left, Top Up and protection on the right.
struct ChargeHeader: View {
    let settings: ChargeLimitSettings
    let limiter: ChargeLimiter?
    @State private var showLimit = false
    @State private var showProtection = false

    var body: some View {
        let state = limiter?.state ?? ChargeLimitState()
        VStack(spacing: 0) {
            if settings.monitorOnly {
                HStack { Text("Monitor only"); Spacer(); protectionButton }
                    .padding(.horizontal,16).frame(height:40)
            } else { row }
            if state.chargingNotResumed || (settings.topUpActive && !state.native && state.helperStatus != .ready) {
                Label(state.reasonText, systemImage: state.chargingNotResumed ? "exclamationmark.triangle.fill" : "info.circle")
                    .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 16).padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .leading)
            } else if state.chargingAboveTarget {
                TimelineView(.periodic(from: .now, by: 5)) { context in
                    if let note = state.excessChargingNote(settings: settings, at: context.date) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(note)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Review") { showProtection = true }
                                .buttonStyle(.link)
                                .accessibilityLabel("Review battery protection")
                        }
                        .font(.system(size: 12))
                        .padding(.horizontal, 16).padding(.bottom, 6)
                    }
                }
            }
            if state.holdRunsOnBattery {
                DimmingTip().padding(.horizontal, 16).padding(.bottom, 6)
            }
        }
    }

    @ViewBuilder private var protectionButton: some View {
        if let limiter {
            let warning = limiter.state.issue(settings:settings,reading:limiter.latestEvidence,at:.now)
            Button { showProtection = true } label: {
                Image(systemName:warning == nil ? "shield.lefthalf.filled" : "exclamationmark.shield.fill")
                    .foregroundStyle(warning == nil ? Palette.accent : Palette.amberText)
                    .frame(width: 34, height: 34).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Battery protection")
                .help(warning ?? "Battery protection and history")
                .popover(isPresented:$showProtection) {
                    ScrollView { ProtectionDashboard(settings:settings,limiter:limiter,fan:limiter.fans,led:limiter.light).padding(14) }
                        .frame(width:390,height:490).background(Palette.ground)
                }
        }
    }

    private var row: some View {
        HStack(spacing: 8) {
            pill("Limit \(settings.limit)%", symbol: "chevron.down", isLimit: true) { showLimit = true }
                .accessibilityLabel("Charge limit")
                .accessibilityValue("\(settings.limit) percent")
                .accessibilityHint("Choose the highest charge level")
                .popover(isPresented: $showLimit, arrowEdge: .bottom) {
                    LimitPopover(settings: settings, limiter: limiter)
                }
            Spacer(minLength: 0)
            protectionButton
            pill(settings.topUpActive ? ((limiter?.state.helperStatus == .ready || limiter?.state.observed?.confirms(100) == true) ? "Topping up" : "Top Up pending") : "Top Up", symbol: settings.topUpActive ? "bolt.fill" : "plus.circle", selected: settings.topUpActive) {
                settings.setTopUp(!settings.topUpActive)
                Task { await limiter?.reevaluate() }
            }
            .disabled(settings.limit >= 100 && !settings.topUpActive)
            .accessibilityLabel("Top Up to 100 percent")
            .accessibilityValue(settings.topUpActive ? ((limiter?.state.helperStatus == .ready || limiter?.state.observed?.confirms(100) == true) ? "On" : "Pending helper") : "Off")
            .accessibilityAddTraits(.isToggle)
            .help(settings.limit >= 100 ? "The limit is already 100%" : "Charge to 100% this time, then go back to the limit")

        }
        .padding(.horizontal, 16)
        .frame(height: 36)
    }

    private func pill(_ title: String, symbol: String, isLimit: Bool = false, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).monospacedDigit().lineLimit(1)
                Image(systemName: symbol).font(.system(size: isLimit ? 10 : 14, weight: .medium))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isLimit ? Color.primary : Palette.accent)
            .padding(.horizontal, 10).frame(height: 26)
            .background(selected ? Palette.wash : Palette.tile, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Palette.accent : .primary.opacity(0.1)))
            .frame(minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFade())
    }
}

private struct PressFade: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(!enabled ? 0.45 : configuration.isPressed ? 0.6 : 1)
    }
}

/// Chips for the upper charge limit, Sailing mode, plus one honest caption from the runner's confirmed state.
struct LimitPopover: View {
    let settings: ChargeLimitSettings
    let limiter: ChargeLimiter?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Stop charging at").font(.system(size: 13, weight: .semibold))
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(ChargeLimitSettings.choices, id: \.self) { p in
                    Button("\(p)%") { settings.setLimit(p); Task { await limiter?.reevaluate() } }
                        .buttonStyle(ChipStyle(selected: settings.limit == p))
                        .accessibilityLabel("\(p) percent")
                        .accessibilityAddTraits(settings.limit == p ? .isSelected : [])
                }
            }
            let state = limiter?.state ?? ChargeLimitState()
            Toggle("Automatic discharge", isOn: Binding(get: { settings.autoDischarge }, set: { settings.setAutoDischarge($0); Task { await limiter?.reevaluate() } }))
                .toggleStyle(.switch).font(.system(size: 13))
            Toggle("Sailing mode", isOn: Binding(get: { settings.sailing }, set: { settings.setSailing($0); Task { await limiter?.reevaluate() } }))
                .toggleStyle(.switch).font(.system(size: 13))
                .help(limiter?.sailingManagementNote ?? "After reaching the limit, let the battery drop by the difference before charging again")
            if settings.sailing {
                Stepper(value: Binding(get: { settings.sailingDifference }, set: { settings.setSailingDifference($0); Task { await limiter?.reevaluate() } }),
                        in: ChargeLimitSettings.sailingRange) {
                    Text("Difference \(settings.sailingDifference)%").font(.system(size: 13)).monospacedDigit()
                }
                .accessibilityValue("\(settings.sailingDifference) percent")
                Text(settings.topUpActive ? "Off while Top Up runs." : limiter?.sailingManagementNote ?? "Will sail to \(limiter?.shownSailFloor ?? settings.sailFloor)%").hint()
            }
            // Reference behavior: the Discharge button is hidden while Automatic Discharge is on.
            if !settings.autoDischarge, state.helperStatus == .ready, settings.dischargeActive || (state.level ?? 0) > settings.effectiveLimit {
                Button(settings.dischargeActive ? "Stop discharging" : "Discharge to \(settings.limit)%") {
                    settings.setDischarge(!settings.dischargeActive)
                    Task { await limiter?.reevaluate() }
                }
                .buttonStyle(ChipStyle(selected: settings.dischargeActive))
            }
            Text(state.reasonText)
                .font(.callout).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            if state.native, state.holdingAt != nil, settings.limit < 100 {
                Text("Held by macOS's own charge limit, so your Mac stays on the charger.").hint().fixedSize(horizontal: false, vertical: true)
            }
            if settings.topUpActive && !state.native && state.helperStatus != .ready {
                Text("Top Up is on. It takes effect once the helper is ready.").hint().fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14).frame(width: 240)
    }
}

/// While a hold cuts the charger (limits below 80%, or a Mac without macOS's own limit) macOS runs on the battery and may dim
/// the screen. Apple Cart cannot stop that from here; this points at the one System Settings switch that does.
struct DimmingTip: View {
    /// System Settings > Battery.
    static let batterySettings = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(ChargeLimitState.dimmingTip, systemImage: "sun.min")
                .font(.system(size: 12)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            if let url = Self.batterySettings {
                Button("Open Battery Settings") { NSWorkspace.shared.open(url) }
                    .buttonStyle(.link).font(.system(size: 12))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
