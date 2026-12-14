import Foundation

/// Up to two downstream branches fit the compact panel. Never assign a device name
/// to one of several outputs without an unambiguous device-to-port association.
public struct FlowOutput: Equatable, Sendable {
    public let title: String
    public let watts: Double
    public let symbol: String

    public init(title: String, watts: Double, symbol: String) {
        self.title = title
        self.watts = watts
        self.symbol = symbol
    }

    public static func branches(_ r: BatteryReading?) -> [Self] {
        guard let r, let total = r.usbOutWatts, total > 0 else { return [] }
        if r.usbLoads.count > 1 {
            let others = r.usbLoads.count - 1
            return [Self(title: "USB 1", watts: r.usbLoads[0], symbol: "cable.connector"),
                    Self(title: others == 1 ? "USB 2" : "+\(others) USB", watts: r.usbLoads.dropFirst().reduce(0,+), symbol: "cable.connector")]
        }
        let symbol = switch r.usbDeviceName {
        case "iPhone": "iphone"
        case "iPad": "ipad"
        default: "cable.connector"
        }
        return [Self(title: r.usbCaption, watts: total, symbol: symbol)]
    }
}
