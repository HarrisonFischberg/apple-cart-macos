import Core
import SwiftUI

/// Entry point for the power flow widget: the Flux diagram, the tapped node's details and charge control notes.
struct PowerFlowMap: View {
    let reading: BatteryReading?
    var active = true
    /// The charge limit is deliberately holding the charger off (the percent), so a low charger reading is not a weak charger.
    var pausedAt: Int?
    /// The charger was just given back and macOS has not started charging yet.
    var resuming = false
    @State private var selected: FlowNodeID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// While the charger is held off the Mac runs wholly from the battery, even when one telemetry sample says otherwise.
    private var shown: BatteryReading? { pausedAt == nil ? reading : reading?.whileHeld() }

    var body: some View {
        let streams = PowerFlows.streams(shown)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                SectionLabel("Power flow")
                Spacer()
                // Live only while the panel samples this view; a closed or stale map does not claim it.
                if active, reading != nil {
                    HStack(spacing: 5) {
                        Circle().fill(Palette.green).frame(width: 6, height: 6)
                        Text("Live").font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(Palette.secondary)
                    .accessibilityElement(children: .ignore).accessibilityLabel("Live")
                }
            }
            FluxView(reading: shown, pausedAt: pausedAt, active: active, selected: selected, select: select)
            if let selected, let reading {
                detail(explanation(selected, reading: shown ?? reading, streams: streams))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if active, PowerFlows.drawingWhilePluggedIn(shown), pausedAt != nil || resuming {
                Label(pausedAt.map { "Charging is paused at \($0)%. The Mac is running on the battery." }
                      ?? "The charger is back. Waiting for macOS to start charging.",
                      systemImage: pausedAt == nil ? "bolt.horizontal.circle.fill" : "pause.circle.fill")
                    .font(.callout).foregroundStyle(Palette.secondary)
                    .accessibilityElement(children: .combine)
            }
        }
        .onChange(of: reading?.usbPoweredPorts) { if case .stream = selected { selected = nil } }
    }

    private func explanation(_ id: FlowNodeID, reading: BatteryReading, streams: [PowerStream]) -> FlowExplanation {
        if case .stream(let key) = id, key.hasPrefix("USB.") {
            let outputs = FlowOutput.branches(reading)
            if outputs.count > 1, let i = Int(key.dropFirst(4)), outputs.indices.contains(i) {
                return FlowExplanation(title: outputs[i].title, value: PowerFlow.watts(outputs[i].watts),
                    text: "Included in the Mac’s total. USB outputs are listed in the order reported by macOS.", facts: [])
            }
            return FlowExplain.make(.stream("USB"), reading: reading, pausedAt: pausedAt, streams: streams)
        }
        return FlowExplain.make(id, reading: reading, pausedAt: pausedAt, streams: streams)
    }

    private func select(_ id: FlowNodeID) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.25)) { selected = selected == id ? nil : id }
    }

    /// What the tapped tile is, in plain words. Tap the tile again or the close button to fold it away.
    private func detail(_ e: FlowExplanation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(e.title).font(.system(size: 14, weight: .semibold))
                Text(e.value).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(Palette.secondary)
                Spacer()
                Button { select(selected ?? .mac) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.secondary).frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Close details")
            }
            if !e.text.isEmpty { Text(e.text).font(.callout).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true) }
            ForEach(e.facts, id: \.self) { Text($0).font(.callout).monospacedDigit() }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.12)))
        .accessibilityElement(children: .combine)
    }
}
