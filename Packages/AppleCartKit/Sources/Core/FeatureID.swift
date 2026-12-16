/// Stable identifiers for the built-in System panel and optional tools.
public enum FeatureID: String, CaseIterable, Sendable, Codable {
    case battery, system, keepAwake, clipboard, copyText
    case volumeGuard, micMute
    case fanSafeMode, cleaningMode, notifications, mouseMover

    public var title: String {
        switch self {
        case .battery: "Battery"
        case .system: "System"
        case .keepAwake: "Keep awake"
        case .clipboard: "Clipboard"
        case .copyText: "Copy text from screen"
        case .micMute: "Mic Mute"
        case .volumeGuard: "Volume guard"
        case .fanSafeMode: "Fan speed" // raw value kept so saved settings still match
        case .cleaningMode: "Cleaning mode"
        case .notifications: "Notifications"
        case .mouseMover: "Mouse mover"
        }
    }
}
