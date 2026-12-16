import Carbon.HIToolbox
import Core

@MainActor
final class MicMuteTool: Tool {
    private let mic: MicMute
    private let shortcut: MicShortcut
    private let keys: HotKeyCenter
    private let toast: Toast
    private let id: UInt32 = 3

    init(mic: MicMute, shortcut: MicShortcut, keys: HotKeyCenter, toast: Toast) {
        self.mic = mic
        self.shortcut = shortcut
        self.keys = keys
        self.toast = toast
    }

    func start() {
        mic.start()
        shortcut.onChange = { [weak self] in self?.bindShortcut() }
        bindShortcut()
    }

    func stop() {
        shortcut.onChange = nil
        shortcut.unavailable = false
        keys.remove(id: id)
        mic.stop()
    }

    private func bindShortcut() {
        let key: Int
        switch shortcut.key {
        case .m: key = kVK_ANSI_M
        case .k: key = kVK_ANSI_K
        case .u: key = kVK_ANSI_U
        case .off:
            keys.remove(id: id)
            shortcut.unavailable = false
            return
        }
        shortcut.unavailable = !keys.add(id: id, key: key, allowRepeat: false) { [mic, toast] in
            guard !mic.changing else { return }
            Task { @MainActor in
                await mic.toggle()
                guard !mic.changing else { return }
                if let error = mic.errorMessage {
                    toast.show(error)
                } else if let muted = mic.isMuted {
                    toast.show((mic.deviceName ?? "Microphone") + (muted ? " · Muted" : " · Unmuted"))
                }
            }
        }
        if shortcut.unavailable { toast.show("Mic Mute shortcut unavailable. Choose another in Settings.") }
    }
}
