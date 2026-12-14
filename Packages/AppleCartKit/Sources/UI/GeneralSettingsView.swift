import Core
import SwiftUI

/// What the General tab needs from the app; the actions stay in the app target.
public struct GeneralActions {
    public var updatesConfigured: Bool
    public var checkForUpdates: () -> Void
    public var automaticChecks: () -> Bool
    public var setAutomaticChecks: (Bool) -> Void
    public var sendDebugLogs: () -> Void
    public var deleteAllData: () -> Void
    public init(updatesConfigured: Bool, checkForUpdates: @escaping () -> Void, automaticChecks: @escaping () -> Bool,
                setAutomaticChecks: @escaping (Bool) -> Void, sendDebugLogs: @escaping () -> Void, deleteAllData: @escaping () -> Void) {
        self.updatesConfigured = updatesConfigured; self.checkForUpdates = checkForUpdates; self.automaticChecks = automaticChecks
        self.setAutomaticChecks = setAutomaticChecks; self.sendDebugLogs = sendDebugLogs; self.deleteAllData = deleteAllData
    }
}

public struct GeneralSettingsView: View {
    let login: LaunchAtLogin
    let actions: GeneralActions
    @State private var automatic: Bool

    public init(login: LaunchAtLogin, actions: GeneralActions) {
        self.login = login; self.actions = actions; _automatic = State(initialValue: actions.automaticChecks())
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageTitle("General")
            SettingsCard {
                SettingsRow("Open at login", detail: login.error) {
                    Toggle("Open at login", isOn: Binding(get: { login.isOn }, set: { login.set($0) })).toggleStyle(.switch).labelsHidden()
                }
            }
            SettingsCard("Apple Cart updates") {
                if actions.updatesConfigured {
                    SettingsRow("Check automatically") {
                        Toggle("Check automatically", isOn: Binding(get: { automatic }, set: { automatic = $0; actions.setAutomaticChecks($0) }))
                            .toggleStyle(.switch).labelsHidden()
                    }
                    SettingsRow("Check for updates", detail: "GitHub receives your IP address and app version.") {
                        Button("Check now", action: actions.checkForUpdates).buttonStyle(ChipStyle()).frame(width: 120)
                    }
                } else {
                    SettingsRow("This build doesn’t support updates.") { EmptyView() }
                }
            }
            DisclosureGroup("Shortcuts") { ShortcutsCard().padding(.top, 8) }.padding(.horizontal, 4)
            SettingsCard("Your data") {
                SettingsRow("Delete all app data", detail: "Erases settings, clipboard and battery history, and all other saved data. Apple Cart then quits.") {
                    Button("Delete…", role: .destructive, action: actions.deleteAllData).buttonStyle(ChipStyle()).frame(width: 120)
                }
            }
        }
        .onAppear { login.refresh() }
    }
}

struct AboutSettingsView: View {
    let actions: GeneralActions

    var body: some View {
        let info = Bundle.main.infoDictionary
        VStack(alignment: .leading, spacing: 12) {
            PageTitle("About")
            SettingsCard("Apple Cart") {
                SettingsRow("Version", value: info?["CFBundleShortVersionString"] as? String ?? "Development build")
                if let build = info?["CFBundleVersion"] as? String {
                    SettingsRow("Build", value: build)
                }
                SettingsRow("Made by", value: "Rare Creatures LLC")
            }
            SettingsCard("Help") {
                SettingsRow("Diagnostic email", detail: "Review your Mac model, app and macOS versions, enabled tools and permissions before sending.") {
                    Button("Draft email…", action: actions.sendDebugLogs).buttonStyle(ChipStyle()).frame(width: 120)
                }
            }
            SettingsCard("Privacy") {
                Text("No account or tracking. Clipboard and battery history stay on this Mac.")
                    .foregroundStyle(Palette.secondary)
            }
        }
    }
}

/// Five looks for the menu bar battery, each drawn as it will appear (plugged in at 80%).
struct GlyphStylePicker: View {
    let settings: GlyphStyleSettings

    var body: some View {
        HStack(spacing: 8) {
            ForEach(MenuBarGlyphStyle.allCases, id: \.self) { style in
                let on = settings.style == style
                Button { settings.style = style } label: {
                    VStack(spacing: 8) {
                        Image(nsImage: BatteryGlyphImage.make(BatteryGlyph(level: 0.8, badge: .plug), style: style))
                            .renderingMode(.template).foregroundStyle(on ? Palette.onAccent : Color.primary)
                            .frame(height: 20)
                        Text(style.title).font(.caption).foregroundStyle(on ? Palette.onAccent : Palette.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(on ? Palette.accent : Palette.ground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(style.title) battery look")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
