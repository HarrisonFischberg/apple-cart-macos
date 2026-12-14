import Foundation

/// A node of the power flow diagram: the charger, the Mac, the battery, or one named output of the Mac.
public enum FlowNodeID: Hashable, Sendable {
    case charger, mac, battery, more
    case stream(String)
}
