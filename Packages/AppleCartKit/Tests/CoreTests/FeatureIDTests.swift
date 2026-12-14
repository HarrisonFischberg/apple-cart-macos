import Testing
@testable import Core

@Suite struct FeatureIDTests {
    @Test func idsAreUniqueAndTitled() {
        let ids = FeatureID.allCases.map(\.rawValue)
        #expect(Set(ids).count == ids.count)
        #expect(FeatureID.allCases.allSatisfy { !$0.title.isEmpty })
    }

    @Test func currentFeatureIDs() {
        #expect(Set(FeatureID.allCases) == [
            .battery, .system, .keepAwake, .clipboard, .copyText,
            .quickToggles, .volumeGuard, .fanSafeMode, .cleaningMode, .notifications, .mouseMover
        ])
    }
}
