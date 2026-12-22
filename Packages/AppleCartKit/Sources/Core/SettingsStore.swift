import Foundation

/// Where the on/off choices live. A protocol so tests can use an isolated store.
public protocol SettingsStore: AnyObject {
    func enabledFeatures() -> Set<FeatureID>
    func setEnabledFeatures(_ ids: Set<FeatureID>)
    func launcherOrder() -> [FeatureID]
    func setLauncherOrder(_ ids: [FeatureID])
    func hiddenFeatures() -> Set<FeatureID>
    func setHiddenFeatures(_ ids: Set<FeatureID>)
    func menuBarReadout() -> MenuBarReadout
    func setMenuBarReadout(_ r: MenuBarReadout)
    func firstRunDone() -> Bool
    func setFirstRunDone(_ done: Bool)
}

public final class UserDefaultsSettingsStore: SettingsStore {
    private let defaults: UserDefaults
    private let key = "enabledFeatures"
    private let orderKey = "launcherOrder"
    private let hiddenKey = "hiddenFeatures"

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func enabledFeatures() -> Set<FeatureID> {
        // Unknown ids (from a newer or older build) are dropped, never trusted.
        Set((defaults.stringArray(forKey: key) ?? []).compactMap(FeatureID.init(rawValue:)))
    }

    public func setEnabledFeatures(_ ids: Set<FeatureID>) {
        defaults.set(ids.map(\.rawValue).sorted(), forKey: key)
    }

    public func launcherOrder() -> [FeatureID] {
        (defaults.stringArray(forKey: orderKey) ?? []).compactMap(FeatureID.init(rawValue:))
    }

    public func setLauncherOrder(_ ids: [FeatureID]) {
        defaults.set(ids.map(\.rawValue), forKey: orderKey)
    }

    public func hiddenFeatures() -> Set<FeatureID> {
        Set((defaults.stringArray(forKey: hiddenKey) ?? []).compactMap(FeatureID.init(rawValue:)))
    }

    public func setHiddenFeatures(_ ids: Set<FeatureID>) {
        defaults.set(ids.map(\.rawValue).sorted(), forKey: hiddenKey)
    }

    public func menuBarReadout() -> MenuBarReadout {
        defaults.string(forKey: "menuBarReadout").flatMap(MenuBarReadout.init(rawValue:)) ?? .percent
    }

    public func setMenuBarReadout(_ r: MenuBarReadout) { defaults.set(r.rawValue, forKey: "menuBarReadout") }
    public func firstRunDone() -> Bool { defaults.bool(forKey: "firstRunDone") }
    public func setFirstRunDone(_ done: Bool) { defaults.set(done, forKey: "firstRunDone") }
}

/// Isolated settings for tests and UI previews.
package final class MemoryStore: SettingsStore {
    package init(ids: Set<FeatureID> = []) { self.ids = ids }

    var ids: Set<FeatureID>
    var order: [FeatureID] = []
    var hidden: Set<FeatureID> = []
    package func enabledFeatures() -> Set<FeatureID> { ids }
    package func setEnabledFeatures(_ ids: Set<FeatureID>) { self.ids = ids }
    package func launcherOrder() -> [FeatureID] { order }
    package func setLauncherOrder(_ ids: [FeatureID]) { order = ids }
    package func hiddenFeatures() -> Set<FeatureID> { hidden }
    package func setHiddenFeatures(_ ids: Set<FeatureID>) { hidden = ids }
    var readout: MenuBarReadout = .percent
    var firstRun = false
    package func menuBarReadout() -> MenuBarReadout { readout }
    package func setMenuBarReadout(_ r: MenuBarReadout) { readout = r }
    package func firstRunDone() -> Bool { firstRun }
    package func setFirstRunDone(_ done: Bool) { firstRun = done }
}
