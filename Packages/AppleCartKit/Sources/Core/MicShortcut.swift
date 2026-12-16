import Foundation
import Observation

@MainActor @Observable
public final class MicShortcut {
    public enum Key: String, CaseIterable, Sendable {
        case m = "M", k = "K", u = "U", off = "Off"
        public var label: String { self == .off ? rawValue : "⌃⌥⌘" + rawValue }
    }

    private static let preference = "micMute.shortcut"
    public var key: Key {
        didSet {
            UserDefaults.standard.set(key.rawValue, forKey: Self.preference)
            onChange?()
        }
    }
    @ObservationIgnored public var onChange: (() -> Void)?
    public var unavailable = false

    public init() {
        key = UserDefaults.standard.string(forKey: Self.preference).flatMap(Key.init(rawValue:)) ?? .m
    }
}
