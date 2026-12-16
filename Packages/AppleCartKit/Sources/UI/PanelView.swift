import Core
import SwiftUI

extension FeatureID {
    var symbol: String {
        switch self {
        case .battery: "battery.75percent"
        case .system: "cpu"
        case .keepAwake: "cup.and.saucer"
        case .clipboard: "doc.on.clipboard"
        case .copyText: "text.viewfinder"
        case .micMute: "mic.slash"
        case .volumeGuard: "speaker.wave.2"
        case .fanSafeMode: "fan"
        case .cleaningMode: "keyboard"
        case .notifications: "bell"
        case .mouseMover: "cursorarrow.motionlines"
        }
    }
}

/// Resizable panel with a tool strip above the active tool.
public struct PanelView: View {
    /// The normal size, and the smallest the window can be resized to.
    public static let size = CGSize(width: 380, height: 540)
    public static let appName = "Apple Cart"

    let launcher: LauncherModel
    let panel: PanelModel
    let openSettings: () -> Void
    let collapse: () -> Void
    let quit: () -> Void
    let resizeChanged: (_ fromLeft: Bool) -> Void
    let resizeEnded: () -> Void
    let toolView: (FeatureID) -> AnyView?
    let firstRun: FirstRunModel?
    let readout: ReadoutSettings?
    let chargeLimit: ChargeLimitSettings?
    let chargeLimiter: ChargeLimiter?

    @State private var hovered: FeatureID?
    @State private var hoveredGrip: HorizontalEdge?
    @Environment(\.layoutDirection) private var layoutDirection
    @FocusState private var focused: FeatureID?

