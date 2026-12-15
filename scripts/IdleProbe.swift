import AppKit
import Core
import SwiftUI
import UI

/// Synthetic hidden-dashboard benchmark. Does not launch Apple Cart or change charging.
@main struct IdleProbe {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let name = "IdleProbe-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "battery.monitorOnly")
        let settings = ChargeLimitSettings(defaults: defaults)
        let limiter = ChargeLimiter(settings: settings, controller: NoopChargeController(),
                                    nativeSnapshot: NativeLimitSnapshotStore(defaults: defaults))
        await limiter.setToolEnabled(true)
        let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 540, height: 500),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ProtectionDashboard(settings: settings, limiter: limiter))
        window.orderFront(nil)
        try await Task.sleep(for: .milliseconds(300))
        window.close()
        if CommandLine.arguments.contains("--detach") { window.contentView = nil }
        try await Task.sleep(for: .milliseconds(300))
        let start = clock()
        for i in 0..<120 {
            let reading = BatteryReading(properties: ["CurrentCapacity": 80, "ExternalConnected": 1,
                                                        "Temperature": 3050 + i % 20])!
            await limiter.evaluate(reading)
            try await Task.sleep(for: .milliseconds(45))
        }
        let cpu = Double(clock() - start) / Double(CLOCKS_PER_SEC)
        print("Closed dashboard, 120 accelerated updates, CPU seconds", cpu)
        withExtendedLifetime(window) {}
    }
}
