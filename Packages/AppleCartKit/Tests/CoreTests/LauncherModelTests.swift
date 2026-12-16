import Foundation
import Testing
@testable import Core

@MainActor
private func make(enabled: [FeatureID], store: MemoryStore = MemoryStore()) -> (LauncherModel, FeatureRegistry, MemoryStore) {
    store.ids = Set(enabled)
    let registry = FeatureRegistry(store: store)
    for id in FeatureID.allCases { registry.register(id) { FakeTool() } }
    return (LauncherModel(registry: registry, store: store), registry, store)
}

@MainActor
@Suite struct LauncherModelTests {
    @Test func showsOnlyToolsThatAreOnInDefaultOrder() {
        let (launcher, _, _) = make(enabled: [.clipboard, .battery, .system])
        #expect(launcher.tiles == [.battery, .system, .clipboard])
        let (fresh, _, _) = make(enabled: [])
        #expect(fresh.tiles == [.system])
        let (upgrade, _, _) = make(enabled: [.clipboard])
        #expect(upgrade.tiles == [.system, .clipboard])
    }

    @Test func reorderPersistsAcrossRelaunch() {
        let (launcher, _, store) = make(enabled: [.battery, .system, .clipboard])
        launcher.move(.clipboard, before: .battery)
        #expect(launcher.tiles == [.clipboard, .battery, .system])

        let (relaunched, _, _) = make(enabled: [.battery, .system, .clipboard], store: store)
        #expect(relaunched.tiles == [.clipboard, .battery, .system])
    }

    @Test func aToolTurnedOnLaterTakesItsSavedPosition() {
        let (launcher, registry, _) = make(enabled: [.battery, .system])
        launcher.move(.keepAwake, before: .battery)
        registry.setEnabled(true, for: .keepAwake)
        #expect(launcher.tiles == [.keepAwake, .battery, .system])
    }

    @Test func hidingRemovesTheTileAndPersistsUntilShown() {
        let (launcher, _, store) = make(enabled: [.battery, .system])
        launcher.hide(.system)
        #expect(launcher.tiles == [.battery])
        #expect(launcher.hiddenCount == 1)
        let (relaunched, _, _) = make(enabled: [.battery, .system], store: store)
        #expect(relaunched.tiles == [.battery])
        relaunched.showAllHidden()
        #expect(relaunched.tiles == [.battery, .system])
    }

    @Test func searchFiltersByTitleAndBlocksReordering() {
        let (launcher, _, _) = make(enabled: [.battery, .system, .clipboard, .copyText])
        launcher.searchText = "CLIP"
        #expect(launcher.tiles == [.clipboard])
        launcher.searchText = "zzz"
        #expect(launcher.tiles.isEmpty)
        launcher.searchText = "c"
        let before = launcher.order
        launcher.move(.battery, before: .system)
        #expect(launcher.order == before)
    }

    @Test func arrowNavigationStaysInsideTheGrid() {
        let (launcher, _, _) = make(enabled: [.battery, .system, .keepAwake, .clipboard, .copyText])
        // Four columns: battery system keepAwake clipboard / copyText
        #expect(launcher.neighbor(of: .battery, columns: 4, .right) == .system)
        #expect(launcher.neighbor(of: .battery, columns: 4, .left) == nil)
        #expect(launcher.neighbor(of: .clipboard, columns: 4, .right) == nil)
        #expect(launcher.neighbor(of: .battery, columns: 4, .down) == .copyText)
        #expect(launcher.neighbor(of: .system, columns: 4, .down) == nil)
        #expect(launcher.neighbor(of: .copyText, columns: 4, .up) == .battery)
    }

    @Test func closingClearsSearchAndRetainsSelectedTool() {
        let (launcher, _, _) = make(enabled: [.battery, .clipboard])
        let panel = PanelModel()
        panel.isOpen = true
        panel.open(.clipboard)
        launcher.searchText = "clip"
        panel.panelDidClose(launcher: launcher)
        #expect(!panel.isOpen)
        #expect(launcher.searchText.isEmpty)
        panel.reconcile(launcher.allTiles)
        #expect(panel.route == .clipboard)
    }

    @Test func remembersSelectionAcrossLaunchAndFallsBackForUnavailableTools() throws {
        let suite = "panel-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (launcher, registry, _) = make(enabled: [.battery, .clipboard, .system])
        PanelModel(defaults: defaults).open(.clipboard)
        let restored = PanelModel(defaults: defaults)
        restored.reconcile(launcher.allTiles)
        #expect(restored.route == .clipboard)
        launcher.hide(.clipboard)
        restored.reconcile(launcher.allTiles)
        #expect(restored.route == .battery)
        registry.setEnabled(false, for: .battery)
        restored.reconcile(launcher.allTiles)
        #expect(restored.route == .system)
        restored.reconcile([])
        #expect(restored.route == nil)
        defaults.set("uninstaller", forKey: "panel.selectedTool")
        let retired = PanelModel(defaults: defaults)
        retired.reconcile([.system, .battery])
        #expect(retired.route == .battery)
    }
}
