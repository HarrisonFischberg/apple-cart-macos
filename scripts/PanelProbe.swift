import AppKit
import Core
import Foundation
import SwiftUI
import UI

/// A separate executable. No app delegate, helper, clipboard monitor or charge controller.
@main struct PanelProbe {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        for plugged in [true, false] {
            let sampler = BatterySampler(interval: .seconds(5), read: {
                let amps: Int64 = plugged ? 1200 : -1500
                return BatteryReading(properties: [
                    "CurrentCapacity": 71, "ExternalConnected": plugged ? 1 : 0, "IsCharging": plugged ? 1 : 0,
                    "Voltage": 12000, "Temperature": 2850, "InstantAmperage": NSNumber(value: UInt64(bitPattern: amps)),
                    "PowerTelemetryData": ["SystemLoad": 18000]
                ])
            }, readEnergy: { [] })
            sampler.hold("probe")
            _ = await sampler.policyReading()
            let host = NSHostingView(rootView: BatteryView(sampler: sampler, active: false))
            let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 400, height: 530),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            for open in [false, true, false] {
                host.rootView = BatteryView(sampler: sampler, active: open)
                if open { window.orderFront(nil) } else { window.orderOut(nil) }
                try await Task.sleep(for: .milliseconds(400))
                let start = clock()
                let wall = ContinuousClock.now
                for _ in 0..<60 {
                    if open {
                        host.layoutSubtreeIfNeeded()
                        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                            host.cacheDisplay(in: host.bounds, to: rep)
                        }
                    }
                    try await Task.sleep(for: .milliseconds(35))
                }
                let cpu = Double(clock() - start) / Double(CLOCKS_PER_SEC)
                print(plugged ? "AC" : "Battery", open ? "60 forced offscreen renders" : "Closed",
                      "CPU seconds", cpu, "wall", wall.duration(to: .now))
            }
            sampler.release("probe")
        }
    }
}
