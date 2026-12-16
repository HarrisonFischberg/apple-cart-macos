import Core
import Foundation

@MainActor private final class Board: PasteboardAccess {
    var changeCount = 0
    func snapshot() -> PasteboardSnapshot {
        .init(changeCount: changeCount, text: "\(changeCount) " + String(repeating: "x", count: 8192))
    }
    func write(text: String) {}
    func write(imageData: Data) {}
    func clear() {}
    func paste() -> Bool { false }
}

@main struct BackgroundProbe {
    @MainActor static func main() async throws {
        let name = "AppleCartProbe-" + UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let defaults = UserDefaults(suiteName: name)!
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        let board = Board()
        let clips = ClipboardHistory(pasteboard: board, folder: folder, defaults: defaults)
        let now = Date()
        let seed: [[String: Any]] = (1...2000).reversed().map { i in
            ["date": now.addingTimeInterval(-300 * Double(i)), "percent": 80, "celsius": 30.0,
             "watts": 0.0, "plugged": true, "charging": false, "monitoring": true, "target": 80,
             "held": false, "over": false, "verified": false, "gauging": false]
        }
        defaults.set(try PropertyListSerialization.data(fromPropertyList: seed, format: .binary, options: 0),
                     forKey: "battery.history.v1")
        let log = ProtectionLog(defaults: defaults)
        precondition(log.points.count == 2000)
        let start = ContinuousClock.now
        for i in 0..<48 {
            let date = now.addingTimeInterval(Double(i) * 300)
            let reading = BatteryReading(properties: ["CurrentCapacity": 80, "ExternalConnected": 1], date: date)!
            log.sample(reading, state: ChargeLimitState(), at: date)
            #if BACKGROUND
            await log.flush(checkpoint: false)
            #endif
        }
        print("48 separate saves", start.duration(to: .now))
        #if BACKGROUND
        await log.flush()
        #endif
        print("History including persistence", start.duration(to: .now), log.points.count)
        let copyStart = ContinuousClock.now
        for i in 1...160 { board.changeCount = i; clips.check() }
        print("160 clipboard submissions", copyStart.duration(to: .now))
        #if BACKGROUND
        await clips.flush()
        #endif
        print("Clipboard including persistence", copyStart.duration(to: .now))
        let stored = try Data(contentsOf: folder.appendingPathComponent("history.json"))
        let restored = try JSONDecoder().decode([ClipItem].self, from: stored)
        precondition(restored == clips.items && restored.count == 160)
        if CommandLine.arguments.contains("--sensors") {
            let t = ContinuousClock.now
            for _ in 0..<8 { _ = BatteryReader.readWithSensors() }
            print("8 read-only sensor calls", t.duration(to: .now))
        }
    }
}
