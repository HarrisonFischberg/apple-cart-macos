/// Every tool the owner picked. Each is a switch, off by default (blueprint section 2).
public enum FeatureID: String, CaseIterable, Sendable, Codable {
    case battery, system, keepAwake, clipboard, copyText
    case quickToggles, volumeGuard
    case fanSafeMode, cleaningMode, notifications, mouseMover

    public var title: String {
        switch self {
        case .battery: "Battery"
        case .system: "System"
        case .keepAwake: "Keep awake"
        case .clipboard: "Clipboard"
        case .copyText: "Copy text from screen"
        case .quickToggles: "Quick toggles"
        case .volumeGuard: "Volume guard"
        case .fanSafeMode: "Fan speed" // raw value kept so saved settings still match
        case .cleaningMode: "Cleaning mode"
        case .notifications: "Notifications"
        case .mouseMover: "Mouse mover"
        }
    }
}
