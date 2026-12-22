import CoreAudio
import Testing
@testable import Core

@MainActor @Suite struct MicMuteTests {
    @Test func onlyStableKnownInputsCanToggleOrConfirm() {
        let routes: [AudioDeviceID?] = [nil, kAudioObjectUnknown, 1, 2, .max]
        for target: AudioDeviceID in [kAudioObjectUnknown, 1, 2, .max] {
            for before in routes {
                for after in routes {
                    var route = before
                    var reads = 0
                    let valid = MicMute.refreshRoute(target, current: { route }) {
                        reads += 1
                        route = after
                    }
                    let known = target != kAudioObjectUnknown && before == target
                    #expect(reads == (known ? 1 : 0))
                    #expect(valid == (known && after == target))
                }
            }
        }
    }
}
