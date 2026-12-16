import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Core

@MainActor
final class SystemPasteboard: PasteboardAccess {
    private let board = NSPasteboard.general
    var changeCount: Int { board.changeCount }
    private var front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    private var previousFront: String?
    private var frontChanged = Date.distantPast

    init() {
        // The pasteboard does not say who wrote to it: remember the app that was in front just before a switch.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self else { return }
                self.previousFront = self.front; self.front = id; self.frontChanged = Date()
            }
        }
    }

    func snapshot() -> PasteboardSnapshot {
        let change = board.changeCount
        let types = board.types?.map(\.rawValue) ?? []
        let text = board.string(forType: .string)
        let needsImage = sensitivePasteboardTypes.isDisjoint(with: types)
            && (text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        // A TIFF already over the limit is not encoded: the result would be thrown away after a main-thread stall.
        let png = !needsImage ? nil : board.data(forType: .png) ?? board.data(forType: .tiff).flatMap {
            $0.count <= ClipboardHistory.maxImageBytes ? NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) : nil
        }
        let previous = Date().timeIntervalSince(frontChanged) <= 1 ? previousFront : nil // 1 s covers the 0.5 s poll
        return PasteboardSnapshot(changeCount: change, types: types, text: text,
                                  imageData: png, sourceBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier, previousBundleID: previous)
    }

    func write(text: String) { board.clearContents(); board.setString(text, forType: .string) }
    func write(imageData: Data) { board.clearContents(); board.setData(imageData, forType: .png) }
    func clear() { board.clearContents() }

    func paste() -> Bool {
        guard requestAccessibility() else { return false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { // let the panel finish closing
            let src = CGEventSource(stateID: .combinedSessionState)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                e?.flags = .maskCommand
                e?.post(tap: .cghidEventTap)
            }
        }
        return true
    }
}

/// Global shortcuts (⌃⌥⌘ + a letter). Each tool adds its own and removes it when it is turned off.
@MainActor
final class HotKeyCenter {
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var actions: [UInt32: @MainActor () -> Void] = [:]
    private var handler: EventHandlerRef?
    private var held: Set<UInt32> = []

    @discardableResult
    func add(id: UInt32, key: Int, allowRepeat: Bool = true, _ action: @escaping @MainActor () -> Void) -> Bool {
        install()
        remove(id: id)
        guard handler != nil else { return false }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey | cmdKey), EventHotKeyID(signature: OSType(0x41434152), id: id),
                            GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[id] = ref
        actions[id] = { [weak self] in
            if allowRepeat || self?.held.insert(id).inserted == true { action() }
        }
        return true
    }

    func remove(id: UInt32) {
        if let r = refs.removeValue(forKey: id) { UnregisterEventHotKey(r) }
        actions[id] = nil
        held.remove(id)
    }

    private func install() {
        guard handler == nil else { return }
        // A held mute key must never toggle back on through keyboard repeat.
        var specs = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            guard let userData else { return noErr }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
            let id = hk.id
            let released = GetEventKind(event) == UInt32(kEventHotKeyReleased)
            DispatchQueue.main.async {
                if released { center.held.remove(id) }
                else { center.actions[id]?() }
            }
            return noErr
        }, 2, &specs, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
