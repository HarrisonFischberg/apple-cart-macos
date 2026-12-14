import Core
import SwiftUI

public struct PermissionsView: View {
    let model: PermissionsModel
    let open: (URL) -> Void

    public init(model: PermissionsModel, open: @escaping (URL) -> Void) {
        self.model = model
        self.open = open
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageTitle("Permissions")
            SettingsCard { ForEach(Permission.allCases, id: \.self) { row($0) } }
            Text("Tools request access when needed.").hint()
        }
        .task { await model.refresh() }
    }

    private func row(_ p: Permission) -> some View {
        let users = model.activeUsers(of: p)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                StatusText(p.title)
                Spacer()
                statusLabel(model.status(p), checked: model.statuses[p] != nil).font(.callout)
                Button("Open Settings") { open(p.settingsURL) }.buttonStyle(.plain).foregroundStyle(Palette.accent).accessibilityLabel("Open \(p.title) settings").frame(minHeight: 32)
            }
            Text(p.reason).hint()
            if !users.isEmpty {
                Text("Used by " + users.map(\.title).joined(separator: ", ")).hint()
            } else if model.isUnused(p) {
                Text("Unused. You can revoke access in System Settings.").hint()
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func statusLabel(_ s: PermissionStatus, checked: Bool) -> some View {
        switch s {
        case .granted: Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.accent)
        case .notGranted: Label("Not granted", systemImage: "circle").foregroundStyle(.secondary)
        case .unknown: Text(checked ? "Status unavailable" : "Checking…").foregroundStyle(.secondary)
        }
    }
}
