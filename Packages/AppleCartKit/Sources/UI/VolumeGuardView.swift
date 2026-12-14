import Core
import SwiftUI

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
