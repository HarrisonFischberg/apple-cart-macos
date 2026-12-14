import Core
import SwiftUI

public struct CleaningModeView: View {
    let mode: CleaningMode
    let openAccessibility: () -> Void
    @AppStorage("cleaning.seconds") private var seconds = 120

    public init(mode: CleaningMode, openAccessibility: @escaping () -> Void) { self.mode = mode; self.openAccessibility = openAccessibility }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 9) {
                    ToolHeading(title: "Lock keyboard and trackpad", symbol: "keyboard")
                    Picker("Duration", selection: $seconds) {
                        ForEach([60, 120, 180, 300], id: \.self) { Text("\($0 / 60) min").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Button("Start cleaning mode") { mode.start(seconds: seconds) }
                        .buttonStyle(ChipStyle(selected: true))
                    switch mode.phase {
                    case .needsAccessibility:
                        Label("Allow Accessibility to pause the keyboard and trackpad.", systemImage: "lock.fill")
                            .font(.callout).foregroundStyle(Palette.amberText).padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Palette.amberFill, in: RoundedRectangle(cornerRadius: 10))
                        Button("Open Accessibility settings", action: openAccessibility).buttonStyle(ChipStyle())
                    case .failed: Text("macOS would not let the keyboard be paused. Nothing changed.").hint()
                    default: EmptyView()
                    }
                    Text("The display goes black and input pauses until the timer ends. Hold Esc for 3 seconds to finish early.").hint()
                }
                .toolCard()
            }
            .toolPage()
        }
    }
}

/// Shown full screen while cleaning mode is on. The way out is always on screen.
public struct CleaningOverlayView: View {
    let mode: CleaningMode
    public init(mode: CleaningMode) { self.mode = mode }

    public var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 14) {
                Text("Cleaning mode").font(.system(size: 28, weight: .semibold))
                Text("Hold Esc for 3 seconds to leave").font(.title3)
                if case .active(let end) = mode.phase {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let left = max(0, Int(end.timeIntervalSince(ctx.date).rounded(.up)))
                        Text("Ends by itself in \(left / 60):\(String(format: "%02d", left % 60))").monospacedDigit().foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
            .foregroundStyle(.white)
        }
        .ignoresSafeArea()
    }
}
