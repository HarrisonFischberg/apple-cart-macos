import Charts
import Core
import SwiftUI

/// Battery details, a 24 h graph and the busiest apps. Samples only while `active` (panel open on this view).
public struct BatteryView: View {
    let sampler: BatterySampler
    let active: Bool
    @AppStorage(MenuBarReadout.hardwarePercentKey) private var showHardwarePercent = false
    @State private var widgets = BatteryWidgetSettings.shared
    @State private var didOpenEditing = false
    @State private var barHovered = false
    @State private var energyVisible = false
    let limiter: ChargeLimiter?
    let chargeLimit: ChargeLimitSettings?
    let led: LEDRunner?

    public init(sampler: BatterySampler, active: Bool, limiter: ChargeLimiter? = nil, chargeLimit: ChargeLimitSettings? = nil, led: LEDRunner? = nil) {
        self.sampler = sampler
        self.active = active
        self.limiter = limiter
        self.chargeLimit = chargeLimit
        self.led = led
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if sampler.readingUnavailable {
                    Label(sampler.latest == nil ? "Waiting for battery data. Retrying automatically." : "Last known reading. Retrying automatically.", systemImage: "arrow.clockwise")
                        .font(.callout).foregroundStyle(Palette.secondary).padding(12)
                }
                if let r = sampler.latest {
                    VStack(alignment: .leading, spacing: 8) {
                        if widgets.editing {
                            editList
                        } else {
                            ForEach(widgets.layout.visible) { widget($0, r) }
                            if widgets.layout.visible.isEmpty { Text("All widgets are hidden. Use Edit to show some.").hint() }
                        }
                    }
                    .toolCard()
                } else if active && !sampler.readingUnavailable {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                } else if !active {
                    Text("No battery found on this Mac.").foregroundStyle(Palette.secondary).padding(40)
                }
            }
            .padding(.vertical, 4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 14)
        .task(id: active) {
            if active, widgets.openInEditMode, !didOpenEditing { widgets.editing = true; didOpenEditing = true }
            if active {
                sampler.hold(BatterySampler.viewHolder)
                sampler.setEnergyVisible(energyVisible)
            } else { sampler.release(BatterySampler.viewHolder) }
        }
        .onDisappear { sampler.release(BatterySampler.viewHolder) }
    }

    @ViewBuilder private func widget(_ w: BatteryWidget, _ r: BatteryReading) -> some View {
        switch w {
        case .charge:
            VStack(alignment: .leading, spacing: 2) {
                summary(r); chargeBar(r)
                // The notes explain macOS's own colour; while Apple Cart forces the light they do not apply.
                if led?.forced ?? .system == .system, let note = MagSafeLight.note(light: r.magSafeLight, pluggedIn: r.isPluggedIn, held: limiter?.state.holdingAt != nil, charging: r.isCharging, percent: r.percent) {
                    Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        case .powerFlow: PowerFlowMap(reading: r, active: active && !sampler.readingUnavailable, pausedAt: limiter?.state.chargerCut == true ? limiter?.state.holdingAt : nil, resuming: limiter?.state.resuming == true)
        case .details: details(r)
        case .history: graph
        case .energyApps:
            apps.onScrollVisibilityChange(threshold: 0.05) { visible in
                energyVisible = visible
                sampler.setEnergyVisible(active && visible)
            }
            .onDisappear { energyVisible = false; sampler.setEnergyVisible(false) }
        }
    }

    /// Drag the handle to reorder; the arrows and the accessibility actions do the same without dragging.
    private var editList: some View {
        let order = widgets.layout.order
        return List {
            ForEach(order) { w in
                let i = order.firstIndex(of: w) ?? 0
                HStack(spacing: 10) {
                    Image(systemName: "line.3.horizontal").foregroundStyle(Palette.secondary).frame(width: 24, height: 44).accessibilityHidden(true)
                    Text(w.title)
                    Spacer()
                    Toggle(w.title, isOn: Binding(get: { !widgets.layout.hidden.contains(w) }, set: { on in widgets.update { $0.setVisible(w, on) } }))
                        .labelsHidden().toggleStyle(.switch)
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Move up") { widgets.update { $0.move(w, to: i - 1) } }
                .accessibilityAction(named: "Move down") { widgets.update { $0.move(w, to: i + 1) } }
            }
            .onMove { from, to in
                guard let f = from.first else { return }
                widgets.update { $0.move(order[f], to: f < to ? to - 1 : to) }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .frame(height: CGFloat(order.count) * 52)
    }

    private func summary(_ r: BatteryReading) -> some View {
        let held = limiter?.state.holdText
        return HStack(spacing: 9) {
            Image(systemName: held != nil ? "pause.circle.fill" : r.isCharging ? "bolt.fill" : "battery.75percent")
                .foregroundStyle(held != nil ? Palette.amber : dot(r))
                .frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(held ?? state(r)).font(.system(size: 13, weight: .medium))
                Text(flow(limiter?.state.chargerCut == true ? r.whileHeld() : r))
                    .font(.caption).foregroundStyle(Palette.secondary).monospacedDigit()
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) {
                if widgets.showPercentage {
                    Text(r.shownPercentText).font(.system(size: 22, weight: .medium, design: .rounded)).monospacedDigit()
                }
                if showHardwarePercent {
                    Text("Battery reports \(MenuBarReadout.hardwarePercentText(r))")
                        .font(.caption).foregroundStyle(Palette.secondary).monospacedDigit()
                }
            }
        }
    }

    /// Status dot: green on the charger, red when low on battery, grey otherwise.
    private func dot(_ r: BatteryReading) -> Color {
        if r.isPluggedIn { return Palette.green }
        return r.percent <= 20 ? .red : Palette.secondary
    }

    /// Full-width charge bar: at rest one clean fill for the battery percent. With charge control it is also the limit control:
    /// hovering fades in the limit marker (dragged to set the limit) and the sailing threshold; dragging shows the value in a tooltip.
    private func chargeBar(_ r: BatteryReading) -> some View {
        let g = MenuBarReadout.glyph(for: r)
        let low = !r.isPluggedIn && r.percent <= 20
        let tint = low ? Color.red : Palette.flow
        return ZStack(alignment: .leading) {
            Capsule().fill(Palette.track).overlay(Capsule().strokeBorder(.primary.opacity(0.06)))
            GeometryReader { geo in
                Capsule().fill(LinearGradient(colors: [tint, low ? tint : Palette.flowLight], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(geo.size.height, geo.size.width * g.level))
                    .opacity(g.level > 0 ? 1 : 0)
            }
        }
        .frame(height: 22)
        .accessibilityElement()
        .accessibilityLabel("Charge \(Int(r.shownPercent.rounded())) percent")
        .overlay { if let chargeLimit, !chargeLimit.monitorOnly { LimitHandle(settings: chargeLimit, hovering: barHovered, changed: { Task { await limiter?.reevaluate() } }) } }
        // Same total height as before (11 + 22 + 11); the 44 pt handle target fits inside, so hovering anywhere on it counts.
        .padding(.vertical, chargeLimit == nil ? 0 : 11)
        .contentShape(Rectangle())
        .onHover { inside in withAnimation(.easeInOut(duration: 0.2)) { barHovered = inside } }
    }

    private func details(_ r: BatteryReading) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            row("Temperature", "thermometer.medium", Palette.amber, r.temperatureC.map { SystemText.temperature($0) } ?? "Not reported on this Mac")
            Divider()
            row("True charge", "battery.100percent", Palette.flow, r.measuredPercent.map { String(format: "%.1f%%", $0) })
            row("Capacity vs new", "heart.fill", Palette.drain, r.capacityVsDesign.map { String(format: "%.0f%%", $0 * 100) })
            Divider()
            row("Cycles", "arrow.triangle.2.circlepath", Palette.accent, r.cycleCount.map(String.init))
            if r.magSafeLight != .notAvailable { magSafeRow(r) }
            Divider()
            row("Charger", "powerplug.fill", Palette.accent, r.isPluggedIn ? r.adapterWatts.map { "\($0) W" } ?? "Connected" : "Not connected")
            row("Time left", "clock", Palette.secondary, r.minutesRemaining.map { "\($0 / 60) h \($0 % 60) min" })
        }
    }

    private var graph: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Last 24 hours")
            if sampler.history.samples.count < 2 {
                Text("History fills in while Apple Cart samples the battery.").hint()
            } else {
                Chart(sampler.history.samples, id: \.date) {
                    LineMark(x: .value("Time", $0.date), y: .value("Percent", $0.percent), series: .value("Segment", $0.segment))
                        .foregroundStyle(Palette.accent)
                }
                .chartYScale(domain: 0...100)
                .chartXAxis {
                    AxisMarks(values: .stride(by: axis.component, count: axis.count)) {
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.hour().minute())
                    }
                }
                .frame(height: 100)
                .accessibilityLabel("Battery percent over the last 24 hours")
            }
        }
    }

    /// Tick spacing that fits the data so far: minutes while there is under an hour, then whole hours.
    private var axis: (component: Calendar.Component, count: Int) {
        let s = sampler.history.samples
        let span = (s.last?.date.timeIntervalSince(s.first?.date ?? .now) ?? 0)
        switch span {
        case ..<(15 * 60): return (.minute, 5)
        case ..<3600: return (.minute, 15)
        case ..<(6 * 3600): return (.hour, 1)
        case ..<(12 * 3600): return (.hour, 3)
        default: return (.hour, 6)
        }
    }

    private var apps: some View { EnergyAppsSection(users: sampler.energyUsers) }

    private func state(_ r: BatteryReading) -> String {
        // Only the runner's confirmed hold says "Paused"; while it holds macOS reports battery power.
        if let h = limiter?.state.holdText { return h }
        if limiter?.state.resuming == true, !r.isCharging { return "Waiting to charge" }
        if !sampler.readingUnavailable, let limiter,
           let status = PowerFlows.limitStatus(r, state: limiter.state, at: .now) { return status }
        return r.stateText
    }

    private func flow(_ r: BatteryReading) -> String {
        abs(r.batteryWatts) < 0.05 ? "Battery idle" : String(format: "%@%.1f W %@", r.batteryWatts > 0 ? "+" : "−", abs(r.batteryWatts), r.batteryWatts > 0 ? "into battery" : "from battery")
    }

    /// What the MagSafe light shows, read from the SMC (macOS sets it unless "Indicate charge limit" forces it).
    private func magSafeRow(_ r: BatteryReading) -> some View {
        let text = r.magSafeLight.text(pluggedIn: r.isPluggedIn)
        let color: Color? = !r.isPluggedIn ? nil : r.magSafeLight == .green ? Palette.green : r.magSafeLight == .orange ? .orange : nil
        return HStack {
            metricLabel("MagSafe light", "lightbulb", Palette.amber)
            Spacer()
            if let color { Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true) }
            Text(text).fontWeight(.medium)
        }
        .font(.callout).frame(minHeight: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("MagSafe light")
        .accessibilityValue(text)
    }

    private func metricLabel(_ title: String, _ symbol: String, _ tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 18).accessibilityHidden(true)
            Text(title).foregroundStyle(Palette.secondary)
        }
    }

    private func row(_ title: String, _ symbol: String, _ tint: Color, _ value: String?) -> some View {
        HStack {
            metricLabel(title, symbol, tint)
            Spacer()
            Text(value ?? "—").fontWeight(.medium).monospacedDigit().multilineTextAlignment(.trailing)
        }
        .font(.callout).frame(minHeight: 24)
        .accessibilityElement(children: .combine)
    }
}

