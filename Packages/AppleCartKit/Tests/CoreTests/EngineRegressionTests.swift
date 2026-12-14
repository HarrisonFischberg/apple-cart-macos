import Foundation
import Testing
@testable import Core

// Synthetic board and per-test paths only. No real paste, system preferences, Trash or helper.
@MainActor
private final class RegressionBoard: PasteboardAccess {
    var changeCount = 0
    var text: String?
    var image: Data?
    var pasteCount = 0
    var clears = 0

    func snapshot() -> PasteboardSnapshot {
        PasteboardSnapshot(changeCount: changeCount, text: text, imageData: image)
    }

    func write(text: String) {
        changeCount += 1
        self.text = text
        image = nil
    }

    func write(imageData: Data) {
        changeCount += 1
        image = imageData
        text = nil
    }

    func clear() {
        changeCount += 1
        clears += 1
        text = nil
        image = nil
    }

    func paste() -> Bool {
        pasteCount += 1
        return true
    }
}

@MainActor
@Suite struct EngineRegressionTests {
    private func isolatedFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("cart-regression-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func measuredLevelIsSharedByDisplayPolicyAndHeldFlow() throws {
        let r = try #require(BatteryReading(properties: [
            "CurrentCapacity": 83, "ExternalConnected": 1, "IsCharging": 1,
            "InstantAmperage": 500, "Voltage": 12000,
            "BatteryData": ["AppleRawCurrentCapacity": 797, "AppleRawMaxCapacity": 1000],
            "PowerTelemetryData": ["SystemLoad": 8250, "AdapterEfficiencyLoss": 1700]
        ]))
        #expect(r.shownPercentText == "79.7%")
        #expect(MenuBarItem.percent.text(for: r) == "80%")
        // A raw macOS percentage of 83 would cause an erroneous discharge.
        #expect(ChargePolicy.decide(reading: r, limit: 80, autoDischarge: true) == .holdCharging(at: 80))
        #expect(PowerFlows(r).chargerToBattery == 6)
        let held = r.whileHeld()
        #expect(held.adapterLossWatts == nil)
        #expect(!held.isCharging)
        #expect(PowerFlows(held).batteryToMac == 8.25)
        #expect(PowerFlows(held).chargerToMac == 0)
        #expect(PowerFlows(held).chargerToBattery == 0)
    }

    @Test func topUpSurvivesMissingSampleAndRelaunchThenRestoresSailing() throws {
        let suite = "cart-charge-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ChargeLimitSettings(defaults: defaults)
        settings.setLimit(84)
        settings.setSailing(true)
        settings.setSailingDifference(12)
        settings.setTopUp(true)
        let relaunched = ChargeLimitSettings(defaults: defaults)
        relaunched.observe(nil)
        #expect(relaunched.effectiveLimit == 100)
        #expect(!relaunched.effectiveSailing)
        let disconnected = try #require(BatteryReading(properties: ["CurrentCapacity": 83, "ExternalConnected": 0]))
        relaunched.observe(disconnected)
        let restored = ChargeLimitSettings(defaults: defaults)
        #expect(restored.effectiveLimit == 85)
        #expect(restored.effectiveSailing)
        #expect(restored.sailFloor == 73)
        #expect(restored.nativeSailFloor == 80)
    }

    @Test func missingImageDoesNotSendOrPromoteAnUnrelatedClipboard() throws {
        let folder = try isolatedFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: folder.lastPathComponent))
        defer { defaults.removePersistentDomain(forName: folder.lastPathComponent) }
        let board = RegressionBoard()
        let history = ClipboardHistory(pasteboard: board, folder: folder, defaults: defaults)
        board.write(imageData: Data([1, 2, 3]))
        history.check()
        let image = try #require(history.items.first)
        let file = try #require(history.imageURL(image))
        try FileManager.default.removeItem(at: file)
        board.write(text: "Other synthetic copy")
        history.check()
        let order = history.items.map(\.id)
        #expect(!history.paste(image, andSend: false))
        #expect(!history.paste(image))
        #expect(board.pasteCount == 0)
        #expect(board.text == "Other synthetic copy")
        #expect(history.items.map(\.id) == order)
        #expect(history.status?.contains("unavailable") == true)
    }

    @Test func rewrittenAndRecopiedLinksStillExpire() async throws {
        let folder = try isolatedFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: folder.lastPathComponent))
        defer { defaults.removePersistentDomain(forName: folder.lastPathComponent) }
        let board = RegressionBoard()
        let history = ClipboardHistory(pasteboard: board, folder: folder, defaults: defaults, sleep: { seconds in
            #expect(seconds == 60) // Simulate expiry without a minute of wall time.
        })
        history.setAutoClear(true)
        history.setCleanLinks(true)
        board.write(text: "https://example.test/?id=7&utm_medium=email")
        history.check()
        #expect(board.text == "https://example.test/?id=7")
        let saved = try #require(history.items.first)
        for _ in 0..<100 where board.clears < 1 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(board.clears == 1)
        #expect(board.text == nil)
        #expect(history.paste(saved, andSend: false))
        for _ in 0..<100 where board.clears < 2 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(board.clears == 2)
        #expect(board.text == nil)
        #expect(board.pasteCount == 0)
        #expect(history.items.count == 1)
    }
}
