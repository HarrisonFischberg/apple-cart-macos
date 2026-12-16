import Core
import SwiftUI

/// Settings window content: a sidebar of pages on the left, the chosen page on the right.
public struct SettingsView: View {
    let registry: FeatureRegistry
    let permissions: PermissionsModel
    let readout: ReadoutSettings
    let open: (URL) -> Void
    let login: LaunchAtLogin
    let general: GeneralActions
    let tools: SettingsTools
    let glyphStyle: GlyphStyleSettings?
    @State private var page: SettingsPage?
    @State private var query = ""
    @FocusState private var searching: Bool
    @FocusState private var focusedPage: SettingsPage?
    private let selection = SettingsSelection()

    public init(registry: FeatureRegistry, permissions: PermissionsModel, readout: ReadoutSettings, login: LaunchAtLogin,
                general: GeneralActions, tools: SettingsTools, glyphStyle: GlyphStyleSettings? = nil, initialPage: SettingsPage? = nil, open: @escaping (URL) -> Void) {
        self.login = login
        self.general = general
        self.registry = registry
        self.readout = readout
        self.permissions = permissions
        self.tools = tools
        self.glyphStyle = glyphStyle
        self.open = open
        _page = State(initialValue: initialPage.flatMap { SettingsPage(id: $0.id) } ?? SettingsSelection().load())
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 202)
            Divider()
            detail
        }
        .controlSize(.small)
        .tint(Palette.accent)
        .onChange(of: page) { _, new in if let new { selection.save(new) } }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Apple Cart", systemImage: "leaf.fill").font(.headline)
                Spacer()
                Text("\(registry.enabled.subtracting([.system]).count) on").font(.caption).foregroundStyle(Palette.secondary)
            }.padding(.horizontal, 16).padding(.top, 18)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondary)
                TextField("Search settings", text: $query).textFieldStyle(.plain).focused($searching)
                    .onSubmit {
                        if let first = SettingsSidebar.pages.first(where: { matches($0) && isSelectable($0) }) {
                            page = first
                            searching = false
                            focusedPage = first
                        }
                    }
                if !query.isEmpty {
                    Button { query = ""; searching = true } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }.padding(8).background(Palette.ground, in: RoundedRectangle(cornerRadius: 9)).padding(.horizontal, 12)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(SettingsSidebar.groups, id: \.title) { group in
                            let results = group.pages.filter { matches($0) }
                            if !results.isEmpty {
                                if group.pages.count == 1 && group.pages.first != .tool(.clipboard) && query.isEmpty {
                                    Divider().padding(.vertical, 5)
                                } else if group.pages.count > 1 {
                                    SectionLabel(group.title)
                                        .padding(.top, 7).padding(.leading, 10)
                                }
                                ForEach(results, id: \.self) { p in
                                    Button { page = p } label: {
                                        row(p).padding(.horizontal, 9).frame(minHeight: 29).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain).disabled(!isSelectable(p)).id(p)
                                    .focusable(true)
                                    .focused($focusedPage, equals: p)
                                    .onKeyPress(.upArrow) { step(from: p, by: -1) }
                                    .onKeyPress(.downArrow) { step(from: p, by: 1) }
                                    .background(page == p ? Palette.wash : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                                    .accessibilityAddTraits(page == p ? .isSelected : [])
                                }
                            }
                        }
                        if !SettingsSidebar.pages.contains(where: { matches($0) }) {
                            Text("No matching settings").foregroundStyle(Palette.secondary).padding(10)
                        }
                    }.padding(.horizontal, 10).padding(.bottom, 12)
                }
                .onAppear { if let page { proxy.scrollTo(page) } }
                .onChange(of: focusedPage) { _, target in if let target { proxy.scrollTo(target) } }
                .onChange(of: query) { _, value in if value.isEmpty, let page { proxy.scrollTo(page) } }
            }
        }.background(Palette.tile)
    }

    private func step(from current: SettingsPage, by offset: Int) -> KeyPress.Result {
        let pages = SettingsSidebar.pages.filter { matches($0) && isSelectable($0) }
        guard let i = pages.firstIndex(of: current), pages.indices.contains(i + offset) else { return .handled }
        page = pages[i + offset]
        focusedPage = page
        return .handled
    }

    private func matches(_ p: SettingsPage) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty || p.title.localizedCaseInsensitiveContains(term) { return true }
        let keywords: String = switch p {
        case .general: "startup login launch shortcut delete data automatic updates"
        case .permissions: "accessibility notifications screen recording"
        case .about: "version support privacy logs debug help"
        case .menuBar: "glyph display icon watts percentage readout readings preset refresh spacing right-click widgets edit mode advanced custom adapter temperature cycles"
        case .tool(.battery): "charge limit sailing top up discharge helper magsafe energy heat protection temperature history alerts monitor only cpu percentage"
        case .tool(.clipboard): "history clear tracking links retention ignore exclude pin paste"
        case .tool(.fanSafeMode): "manual speed helper restart sleep temperature"
        case .tool(.micMute): "microphone audio input mute unmute shortcut hotkey"
        case .tool(.mouseMover): "idle speed black screen screensaver burn-in"
        default: ""
        }
        if keywords.localizedCaseInsensitiveContains(term) { return true }
        if case .tool(let id) = p { return id.blurb.localizedCaseInsensitiveContains(term) }
        return false
    }

    private func isSelectable(_ p: SettingsPage) -> Bool {
        if case .tool(let f) = p { return registry.isAvailable(f) }
        return true
    }

    private func row(_ p: SettingsPage) -> some View {
        var on = false
        if case .tool(let f) = p { on = registry.isEnabled(f) }
        let built = isSelectable(p)
        return HStack(spacing: 6) {
            Image(systemName: p.symbol).frame(width: 18).foregroundStyle(page == p ? Palette.accent : Palette.secondary)
            Text(p.title).font(.callout).fontWeight(page == p ? .semibold : .regular).lineLimit(2)
            Spacer(minLength: 4)
            if on { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Palette.accent).accessibilityHidden(true) }
        }
        .overlay(alignment: .bottomLeading) {
            if !built { Text("Unavailable").font(.caption2).foregroundStyle(Palette.secondary).padding(.leading, 28).offset(y: 8) }
        }
        .padding(.bottom, built ? 0 : 8)
        .foregroundStyle(built ? Color.primary : Palette.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(built ? (on ? "\(p.title), on" : p.title) : "\(p.title), unavailable")
    }

    private var detail: some View {
        ScrollView {
            content(page ?? .general)
                .padding(16)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(page)
        .panelBackground()
    }

    @ViewBuilder private func content(_ p: SettingsPage) -> some View {
        switch p {
        case .general: GeneralSettingsView(login: login, actions: general)
        case .menuBar: MenuBarSettingsView(readout: readout, glyphStyle: glyphStyle, batteryEnabled: registry.isEnabled(.battery))
        case .permissions: PermissionsView(model: permissions, open: open)
        case .about: AboutSettingsView(actions: general)
        case .tool(let f): ToolSettingsPage(id: f, registry: registry, permissions: permissions, tools: tools, open: open)
        }
    }
}
