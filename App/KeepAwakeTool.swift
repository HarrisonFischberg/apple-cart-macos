import AppKit
import Carbon.HIToolbox
import Core

/// Turning the tool off ends any session and releases the assertion.
@MainActor
final class KeepAwakeTool: Tool {
    private let keepAwake: KeepAwake
    init(_ keepAwake: KeepAwake) { self.keepAwake = keepAwake }
    func start() {}
    func stop() { keepAwake.stop(reason: "Tool turned off") }
}

/// The system monitor needs no setup: views hold and release its sampler.
@MainActor
final class SystemTool: Tool {
    func start() {}
    func stop() {}
}

/// Quick toggles read the system when shown; nothing runs in the background.
@MainActor
final class QuickTogglesTool: Tool {
    func start() {}
    func stop() {}
}

/// Cleaning mode only runs when started from its panel.
@MainActor
final class OnDemandTool: Tool {
    func start() {}
    func stop() {}
}

/// Starts the clipboard poll and the plain-paste shortcut together; stopping removes both.
@MainActor
final class ClipboardTool: Tool {
    private let history: ClipboardHistory, keys: HotKeyCenter
    init(_ history: ClipboardHistory, keys: HotKeyCenter) { self.history = history; self.keys = keys }
    func start() { history.start(); keys.add(id: 1, key: kVK_ANSI_V) { [history] in if !history.pastePlainCurrent() { NSSound.beep() } } }
    func stop() { history.stop(); keys.remove(id: 1) }
}

/// Copy text from the screen with ⌃⌥⌘T while the tool is on.
@MainActor
final class ScreenReadTool: Tool {
    private let reader: ScreenReader, keys: HotKeyCenter, id: UInt32, key: Int
    init(_ reader: ScreenReader, keys: HotKeyCenter, id: UInt32, key: Int) {
        self.reader = reader; self.keys = keys; self.id = id; self.key = key
    }
    func start() { keys.add(id: id, key: key) { [reader] in Task { await reader.run() } } }
    func stop() { keys.remove(id: id) }
}
