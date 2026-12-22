import AppKit
import ApplicationServices
import Core
import SwiftUI
import UI

/// Keyboard and pointer lock for cleaning mode, via an event tap (needs Accessibility). Holding Esc ends it.
@MainActor
final class EventTapBlocker: InputBlocker {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var holdTimer: DispatchWorkItem?
    private var onExit: (@MainActor () -> Void)?

    var canBlock: Bool { AXIsProcessTrusted() }

    func start(onExitHeld: @escaping @MainActor () -> Void) -> Bool {
        onExit = onExitHeld
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return nil }
            let me = Unmanaged<EventTapBlocker>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { me.handle(type, event) }
            return nil // every event is swallowed
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: ~0,
                                        callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let tap { CGEvent.tapEnable(tap: tap, enable: true) }; return }
        guard event.getIntegerValueField(.keyboardEventKeycode) == 53 else { return }
        if type == .keyDown, holdTimer == nil {
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.onExit?() } }
            holdTimer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(CleaningMode.exitHoldSeconds), execute: work)
        } else if type == .keyUp { holdTimer?.cancel(); holdTimer = nil }
    }

    func stop() {
        holdTimer?.cancel(); holdTimer = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil; onExit = nil
    }
}

/// A separate instance per tool so cleaning and pointer blackout never dismiss each other.
@MainActor
final class BlackoutOverlay {
    private var windows: [NSWindow] = []

    func show(mode: CleaningMode? = nil) {
        hide()
        for screen in NSScreen.screens {
            let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.level = .screenSaver; w.backgroundColor = .black; w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            if let mode { w.contentView = NSHostingView(rootView: CleaningOverlayView(mode: mode)) }
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            windows.append(w)
        }
    }

    func hide() { windows.forEach { $0.orderOut(nil) }; windows = [] }
}
