import Foundation
import Testing
@testable import Core

@MainActor
@Suite struct FeatureRegistryTests {
    @Test func onlySystemIsOnByDefault() {
        let registry = FeatureRegistry(store: MemoryStore())
        #expect(registry.enabled == [.system])
        registry.register(.system) { FakeTool() }
        #expect(registry.isActive(.system))
    }

    @Test func enablingStartsTheToolOnceAndDisablingStopsAndReleasesIt() async {
        let registry = FeatureRegistry(store: MemoryStore())
        weak var weakTool: FakeTool?
        var strongForTest: FakeTool?
        registry.register(.battery) {
            let t = FakeTool(); weakTool = t; strongForTest = t; return t
        }
        registry.setEnabled(true, for: .battery)
        registry.setEnabled(true, for: .battery) // second tap must not create a second instance
        #expect(strongForTest!.started == 1)
        #expect(registry.isActive(.battery))
        let ticker = strongForTest!.ticker!

        registry.setEnabled(false, for: .battery)
        #expect(strongForTest!.stopped == 1)
        #expect(ticker.isCancelled)
        #expect(!registry.isActive(.battery))

        strongForTest = nil
        #expect(weakTool == nil, "a switched-off tool must be released")
    }

    @Test func choicesSurviveRelaunchAndRestartTheTool() {
        let store = MemoryStore()
        let first = FeatureRegistry(store: store)
        first.register(.clipboard) { FakeTool() }
        first.setEnabled(true, for: .clipboard)

        let relaunched = FeatureRegistry(store: store)
        #expect(relaunched.isEnabled(.clipboard))
        #expect(!relaunched.isActive(.clipboard)) // not available until the tool is registered
        var created = 0
        relaunched.register(.clipboard) { created += 1; return FakeTool() }
        #expect(created == 1)
        #expect(relaunched.isActive(.clipboard))
    }

    @Test func aToolThatIsNotBuiltCannotBeSwitchedOn() {
        let store = MemoryStore()
        let registry = FeatureRegistry(store: store)
        registry.setEnabled(true, for: .fanSafeMode)
        #expect(!registry.isEnabled(.fanSafeMode))
        #expect(store.ids.isEmpty)
        // And it must not start by surprise once the tool exists.
        var created = 0
        registry.register(.fanSafeMode) { created += 1; return FakeTool() }
        #expect(created == 0)
    }

    @Test func userDefaultsStoreDropsUnknownIdsAndRoundTrips() {
        let suite = "applecart.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["battery", "notAToolAnymore"], forKey: "enabledFeatures")
        let store = UserDefaultsSettingsStore(defaults: defaults)
        #expect(store.enabledFeatures() == [.battery])
        store.setEnabledFeatures([.clipboard, .system])
        #expect(UserDefaultsSettingsStore(defaults: defaults).enabledFeatures() == [.clipboard, .system])
    }

    @Test func everyToolBelongsToExactlyOneFamily() {
        let grouped = FeatureFamily.allCases.flatMap(\.features)
        #expect(grouped.count == FeatureID.allCases.count)
        #expect(Set(grouped) == Set(FeatureID.allCases))
    }
}

extension FeatureRegistryTests {
    @Test func retiredToolsNeverReappearInAnyPreference() throws {
        let name = UUID().uuidString
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let store = UserDefaultsSettingsStore(defaults: d)
        let ids = FeatureID.allCases
        for position in 0...ids.count {
            var saved = ids.map(\.rawValue)
            saved.insert(contentsOf: ["quickToggles", "unknown"], at: position)
            for key in ["enabledFeatures", "launcherOrder", "hiddenFeatures"] { d.set(saved, forKey: key) }
            #expect(store.enabledFeatures() == Set(ids))
            #expect(store.launcherOrder() == ids)
            #expect(store.hiddenFeatures() == Set(ids))
        }
    }

    @Test func resizeOnlyPersistsTheFinalFrame() throws {
        let name = UUID().uuidString
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let resize = LiveResize()
        for frames in [1, 2, 60, 300] {
            resize.remember(CGSize(width: 380, height: 540), defaults: d)
            resize.active = true
            for i in 1...frames {
                resize.remember(CGSize(width: 380 + i, height: 540 + i), defaults: d)
            }
            #expect(d.double(forKey: "panel.width") == 380)
            #expect(d.double(forKey: "panel.height") == 540)
            resize.active = false
            resize.remember(CGSize(width: 380 + frames, height: 540 + frames), defaults: d)
            #expect(d.integer(forKey: "panel.width") == 380 + frames)
            #expect(d.integer(forKey: "panel.height") == 540 + frames)
        }
    }
}
