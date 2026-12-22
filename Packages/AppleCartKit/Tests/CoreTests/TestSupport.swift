import Foundation
@testable import Core

@MainActor
final class FakeTool: Tool {
    var started = 0
    var stopped = 0
    var ticker: Task<Void, Never>?

    func start() {
        started += 1
        ticker = Task { while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) } }
    }

    func stop() {
        stopped += 1
        ticker?.cancel()
    }
}
