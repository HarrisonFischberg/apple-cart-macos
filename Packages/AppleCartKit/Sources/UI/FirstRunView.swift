import Core
import SwiftUI

/// A small arrangement of tools around the action at the center.
struct ToolEmblem: View {
    let symbol: String
    var body: some View {
        HStack(spacing: -8) {
            wing("battery.75percent", angle: -12)
            Image(systemName: symbol).font(.system(size: 34, weight: .medium))
                .foregroundStyle(Palette.onAccent).frame(width: 82, height: 82)
                .background(Palette.accent, in: RoundedRectangle(cornerRadius: 23))
                .zIndex(1)
            wing("cup.and.saucer", angle: 12)
        }
        .accessibilityHidden(true)
        .padding(.bottom, 12)
    }
    private func wing(_ name: String, angle: Double) -> some View {
        Image(systemName: name).font(.system(size: 24))
            .foregroundStyle(Palette.accent).frame(width: 62, height: 62)
            .background(Palette.wash, in: RoundedRectangle(cornerRadius: 17))
            .rotationEffect(.degrees(angle)).offset(y: 7)
    }
}

struct FirstRunView: View {
    let model: FirstRunModel
    @Bindable var readout: ReadoutSettings
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 4)
            if model.step == 0 {
                ToolEmblem(symbol: "leaf.fill")
                Text("Your menu bar, your tools").font(.title2.bold())
                Text("System is ready to show CPU and memory use. Choose more tools to manage charging, keep your Mac awake or find something you copied.")
                    .foregroundStyle(Palette.secondary).lineSpacing(3)
                Button("Choose tools in Settings", action: openSettings)
                    .buttonStyle(.plain).foregroundStyle(Palette.accent).fontWeight(.semibold).padding(6)
            } else {
                Text("Menu bar display").font(.title2.bold())
                Text("Choose what appears when Battery is on.").foregroundStyle(Palette.secondary)
                VStack(spacing: 6) {
                    ForEach(MenuBarReadout.allCases, id: \.self) { choice in
                        let selected = readout.readout == choice
                        Button { readout.readout = choice } label: {
                            HStack {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? Palette.accent : Palette.secondary)
                                Text(choice.title).fontWeight(.medium)
                                Spacer()
                                Image(systemName: "battery.75percent")
                                if choice != .off { Text(choice == .power ? "78%  +12 W" : "78%").monospacedDigit() }
                            }
                            .padding(.horizontal, 14).frame(height: 48)
                            .background(selected ? Palette.wash : Palette.tile, in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(choice.title)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(.top, 6)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                ForEach(0..<FirstRunModel.stepCount, id: \.self) { index in
                    Capsule().fill(index == model.step ? Palette.accent : Palette.secondary.opacity(0.45))
                        .frame(width: index == model.step ? 18 : 6, height: 6)
                }
            }.accessibilityElement().accessibilityLabel("Step \(model.step + 1) of \(FirstRunModel.stepCount)")
            HStack {
                Button("Skip") { model.finish() }.buttonStyle(.plain).foregroundStyle(Palette.secondary).frame(width: 64, height: 44)
                Spacer()
                Button(model.step == 0 ? "Next" : "Done") { model.next() }
                    .buttonStyle(ChipStyle(selected: true)).frame(width: 132).keyboardShortcut(.defaultAction)
            }
        }.multilineTextAlignment(.center).padding(.horizontal, 28).padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
