import Core
import SwiftUI

public struct QuickTogglesView: View {
    let toggles: QuickToggles

    public init(toggles: QuickToggles) { self.toggles = toggles }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                VStack(spacing: 0) {
                    ForEach(Array(QuickToggle.allCases.enumerated()), id: \.element) { i, t in
                        if i > 0 { Divider() }
                        HStack {
                            Image(systemName: t.symbol).foregroundStyle(Palette.accent).frame(width: 18).accessibilityHidden(true)
                            Text(t.title)
                            Spacer()
                            Toggle(t.title, isOn: Binding(get: { toggles.states[t] ?? false }, set: { toggles.set(t, on: $0) }))
                                .toggleStyle(.switch).labelsHidden()
                        }
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .padding(.horizontal, 14)
                    }
                }
                .panelSurface()
                Text("Changes briefly restart Finder or the Dock.").hint()
            }
            .toolPage()
        }
        .onAppear { toggles.refresh() }
    }
}

public struct VolumeGuardView: View {
    let guardTool: VolumeGuard
    @AppStorage("volumeGuard.max") private var maxPercent = 70

    public init(guardTool: VolumeGuard) { self.guardTool = guardTool }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 9) {
                    ToolHeading(title: "Volume limit", symbol: "speaker.wave.2", value: "\(maxPercent)%")
                    Slider(value: Binding(get: { Double(maxPercent) }, set: { maxPercent = Int($0.rounded()) }), in: 10...100, step: 5)
                        .accessibilityLabel("Highest volume")
                    if let change = guardTool.lastLowered {
                        Text("Last adjustment: \(change.from)% → \(change.to)%").hint()
                    }
                    Divider()
                    Text("Switching audio outputs lowers volume to this limit if needed. You can raise it afterward.").hint()
                }
                .toolCard()
            }
            .toolPage()
        }
    }
}
