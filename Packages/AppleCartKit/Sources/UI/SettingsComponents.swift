import Core
import SwiftUI

/// A titled rounded card whose children are rows separated by dividers.
struct SettingsCard<Content: View>: View {
    let title: String?
    let content: Content
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { SectionLabel(title).padding(.leading, 4) }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows.indices, id: \.self) { i in
                        if i > 0 { Divider() }
                        rows[i].padding(.horizontal, 12).padding(.vertical, 6)
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    }
                }
            }
            .panelSurface()
        }
    }
}

/// Label on the left (with an optional line under it), control or value on the right.
struct SettingsRow<Control: View>: View {
    let label: String
    let detail: String?
    let control: Control
    init(_ label: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.label = label; self.detail = detail; self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.system(size: 13, weight: .medium))
                if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(Palette.secondary) }
            }
            Spacer(minLength: 8)
            control
        }
    }
}

extension SettingsRow where Control == Text {
    init(_ label: String, value: String) {
        self.init(label) { Text(value).foregroundStyle(Palette.secondary) }
    }
}

/// Large title at the top of the pages that are not tools.
struct PageTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader) }
}

extension SettingsPage {
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .menuBar: "menubar.rectangle"
        case .permissions: "hand.raised"
        case .about: "info.circle"
        case .tool(let f): f.symbol
        }
    }
}

extension FeatureID {
    /// One line under the tool's name at the top of its Settings page.
    var blurb: String {
        switch self {
        case .battery: "Charge level, power flow and battery health."
        case .system: "CPU, memory and thermal state."
        case .keepAwake: "Prevent sleep for a set time."
        case .clipboard: "Search clipboard history on this Mac."
        case .copyText: "Select an area to copy its text."
        case .micMute: "Mute the default microphone across apps with a global shortcut."
        case .volumeGuard: "Limit volume when switching audio outputs."
        case .fanSafeMode: "Choose automatic or manual fan speed."
        case .cleaningMode: "Lock the keyboard and trackpad for cleaning."
        case .notifications: "Unavailable."
        case .mouseMover: "Move the pointer when your Mac is idle."
        }
    }

    /// Shortcut that exists while the tool is on, as registered in the app.
    var shortcut: (label: String, keys: String)? {
        switch self {
        case .clipboard: ("Paste as plain text", "⌃⌥⌘V")
        case .copyText: ("Copy text from screen", "⌃⌥⌘T")
        default: nil
        }
    }
}
