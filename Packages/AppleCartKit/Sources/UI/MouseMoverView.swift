import Core
import SwiftUI

public struct MouseMoverView: View {
    let mover: MouseMover
    let start: () -> Void

    /// `start` closes the panel, then starts the countdown.
    public init(mover: MouseMover, start: @escaping () -> Void) { self.mover = mover; self.start = start }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        Image(systemName: "cursorarrow.motionlines").foregroundStyle(Palette.accent)
                        status
                    }
                    if mover.isMoving || isCountingDown {
                        Button("Stop") { mover.stop() }.buttonStyle(ChipStyle())
                    } else {
                        Button("Start now") { start() }.buttonStyle(ChipStyle(selected: true))
                    }
                    Text("Move the mouse, touch the trackpad or press a key to stop.").hint()
                }
                .toolCard()
                VStack(alignment: .leading, spacing: 0) { MouseMoverRows() }
                    .padding(.horizontal, 14).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
                    .panelSurface()
            }
            .toolPage()
        }
    }

    private var isCountingDown: Bool { if case .countdown = mover.phase { true } else { false } }

    @ViewBuilder private var status: some View {
        VStack(alignment: .leading, spacing: 2) {
            switch mover.phase {
            case .moving: StatusText("Moving the pointer")
            case .countdown(let until):
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    StatusText("Starting in \(max(1, Int(until.timeIntervalSince(ctx.date).rounded(.up)))) s. Let go of the mouse.")
                }
            case .waiting, .off:
                let idle = MouseMoverOptions.stored().idleMinutes
                StatusText(idle.map { "Starts after \($0) min idle" } ?? "Manual start")
                if let why = mover.lastStopReason { Text(why).hint() }
            }
        }
    }
}

/// Options shared by the panel and the Settings page.
struct MouseMoverRows: View {
    @AppStorage("mouseMover.idleMinutes") private var idleMinutes = MouseMoverOptions.defaultIdleMinutes
    @AppStorage("mouseMover.speed") private var speed = MouseMoverOptions.Speed.medium.rawValue
    @AppStorage("mouseMover.blackout") private var blackout = true

    var body: some View {
        row("Start automatically") {
            Picker("Start automatically", selection: $idleMinutes) {
                ForEach(MouseMoverOptions.idleChoices, id: \.self) { m in Text(m == 0 ? "Never" : "After \(m) min idle").tag(m) }
            }
            .labelsHidden().fixedSize()
        }
        row("Speed") {
            Picker("Speed", selection: $speed) {
                ForEach(MouseMoverOptions.Speed.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
        row("Black out displays") {
            Toggle("Black out displays", isOn: $blackout).toggleStyle(.switch).labelsHidden()
        }
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title).font(.callout)
            Spacer(minLength: 8)
            control()
        }
        .frame(minHeight: 32)
    }
}

struct MouseMoverOptionsCard: View {
    var body: some View {
        SettingsCard { MouseMoverRows() }
        Text("Blackout covers all displays. Normal sleep settings still apply unless Keep awake is active.").hint()
    }
}
