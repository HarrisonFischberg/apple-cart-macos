import Charts
import Core
import SwiftUI

struct BatteryHistoryChart: View {
    let samples: [ProtectionLog.Point]
    let events: [ProtectionLog.Event]
    let temperature: Bool
    @State private var hover: Date?
    @State private var pinned: Date?

    var body: some View {
        if let latest = samples.last {
            let index = ProtectionLog.nearestIndex(to: hover ?? pinned ?? latest.date, in: samples) ?? 0
            let sample = samples[index]
            VStack(alignment: .leading, spacing: 8) {
                plot(selected: sample.date)
                HStack {
                    Text(sample.date.formatted(date: .abbreviated, time: .shortened))
                        .fontWeight(.medium).monospacedDigit()
                    Spacer()
                    Button("Previous reading", systemImage: "chevron.left") { move(from: index, by: -1) }
                        .disabled(index == 0)
                    Button("Next reading", systemImage: "chevron.right") { move(from: index, by: 1) }
                        .disabled(index == samples.count - 1)
                    Button("Latest") { pinned = nil; hover = nil }
                        .labelStyle(.titleOnly).disabled(pinned == nil && hover == nil)
                }
                .labelStyle(.iconOnly).controlSize(.small)
                details(sample)
                Text("Hover to preview a reading. Click to select it.")
                    .foregroundStyle(Palette.secondary)
            }
            .font(.caption)
        } else {
            Text("No temperature readings recorded.").hint()
        }
    }

    private func move(from index: Int, by offset: Int) {
        guard samples.indices.contains(index + offset) else { return }
        hover = nil
        pinned = samples[index + offset].date
    }

    private func plot(selected: Date) -> some View {
        Chart(samples, id: \.date) { point in
            if let value = temperature ? point.celsius : Double(point.percent) {
                PointMark(x: .value("Time", point.date), y: .value(temperature ? "°C" : "%", value))
                    .symbolSize(12).foregroundStyle(point.charging ? Palette.accent : Palette.secondary)
            }
        }
        .frame(height: 125)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let frame = proxy.plotFrame {
                    let rect = geometry[frame]
                    if let x = proxy.position(forX: selected) {
                        Rectangle().fill(Color.primary.opacity(0.55))
                            .frame(width: 1, height: rect.height)
                            .position(x: rect.minX + x, y: rect.midY)
                            .allowsHitTesting(false)
                    }
                    Color.clear.contentShape(Rectangle())
                        .frame(width: rect.width, height: rect.height)
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location): hover = reading(at: location.x, proxy: proxy)
                            case .ended: hover = nil
                            }
                        }
                        .onTapGesture { location in pinned = reading(at: location.x, proxy: proxy) }
                        .offset(x: rect.minX, y: rect.minY)
                }
            }
        }
        .focusable()
        .onKeyPress(.leftArrow) { step(from: selected, by: -1) }
        .onKeyPress(.rightArrow) { step(from: selected, by: 1) }
    }

    private func step(from date: Date, by offset: Int) -> KeyPress.Result {
        guard let index = ProtectionLog.nearestIndex(to: date, in: samples) else { return .ignored }
        move(from: index, by: offset)
        return .handled
    }

    private func reading(at x: CGFloat, proxy: ChartProxy) -> Date? {
        guard let date: Date = proxy.value(atX: x),
              let index = ProtectionLog.nearestIndex(to: date, in: samples) else { return nil }
        return samples[index].date
    }

    private func details(_ sample: ProtectionLog.Point) -> some View {
        let temp = sample.celsius.map { String(format: "%.1f °C", $0) } ?? "No temperature"
        let power = String(format: "%+.1f W", sample.watts)
        let mode = sample.charging ? "Charging" : sample.held ? "Holding" : sample.plugged ? "Plugged in" : "On battery"
        let target = sample.monitoring ? "Monitor only" : "Target \(sample.target)%"
        let limit = sample.observed.map { "\($0)%" } ?? "Unknown"
        let nearby = ProtectionLog.nearbyEvents(at: sample.date, in: events)
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(sample.percent)% · \(power) · \(temp) · \(mode)").monospacedDigit()
            Text("\(target) · macOS limit \(limit)")
            if !nearby.isEmpty {
                Text("Events within 5 minutes").foregroundStyle(Palette.secondary)
                ForEach(Array(nearby.enumerated()), id: \.offset) { _, event in
                    Text("\(event.date.formatted(date: .omitted, time: .shortened))  \(event.message)")
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
