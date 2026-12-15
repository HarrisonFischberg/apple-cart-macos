import Core
import SwiftUI

private enum Flux {
    static let paper = Color(rgb: 0x141A29)
    static let ink = Color.white
    static let colors = [0xFFAA62, 0x53F8BD, 0x89BEFF, 0xD899FF, 0x78E0FC].map { Color(rgb: $0) }
}

extension Color {
    fileprivate init(rgb: UInt32) {
        self.init(
            .sRGB, red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

/// Only the illustration ticks. Animation never requests additional sensor readings.
struct FluxView: View {
    let reading: BatteryReading?
    let pausedAt: Int?
    let active: Bool
    let selected: FlowNodeID?
    let select: (FlowNodeID) -> Void
    private var outputs: [FlowOutput] { FlowOutput.branches(reading) }
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var resizing = LiveResize.shared
    @State private var visible = true

    private struct Device: Identifiable {
        let id: FlowNodeID
        let symbol, title, value: String
    }
    private var devices: [Device] {
        let charger = FlowExplain.make(.charger, reading: reading, pausedAt: pausedAt, streams: [])
        let battery = FlowExplain.make(.battery, reading: reading, pausedAt: pausedAt, streams: [])
        let level = min(4, max(0, Int((reading?.shownPercent ?? 0) / 25))) * 25
        return [
            Device(id: .charger, symbol: "powerplug.fill", title: "Charger", value: charger.value),
            Device(id: .battery, symbol: "battery.\(level)percent", title: "Battery", value: battery.value),
            Device(id: .mac, symbol: "laptopcomputer", title: "Mac", value: PowerFlow.watts(reading?.systemWatts)),
        ]
            + outputs.enumerated().map { i, output in
                Device(
                    id: .stream("USB.\(i)"), symbol: output.symbol, title: output.title,
                    value: PowerFlow.watts(output.watts))
            }
    }

    private func positions(_ size: CGSize) -> [CGPoint] {
        let w = size.width
        let h = size.height
        let inset = max(46, w * 0.15)
        let top: CGFloat = 28
        let bottom = h - 58
        let mid = (top + bottom) / 2
        if outputs.isEmpty {
            return [CGPoint(x: inset, y: top + 6), CGPoint(x: inset, y: bottom), CGPoint(x: w - inset - 20, y: mid)]
        }
        return [
            CGPoint(x: inset, y: top), CGPoint(x: inset, y: bottom), CGPoint(x: w / 2, y: mid),
            CGPoint(x: w - inset, y: outputs.count == 1 ? mid : top), CGPoint(x: w - inset, y: bottom),
        ]
    }

    var body: some View {
        let flow = PowerFlows(reading)
        let links =
            [
                Wire(0, 2, flow.chargerToMac), Wire(0, 1, flow.chargerToBattery),
                Wire(1, 2, flow.batteryToMac),
            ] + outputs.enumerated().map { Wire(2, 3 + $0.offset, $0.element.watts) }
        let ticking = active && visible && !reduced && !resizing.active && links.contains { $0.live }
        let nodes = devices
        GeometryReader { geo in
            let points = positions(geo.size)
            // Geometry and glows change with the layout, not the animation clock.
            let routes = links.filter { $0.live || $0.watts == nil }.map { route($0, points) }
            ZStack(alignment: .topLeading) {
                Flux.paper
                background(points, count: nodes.count, routes: routes)
                let live = routes.filter { $0.wire.live }
                if ticking {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { clock in
                        drawing(live, time: clock.date.timeIntervalSinceReferenceDate)
                    }
                } else {
                    drawing(live, time: 0.65)
                }
                ForEach(nodes.indices, id: \.self) { i in
                    badge(nodes[i], i).position(x: points[i].x, y: points[i].y + 15)
                }
            }
        }
        .frame(height: outputs.isEmpty ? 162 : 190)
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .onScrollVisibilityChange(threshold: 0.08) { visible = $0 }
    }

    private func badge(_ d: Device, _ i: Int) -> some View {
        let tint = Flux.colors[i]
        let shape = Circle()
        let off = i == 0 && reading?.isPluggedIn != true
        return Button {
            select(d.id)
        } label: {
            VStack(spacing: 0) {
                Image(systemName: d.symbol).font(.system(size: i == 2 ? 21 : 17, weight: .medium))
                    .foregroundStyle(off ? Flux.ink.opacity(0.58) : tint)
                    .frame(width: 38, height: 38)
                    .background(Flux.paper, in: shape)
                    .overlay(
                        shape.strokeBorder(off ? Flux.ink.opacity(0.3) : tint.opacity(0.75), lineWidth: selected == d.id ? 3 : 1)
                    )
                    .overlay(
                        shape.inset(by: -3).strokeBorder(Flux.ink.opacity(selected == d.id ? 0.9 : 0), lineWidth: 1.5))
                VStack(spacing: 0) {
                    Text(d.title).font(.system(size: 10, weight: .medium)).foregroundStyle(Flux.ink.opacity(0.78))
                    Text(d.value).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                }
                .foregroundStyle(Flux.ink).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 4).frame(height: 30)
            }.frame(width: 88).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("\(d.title), \(d.value)")
            .accessibilityHint("Show power details").accessibilityAddTraits(selected == d.id ? .isSelected : [])
    }

    private struct Wire {
        let a, b: Int
        let watts: Double?
        var live: Bool { (watts ?? 0) > 0.001 }
        init(_ a: Int, _ b: Int, _ watts: Double?) {
            self.a = a
            self.b = b
            self.watts = watts
        }
    }

    private func background(_ points: [CGPoint], count: Int, routes: [Route]) -> some View {
        Canvas { ctx, _ in
            for i in 0..<count {
                let c = Flux.colors[i]
                let p = points[i]
                ctx.fill(
                    Path(ellipseIn: CGRect(x: p.x - 85, y: p.y - 85, width: 170, height: 170)),
                    with: .radialGradient(
                        Gradient(colors: [c.opacity(0.22), c.opacity(0)]), center: p, startRadius: 0, endRadius: 85))
            }
            // Keep the static wire strokes in the existing glow layer, outside the clock.
            for link in routes {
                if link.wire.live {
                    for width in [14.0, 8, 4] {
                        stroke(link.path, link.color.opacity(0.08), width, &ctx)
                    }
                    stroke(link.path, link.color.opacity(0.52), 1.5 + link.strength, &ctx)
                } else {
                    ctx.stroke(link.path, with: .color(Flux.ink.opacity(0.3)),
                               style: StrokeStyle(lineWidth: 1, dash: [2, 5]))
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

    private struct Route {
        let wire: Wire
        let path: Path
        let arrow: Path
        let strength: Double
        var color: Color { Flux.colors[wire.b == 2 ? wire.a : wire.b] }
    }

    private func route(_ wire: Wire, _ points: [CGPoint]) -> Route {
        let a = points[wire.a], b = points[wire.b]
        let dx = b.x - a.x
        let strength = min(1, sqrt(max(0, wire.watts ?? 0) / 35))
        var route = Path()
        route.move(to: a)
        if abs(dx) < 1 {
            // Bypass the charger label on the vertical battery branch.
            let edge = max(11, a.x - 38)
            route.addCurve(
                to: CGPoint(x: edge, y: (a.y + b.y) / 2), control1: CGPoint(x: edge, y: a.y),
                control2: CGPoint(x: edge, y: a.y + 5))
            route.addCurve(to: b, control1: CGPoint(x: edge, y: b.y - 5), control2: CGPoint(x: edge, y: b.y))
        } else {
            let bend: CGFloat = 0.68
            route.addCurve(
                to: b, control1: CGPoint(x: a.x + dx * bend, y: a.y), control2: CGPoint(x: b.x - dx * bend, y: b.y))
        }
        func at(_ u: Double) -> CGPoint {
            route.trimmedPath(from: 0, to: max(0.0001, min(1, u))).currentPoint ?? a
        }
        // Static direction also works in Reduce Motion.
        let p = at(0.59)
        let q = at(0.61)
        let angle = atan2(q.y - p.y, q.x - p.x)
        var arrow = Path()
        for side in [-1.0, 1.0] {
            arrow.move(to: p)
            arrow.addLine(to: CGPoint(x: p.x - 5 * cos(angle + side * 0.65), y: p.y - 5 * sin(angle + side * 0.65)))
        }
        return Route(wire: wire, path: route, arrow: arrow, strength: strength)
    }

    private func drawing(_ routes: [Route], time: Double) -> some View {
        Canvas { ctx, _ in
            for route in routes { draw(route, time, &ctx) }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

    private func stroke(_ path: Path, _ tint: Color, _ width: Double, _ ctx: inout GraphicsContext) {
        ctx.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private func draw(_ link: Route, _ time: Double, _ ctx: inout GraphicsContext) {
        let wire = link.wire, route = link.path, strength = link.strength
        let color = link.color
        let cycles = strength > 0.7 ? 5.0 : strength > 0.42 ? 4.0 : 3.0
        let phase = (time * cycles / 6 + Double(wire.b) * 0.31).truncatingRemainder(dividingBy: 1)
        func dot(_ p: CGPoint, _ r: CGFloat, _ tint: Color) {
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(tint))
        }
        for n in 0..<9 {
            let tail = phase - Double(n) * 0.024
            guard tail > 0 else { continue }
            stroke(route.trimmedPath(from: max(0, tail - 0.025), to: tail), color.opacity(1 - Double(n) / 10), 3.5, &ctx)
        }
        guard let center = route.trimmedPath(from: 0, to: max(0.0001, phase)).currentPoint else { return }
        dot(center, 7, color.opacity(0.23))
        dot(center, 3.5, color)
        dot(center, 1.8, .white)
        stroke(link.arrow, Flux.ink, 1.5, &ctx)
    }
}
