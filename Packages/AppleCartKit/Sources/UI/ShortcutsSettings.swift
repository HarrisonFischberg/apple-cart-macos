import AppKit
import SwiftUI

/// Keep these names in sync with App/BatteryShortcuts.swift.
struct ShortcutsCard: View {
    private static let actions = ["Get Battery Percentage", "Get Charge Limit", "Get Charging State", "Get Battery Temperature"]

    var body: some View {
        SettingsCard {
            SettingsRow("Battery actions", detail: Self.actions.joined(separator: "\n")) {
                Button("Open Shortcuts") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app")) }
                    .buttonStyle(ChipStyle()).frame(width: 140)
            }
        }
    }
}
