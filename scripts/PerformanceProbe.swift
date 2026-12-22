import Core
import Foundation

@main struct Bench {
    static func main() {
        let plain = String(repeating: "x", count: 100_000)
        for _ in 0..<3 {
            let t = ContinuousClock.now
            for _ in 0..<100 { precondition(LinkCleaner.url(plain) == nil) }
            print("100 long plain-text URL checks", t.duration(to: .now))
        }
        let now = Date()
        var raw = BatteryReading(properties: ["CurrentCapacity": 80, "ExternalConnected": 1])!
        for _ in 0..<3 {
            var h = BatteryHistory()
            let t = ContinuousClock.now
            for i in 0..<17280 {
                raw.date = now.addingTimeInterval(Double(i) * 5)
                raw.percent = 80 + (i / 120) % 2
                h.add(raw)
            }
            print("17,280 history appends", t.duration(to: .now), h.samples.count)
        }
        let sample = (0..<1200).map { "  \($0)  0.1 /Applications/Demo\($0%250).app/Contents/MacOS/Foo" }.joined(
            separator: "\n")
        for _ in 0..<3 {
            let t = ContinuousClock.now
            for _ in 0..<20 { precondition(EnergyUsers.parse(sample, limit: 40).count == 40) }
            print("20 energy parses", t.duration(to: .now))
        }
    }
}
