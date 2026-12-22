import CoreAudio
import Foundation
import Observation

/// Controls the default input device itself, without opening an audio stream.
/// A different default input has its own mute state. Never unmute on teardown.
@MainActor @Observable
public final class MicMute: Tool {
    public private(set) var deviceName: String?
    /// nil means the device has no usable input mute control.
    public private(set) var isMuted: Bool?
    public private(set) var errorMessage: String?

    @ObservationIgnored private var defaultListener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var muteListener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var device = AudioDeviceID(kAudioObjectUnknown)

    private let system = AudioObjectID(kAudioObjectSystemObject)
    private let defaultInput = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultInputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    private let inputMute = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)

    public private(set) var changing = false

    public init() {}

    public func start() {
        guard defaultListener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.selectInput() }
        }
        var address = defaultInput
        guard AudioObjectAddPropertyListenerBlock(system, &address, .main, block) == noErr else {
            errorMessage = "Couldn’t monitor the default microphone."
            return
        }
        defaultListener = block
        selectInput()
    }

    public func stop() {
        if let defaultListener {
            var address = defaultInput
            AudioObjectRemovePropertyListenerBlock(system, &address, .main, defaultListener)
        }
        defaultListener = nil
        detachInput()
        errorMessage = nil
    }

    // A route notification can lag either Core Audio read. Check both sides
    // of the mute read before writing or confirming a device change.
    static func refreshRoute(_ target: AudioDeviceID, current: () -> AudioDeviceID?,
                             refresh: () -> Void) -> Bool {
        guard target != kAudioObjectUnknown, current() == target else { return false }
        refresh()
        return current() == target
    }

    public func toggle() async {
        guard defaultListener != nil, !changing else { return }
        changing = true
        defer { changing = false }
        // A shortcut may arrive before the route-change notification.
        guard Self.refreshRoute(device, current: { read(system, defaultInput) }, refresh: refresh) else {
            selectInput()
            if isMuted != nil { errorMessage = "Microphone changed. Try again." }
            return
        }
        guard let isMuted else { return }
        var value: UInt32 = isMuted ? 0 : 1
        var address = inputMute
        let result = AudioObjectSetPropertyData(device, &address, 0, nil,
                                                UInt32(MemoryLayout<UInt32>.size), &value)
        // Drivers may apply a write asynchronously. Confirm it before reporting success.
        let target = device
        for attempt in 0...5 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(50)) }
            guard defaultListener != nil else { return }
            guard device == target, Self.refreshRoute(target, current: { read(system, defaultInput) }, refresh: refresh) else {
                selectInput()
                if self.isMuted != nil { errorMessage = "Microphone changed. Check the new input." }
                return
            }
            if self.isMuted == !isMuted { return }
            if result != noErr { break }
        }
        errorMessage = isMuted ? "Couldn’t confirm unmute." : "Couldn’t confirm mute."
    }

    private func selectInput() {
        guard defaultListener != nil else { return }
        detachInput()
        guard let id = read(system, defaultInput), id != kAudioObjectUnknown else {
            errorMessage = "No default microphone is available."
            return
        }
        device = id
        deviceName = name(of: id)
        var address = inputMute
        var writable: DarwinBoolean = false
        guard AudioObjectHasProperty(id, &address),
              AudioObjectIsPropertySettable(id, &address, &writable) == noErr, writable.boolValue else {
            errorMessage = "This microphone doesn’t support device mute."
            return
        }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.device == id else { return }
                self.refresh()
            }
        }
        guard AudioObjectAddPropertyListenerBlock(id, &address, .main, block) == noErr else {
            errorMessage = "Couldn’t monitor microphone mute."
            return
        }
        muteListener = block
        refresh()
    }

    private func detachInput() {
        if let muteListener {
            var address = inputMute
            AudioObjectRemovePropertyListenerBlock(device, &address, .main, muteListener)
        }
        muteListener = nil
        device = AudioDeviceID(kAudioObjectUnknown)
        deviceName = nil
        isMuted = nil
    }

    private func refresh() {
        guard muteListener != nil else { return }
        isMuted = read(device, inputMute).map { $0 != 0 }
        errorMessage = isMuted == nil ? "Couldn’t read microphone mute." : nil
    }

    private func read(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress) -> UInt32? {
        var address = property
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr && size == MemoryLayout<UInt32>.size ? value : nil
    }

    private func name(of id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