/// Limit marker and sailing threshold over the charge bar. Hidden at rest; they fade in while the pointer is over the bar
/// or a drag runs. The 44 pt drag target and the accessibility control are always there, visible or not.
/// Snaps to 5% steps, from 0 to 100, and shows the value in a floating tooltip while dragging.
private struct LimitHandle: View {
    let settings: ChargeLimitSettings
    let hovering: Bool
    let changed: () -> Void
    @State private var dragging = false

    var body: some View {
        let shown = hovering || dragging
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let x = { (p: Int) in w * CGFloat(p) / 100 }
            if settings.limit < 100, settings.effectiveSailing {
                // The sailing threshold: a dashed line inside the bar at the lower edge of the sailing range.
                Path { p in p.move(to: CGPoint(x: x(settings.sailFloor), y: 4)); p.addLine(to: CGPoint(x: x(settings.sailFloor), y: h - 4)) }
                    .stroke(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                    .opacity(shown ? 1 : 0)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            let markerX = min(max(x(settings.limit), 2), w - 2)
            Capsule().fill(Color.primary).frame(width: 2.5, height: h + 6)
                .opacity(shown ? 1 : 0)
                .frame(width: 44, height: 44).contentShape(Rectangle()) // 44 pt target, live even while the marker is hidden
                .position(x: markerX, y: h / 2)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("chargeBar"))
                    .onChanged { v in
                        if !dragging { withAnimation(.easeOut(duration: 0.15)) { dragging = true } }
                        let p = settings.clamped(Int((v.location.x / max(w, 1) * 100).rounded()))
                        if p != settings.limit { settings.setLimit(p) }
                    }
                    .onEnded { _ in withAnimation(.easeInOut(duration: 0.2)) { dragging = false }; changed() })
                .help("Drag to set the charge limit")
                .accessibilityElement()
                .accessibilityLabel("Charge limit")
                .accessibilityValue("\(settings.limit) percent")
                .accessibilityAdjustableAction { dir in
                    switch dir {
                    case .increment: settings.setLimit(settings.limit + ChargeLimitSettings.step)
                    case .decrement: settings.setLimit(settings.limit - ChargeLimitSettings.step)
                    @unknown default: return
                    }
                    changed()
                }
            Text("\(settings.limit)%").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(Palette.raisedTop, in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.14)))
                .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
                .fixedSize()
                .position(x: min(max(x(settings.limit), 24), w - 24), y: -20)
                .opacity(dragging ? 1 : 0)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .coordinateSpace(.named("chargeBar"))
    }
}