    public init(launcher: LauncherModel, panel: PanelModel,
                openSettings: @escaping () -> Void, collapse: @escaping () -> Void, quit: @escaping () -> Void,
                resizeChanged: @escaping (_ fromLeft: Bool) -> Void = { _ in }, resizeEnded: @escaping () -> Void = {},
                toolView: @escaping (FeatureID) -> AnyView? = { _ in nil },
                firstRun: FirstRunModel? = nil, readout: ReadoutSettings? = nil,
                chargeLimit: ChargeLimitSettings? = nil, chargeLimiter: ChargeLimiter? = nil) {
        self.chargeLimit = chargeLimit
        self.chargeLimiter = chargeLimiter
        self.firstRun = firstRun
        self.readout = readout
        self.launcher = launcher
        self.panel = panel
        self.openSettings = openSettings
        self.collapse = collapse
        self.quit = quit
        self.resizeChanged = resizeChanged
        self.resizeEnded = resizeEnded
        self.toolView = toolView
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public var body: some View {
        let tiles = launcher.allTiles
        let setup = firstRun?.isDone == false && readout != nil
        VStack(spacing: 0) {
            brandBar
            if let firstRun, let readout, setup {
                FirstRunView(model: firstRun, readout: readout, openSettings: openSettings)
            } else if tiles.isEmpty {
                EmptyLauncher(hiddenCount: launcher.hiddenCount, openSettings: openSettings, showHidden: launcher.showAllHidden)
            } else {
                strip(tiles)
                toolTitle(tiles)
                if let route = panel.route {
                    if panel.isOpen, route == .battery, let chargeLimit {
                        ChargeHeader(settings: chargeLimit, limiter: chargeLimiter)
                    }
                    if let content = toolView(route) {
                        content.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ContentUnavailableView {
                            Label(route.title, systemImage: route.symbol)
                        } description: {
                            Text("This tool is unavailable. Check its settings and permissions.")
                        } actions: { Button("Settings", action: openSettings) }
                    }
                } else { Spacer() }
            }
        }
        .tint(Palette.accent)
        .frame(minWidth: Self.size.width, maxWidth: .infinity, minHeight: Self.size.height, maxHeight: .infinity)
        .panelBackground()
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.12)).allowsHitTesting(false))
        .onChange(of: launcher.allTiles, initial: true) { _, visible in panel.reconcile(visible) }
        .onExitCommand { collapse() }
        .overlay(alignment: .bottomLeading) { resizeGrip(.leading) }
        .overlay(alignment: .bottomTrailing) { resizeGrip(.trailing) }
    }

    /// Either corner works even when the menu bar item is against a screen edge.
    private func resizeGrip(_ edge: HorizontalEdge) -> some View {
        let fromLeft = (edge == .leading) == (layoutDirection == .leftToRight)
        return Image(systemName: "line.3.horizontal")
            .font(.system(size: 13, weight: .bold))
            .rotationEffect(.degrees(fromLeft ? 45 : -45))
            .foregroundStyle(hoveredGrip == edge ? Palette.accent : Palette.secondary)
            .frame(width: 36, height: 32).contentShape(Rectangle())
            .pointerStyle(.frameResize(position: edge == .leading ? .bottomLeading : .bottomTrailing))
            .onHover { inside in
                if inside { hoveredGrip = edge }
                else if hoveredGrip == edge { hoveredGrip = nil }
            }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { _ in resizeChanged(fromLeft) }
                .onEnded { _ in resizeEnded() })
            .help("Drag to resize the panel")
            .accessibilityLabel("Resize the panel")
            .accessibilityHint("Drag to change the size. The size is remembered.")
    }

    /// Edit sits in the section header, not inside the card. Reset appears while editing.
    private var batteryEditButtons: some View {
        let widgets = BatteryWidgetSettings.shared
        return HStack(spacing: 14) {
            if widgets.editing { Button("Reset") { widgets.update { $0.reset() } }.buttonStyle(.plain).foregroundStyle(Palette.accent) }
            Button {
                withAnimation(reduceMotion ? nil : .spring(duration: 0.25)) { widgets.editing.toggle() }
            } label: {
                if widgets.editing { Text("Done") }
                else { Image(systemName: "slider.horizontal.3").frame(width: 32, height: 32).contentShape(Rectangle()) }
            }
                .help(widgets.editing ? "Done editing widgets" : "Edit widgets")
                .buttonStyle(.plain).foregroundStyle(Palette.accent)
                .accessibilityLabel(widgets.editing ? "Done editing widgets" : "Edit widgets")
        }
        .font(.callout.weight(.medium))
        .frame(minHeight: 32)
    }

    private var brandBar: some View {
        ZStack {
            Image(systemName: "leaf.fill")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.primary)
                .accessibilityLabel(Self.appName)
            HStack {
                if launcher.hiddenCount > 0 {
                    Button(action: launcher.showAllHidden) { Image(systemName: "eye.slash").frame(width: 32, height: 36) }
                        .buttonStyle(.plain).help("Restore hidden tools").accessibilityLabel("Restore hidden tools")
                }
                Spacer()
                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Settings").accessibilityLabel("Open Settings")
                .contextMenu {
                    Button("Settings…", action: openSettings)
                    Button("Close panel", action: collapse)
                    Divider()
                    Button("Quit Apple Cart", action: quit)
                }
            }
            .foregroundStyle(Palette.secondary)
        }
        .padding(.horizontal, 12).frame(height: 46)
    }

    private func toolTitle(_ tiles: [FeatureID]) -> some View {
        HStack {
            if let route = panel.route, tiles.contains(route) {
                Menu {
                    ForEach(tiles, id: \.self) { id in
                        Button { panel.open(id) } label: { Label(id.title, systemImage: id.symbol) }
                    }
                    Divider()
                    if launcher.hiddenCount > 0 {
                        Button("Show hidden tools (\(launcher.hiddenCount))", action: launcher.showAllHidden)
                    }
                    Button("Add tools…", action: openSettings)
                } label: {
                    HStack(spacing: 8) {
                        SectionLabel(route.title).lineLimit(1).minimumScaleFactor(0.85)
                        Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(Palette.secondary)
                    }
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .accessibilityHint("Switch tools or restore hidden tools")
                Spacer()
                if route == .battery { batteryEditButtons }
            }
        }
        .padding(.leading, 16).padding(.trailing, 12).frame(height: 32).padding(.top, 4)
    }

    private func strip(_ tiles: [FeatureID]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(tiles, id: \.self) { id in
                        Button { panel.open(id) } label: {
                            Image(systemName: id.symbol)
                                .font(.system(size: 13, weight: panel.route == id ? .semibold : .regular))
                                .frame(width: 30, height: 30)
                                .foregroundStyle(panel.route == id ? Palette.accent : Palette.secondary)
                                .background(panel.route == id ? Palette.wash : (hovered == id ? Palette.raised : .clear),
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .frame(height: 38).containerRelativeFrame(.horizontal) { width, _ in max(35, min(52, width / CGFloat(tiles.count + 1))) }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in
                            if inside { hovered = id }
                            else if hovered == id { hovered = nil }
                        }
                        .id(id)
                        .focused($focused, equals: id)
                        .onKeyPress(.leftArrow) { step(id, -1, tiles) }
                        .onKeyPress(.rightArrow) { step(id, 1, tiles) }
                        .help(id.title)
                        .accessibilityLabel(id.title)
                        .accessibilityAddTraits(panel.route == id ? [.isButton, .isSelected] : .isButton)
                        .draggable(id.rawValue)
                        .dropDestination(for: String.self) { items, _ in
                            guard let raw = items.first, let dragged = FeatureID(rawValue: raw) else { return false }
                            launcher.move(dragged, before: id)
                            return true
                        }
                        .contextMenu {
                            Button("Hide from the strip") { launcher.hide(id) }
                        }
                    }
                    Button(action: openSettings) {
                        Image(systemName: "plus").font(.system(size: 15))
                            .frame(height: 38).containerRelativeFrame(.horizontal) { width, _ in max(35, min(52, width / CGFloat(tiles.count + 1))) }.foregroundStyle(Palette.secondary).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Add tools")
                    .accessibilityLabel("Add tools")
                }
            }
            .onChange(of: panel.route, initial: true) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .panelSurface()
            .padding(.horizontal, 14)
        }
    }

    private func step(_ id: FeatureID, _ by: Int, _ tiles: [FeatureID]) -> KeyPress.Result {
        guard let i = tiles.firstIndex(of: id), tiles.indices.contains(i + by) else { return .handled }
        focused = tiles[i + by]
        panel.open(tiles[i + by])
        return .handled
    }

}

struct EmptyLauncher: View {
    let hiddenCount: Int
    let openSettings: () -> Void
    let showHidden: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            ToolEmblem(symbol: hiddenCount > 0 ? "eye.slash" : "plus")
            Text(hiddenCount > 0 ? "All tools are hidden" : "Add your first tool")
                .font(.title2.bold())
            Text(hiddenCount > 0 ? "Hidden tools are still running." : "Choose a tool in Settings and switch it on. It will appear here in your menu bar.")
                .foregroundStyle(Palette.secondary).multilineTextAlignment(.center)
            Button(hiddenCount > 0 ? "Show hidden tools (\(hiddenCount))" : "Choose tools", action: hiddenCount > 0 ? showHidden : openSettings)
                .buttonStyle(ChipStyle(selected: true)).frame(width: 190).padding(.top, 6)
        }
        .padding(36).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
