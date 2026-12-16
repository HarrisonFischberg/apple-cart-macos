import Core
import SwiftUI

public struct MicMuteView: View {
    let mic: MicMute
    let shortcut: MicShortcut

    public init(mic: MicMute, shortcut: MicShortcut) {
        self.mic = mic
        self.shortcut = shortcut
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                ToolHeading(title: "Default input", symbol: mic.isMuted == true ? "mic.slash" : "mic",
                            value: mic.isMuted.map { $0 ? "Muted" : "Unmuted" } ?? "Unavailable")
                if let name = mic.deviceName { Text(name) }
                if let error = mic.errorMessage {
                    Text(error).hint()
                } else if mic.isMuted == nil {
                    Text("Choose an input with mute support in System Settings → Sound.").hint()
                }
                if let muted = mic.isMuted {
                    Button(muted ? "Unmute microphone" : "Mute microphone") { Task { await mic.toggle() } }
                        .disabled(mic.changing)
                        .buttonStyle(.borderedProminent).controlSize(.regular)
                }
                if shortcut.unavailable {
                    Text("Shortcut unavailable. Choose another in Settings.").hint()
                } else if shortcut.key != .off {
                    Text("Global shortcut  \(shortcut.key.label)").hint()
                }
                Divider()
                Text("Only this microphone changes. Check the input in your app, especially after switching devices.").hint()
            }
            .toolCard()
            .toolPage()
        }
    }
}

struct MicMuteOptions: View {
    @Bindable var shortcut: MicShortcut

    var body: some View {
        SettingsCard("Global shortcut") {
            SettingsRow("Toggle microphone mute", detail: shortcut.unavailable ? "Shortcut unavailable. Choose another." : nil) {
                Picker("Toggle microphone mute", selection: $shortcut.key) {
                    ForEach(MicShortcut.Key.allCases, id: \.self) { key in
                        Text(key.label).tag(key)
                    }
                }
                .labelsHidden().frame(width: 120)
            }
        }
        Text("Use the same input in your app and macOS. Other microphones keep their own mute settings. Turning off Mic Mute or quitting Apple Cart leaves the microphone as it is.").hint()
    }
}
