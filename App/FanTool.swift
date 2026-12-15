import Core
import Foundation

/// Keep the watchdog running even when system control needs no new telemetry.
@MainActor
final class FanTool: Tool {
    private let runner: FanRunner
    private var loop: Task<Void, Never>?
    private var stopping: Task<Void, Never>?
    private nonisolated static let temperatures = LiveSystemSource()

    private let visible: @MainActor () -> Bool

    init(runner: FanRunner, visible: @escaping @MainActor () -> Bool) {
        self.runner = runner
        self.visible = visible
    }

    static func sample() async -> FanSample {
        await Task.detached {
            let chips = temperatures.chipTemperatures()
            let thermal = ProcessInfo.processInfo.thermalState
            return FanSample(reading: FanSensors.read(),
                             temperatures: FanTemperatures(cpu: chips.cpu, gpu: chips.gpu, battery: BatterySensors.read().temperatureC,
                                                           hottestSensor: chips.hottest),
                             thermalPressure: thermal == .serious || thermal == .critical)
        }.value
    }

    func start() {
        let previousStop = stopping
        loop = Task { [runner, visible] in
            await previousStop?.value // a quick off/on must not let the old "off" land after this "on"
            guard !Task.isCancelled else { return }
            await runner.setToolEnabled(true)
            while !Task.isCancelled {
                await runner.poll(visible: visible(), using: Self.sample)
                try? await Task.sleep(for: .seconds(FanRunner.evaluateEvery))
            }
        }
    }

    func stop() {
        let running = loop
        running?.cancel(); loop = nil
        // Reset only after the loop has finished, so no evaluation can set a speed after it.
        stopping = Task { [runner] in
            await running?.value
            await runner.setToolEnabled(false)
        }
    }
}
