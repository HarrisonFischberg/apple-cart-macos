import AppKit
import Core
import UI
import Observation
import os

/// Keeps the menu bar icon and text current. Holds the battery sampler only while the Battery tool is on
/// and a text readout is chosen; otherwise the icon is static and nothing samples.
@MainActor
final class StatusReadout {
    private let item: NSStatusItem?
    private let button: NSStatusBarButton?
    private let sampler: BatterySampler
    private let registry: FeatureRegistry
    private let settings: ReadoutSettings
    private let glyphStyle: GlyphStyleSettings
    private var holding = false
    private struct Presentation: Equatable {
        let parts: [String]
        let glyph: BatteryGlyph?
        let style: MenuBarGlyphStyle
        let spacing: Int
    }
    private var presented: Presentation?
    private var lastRender: Date?
    private var lastItems = Set<MenuBarItem>()
    private var lastInterval = 0
    private var lastBadge: BatteryBadge?
    /// Space left on each side of the item's content.
    /// Off the button's fitting width: its own padding is about 3 pt a side.
    private static let trim: CGFloat = 4

    init(item: NSStatusItem? = nil, button: NSStatusBarButton?, sampler: BatterySampler, registry: FeatureRegistry, settings: ReadoutSettings, glyphStyle: GlyphStyleSettings) {
        self.item = item
        self.button = button
        self.sampler = sampler
        self.registry = registry
        self.settings = settings
        self.glyphStyle = glyphStyle
        track()
    }

    private func track() {
        let wanted = withObservationTracking {
            let on = registry.isEnabled(.battery) && !settings.items.isEmpty
            if on { _ = sampler.latest }
            _ = settings.spacing
            _ = settings.showGlyph
            sampler.interval = .seconds(settings.updateSeconds)
            _ = glyphStyle.style
            return on
        } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
        if wanted != holding {
            holding = wanted
            wanted ? sampler.hold("menuBar") : sampler.release("menuBar")
        }
        let reading = wanted ? sampler.latest : nil
        // Percent text first, then the battery glyph (the glyph carries the plug / bolt / pause state).
        let parts = MenuBarItem.segments(settings.items, for: reading)
        let glyph = reading == nil ? BatteryGlyph(level: 0.75, badge: .none) : MenuBarReadout.glyph(for: reading)
        let display = Presentation(parts: parts, glyph: settings.showGlyph || parts.isEmpty ? glyph : nil,
                                   style: glyphStyle.style, spacing: settings.spacing)
        // A fresh timestamp need not trigger a new image, text layout and menu bar resize.
        // The protection loop may read faster than the menu preference. Still show
        // plug, charge and settings changes at once.
        let now = Date()
        let badge = reading == nil ? nil : glyph.badge
        let settingsChanged = settings.items != lastItems || settings.updateSeconds != lastInterval
            || display.spacing != presented?.spacing || display.style != presented?.style
            || (display.glyph == nil) != (presented?.glyph == nil)
        if !settingsChanged, badge == lastBadge, let lastRender,
           settings.updateSeconds > 5, abs(now.timeIntervalSince(lastRender)) < Double(settings.updateSeconds) { return }
        lastItems = settings.items
        lastInterval = settings.updateSeconds
        lastBadge = badge
        guard display != presented else { return }
        lastRender = now
        presented = display
        button?.image = display.glyph.map { BatteryGlyphImage.make($0, style: display.style) }
        BatterySampler.log.debug("status icon updated plugged=\(reading?.isPluggedIn ?? false)")
        // The item spacing is a kern on the gap between values, and between the text and the icon.
        // The text is a touch smaller than the system size so the larger battery leads.
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        // A zero-width space carries the kern, so spacing 0 is really 0 (a normal space adds about 3 pt of its own).
        let gap = NSAttributedString(string: "\u{200B}", attributes: [.kern: CGFloat(settings.spacing), .font: font])
        let title = NSMutableAttributedString()
        for (i, part) in parts.enumerated() {
            if i > 0 { title.append(gap) }
            title.append(NSAttributedString(string: part, attributes: [.font: font]))
        }
        if !parts.isEmpty && button?.image != nil { title.append(gap) }
        button?.attributedTitle = title
        button?.imagePosition = parts.isEmpty ? .imageOnly : button?.image == nil ? .noImage : .imageTrailing
        // Outside margins belong to AppKit. Reserve the actual text, glyph and native image gap here
        // so a tighter menu bar never truncates the percentage.
        if let button, let item {
            let content = ceil(title.size().width + (button.image?.size.width ?? 0))
            item.length = max(ceil(button.fittingSize.width) - Self.trim, content + 2)
        }
    }
}
