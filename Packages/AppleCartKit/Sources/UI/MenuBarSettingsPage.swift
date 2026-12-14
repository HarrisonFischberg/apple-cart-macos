import AppKit
import Core
import SwiftUI

/// Settings, Menu bar: a live preview, the glyph, the catalog of values, spacing and refresh, right-click entries, popover options.
struct MenuBarSettingsView: View {
    @Bindable var readout: ReadoutSettings
    let glyphStyle: GlyphStyleSettings?
    let batteryEnabled: Bool
    @State private var popover = BatteryWidgetSettings.shared
    @State private var sample: BatteryReading?
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageTitle("Menu bar")
            preview
            if !batteryEnabled {
                Text("Enable Battery to show readings in the menu bar.").hint()
            }
            SettingsCard {
                SettingsRow("Preset", detail: "Choosing a preset replaces the readings below.") {
                    Menu {
                        ForEach(MenuBarReadout.allCases, id: \.self) { preset in
                            Button(preset.title) { readout.readout = preset }
                        }
                    } label: {
                        Text(MenuBarReadout.allCases.first { MenuBarItem.preset($0) == readout.items }?.title ?? "Custom")
                    }
                    .fixedSize().accessibilityLabel("Menu bar preset")
                }
            }
            if let glyphStyle {
                SettingsCard("Battery icon") {
                    SettingsRow("Show icon", detail: "The icon stays visible when there are no readings.") {
                        Toggle("Show icon", isOn: $readout.showGlyph).toggleStyle(.switch).labelsHidden()
                    }
                    GlyphStylePicker(settings: glyphStyle)
                }
            }
            ForEach(MenuBarItemGroup.allCases, id: \.self) { group in
                SettingsCard(group.title) {
                    ForEach(MenuBarItem.allCases.filter { $0.group == group }, id: \.self) { item in
                        SettingsRow(item.title) {
                            Toggle(item.title, isOn: Binding(get: { readout.items.contains(item) },
                                                             set: { if $0 { readout.items.insert(item) } else { readout.items.remove(item) } }))
                                .toggleStyle(.switch).labelsHidden()
                        }
                    }
                }
            }
            HStack {
                Button("Reset layout", action: readout.reset).buttonStyle(ChipStyle()).frame(width: 120)
                Button("Clear readings", action: readout.clearAll).buttonStyle(ChipStyle()).frame(width: 120)
            }
            SettingsCard("Spacing and refresh") {
                SettingsRow("Item spacing: \(readout.spacing) pt") {
                    Slider(value: Binding(get: { Double(readout.spacing) }, set: { readout.spacing = Int($0) }),
                           in: Double(MenuBarLimits.spacing.lowerBound)...Double(MenuBarLimits.spacing.upperBound), step: 1)
                        .frame(width: 180).accessibilityLabel("Item spacing").accessibilityValue("\(readout.spacing) points")
                }
                SettingsRow("Update every \(readout.updateSeconds) s", detail: "Faster updates use more power.") {
                    Slider(value: Binding(get: { Double(readout.updateSeconds) }, set: { readout.updateSeconds = Int($0) }),
                           in: Double(MenuBarLimits.updateSeconds.lowerBound)...Double(MenuBarLimits.updateSeconds.upperBound), step: 1)
                        .frame(width: 180).accessibilityLabel("Update interval").accessibilityValue("\(readout.updateSeconds) seconds")
                }
            }
            SettingsCard("Right-click menu") {
                ForEach(RightClickAction.allCases, id: \.self) { a in
                    SettingsRow(a.title) {
                        Toggle(a.title, isOn: Binding(get: { readout.rightClick.contains(a) },
                                                      set: { if $0 { readout.rightClick.insert(a) } else { readout.rightClick.remove(a) } }))
                            .toggleStyle(.switch).labelsHidden()
                    }
                }
            }
            SettingsCard("Battery panel") {
                SettingsRow("Open panel at launch") {
                    Toggle("Open panel at launch", isOn: $popover.showOnStartup).toggleStyle(.switch).labelsHidden()
                }
                SettingsRow("Show percentage") { Toggle("Show percentage", isOn: $popover.showPercentage).toggleStyle(.switch).labelsHidden() }
                SettingsRow("Open in edit mode", detail: "Start with widget controls visible.") {
                    Toggle("Open in edit mode", isOn: $popover.openInEditMode).toggleStyle(.switch).labelsHidden()
                }
            }
        }
        .task {
            let reading = await BatteryReader.snapshot()
            guard !Task.isCancelled else { return }
            sample = reading
            loaded = true
        }
    }

    /// The chosen values as they will read in the menu bar, from one reading taken when this page opened.
    private var preview: some View {
        let parts = MenuBarItem.segments(readout.items, for: sample)
        return SettingsCard("Preview") {
            HStack(spacing: CGFloat(readout.spacing)) {
                if readout.showGlyph || parts.isEmpty { Image(systemName: MenuBarReadout.symbol(for: sample)) }
                ForEach(Array(parts.enumerated()), id: \.offset) { _, text in Text(text).monospacedDigit() }
                if sample == nil { Text(loaded ? "Battery reading unavailable" : "Reading battery…").foregroundStyle(Palette.secondary) }
            }
            .font(.system(size: 14, weight: .medium))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Menu bar preview: " + (parts.isEmpty ? "icon only" : parts.joined(separator: ", ")))
        }
    }
}
