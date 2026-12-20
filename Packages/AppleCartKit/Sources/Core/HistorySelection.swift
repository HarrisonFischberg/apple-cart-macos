import Foundation

extension ProtectionLog {
    /// Points are chronological. Snap to a recorded sample, never interpolate across sleep.
    public static func nearestIndex(to time: Date, in samples: [Point]) -> Int? {
        guard !samples.isEmpty else { return nil }
        var low = 0
        var high = samples.count
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].date < time { low = mid + 1 } else { high = mid }
        }
        if low == 0 { return 0 }
        if low == samples.count { return low - 1 }
        return time.timeIntervalSince(samples[low - 1].date) < samples[low].date.timeIntervalSince(time)
            ? low - 1 : low
    }

    public static func nearbyEvents(at time: Date, in events: [Event]) -> [Event] {
        events.filter { abs($0.date.timeIntervalSince(time)) <= 300 }
    }
}
