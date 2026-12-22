import AppKit
import Carbon.HIToolbox
import Core
import SwiftUI
import UI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var panelController: PanelController?
    private var dataErased = false // after Delete all data, quitting must not write anything back
    private let store = UserDefaultsSettingsStore()
    private lazy var registry: FeatureRegistry = {
        let r = FeatureRegistry(store: store)
        r.register(.battery) { [chargeLimiter, battery, ledRunner] in BatteryTool(limiter: chargeLimiter, battery: battery, led: ledRunner) }
        r.register(.system) { OnDemandTool() }
        r.register(.keepAwake) { [keepAwake] in KeepAwakeTool(keepAwake) }
        r.register(.micMute) { [micMute, micShortcut, hotKeys, toast] in
            MicMuteTool(mic: micMute, shortcut: micShortcut, keys: hotKeys, toast: toast)
        }
        r.register(.volumeGuard) { [volumeGuard] in volumeGuard }
        r.register(.clipboard) { [clipboard, hotKeys] in ClipboardTool(clipboard, keys: hotKeys) }
        r.register(.copyText) { [screenReader, hotKeys] in ScreenReadTool(screenReader, keys: hotKeys, id: 2, key: kVK_ANSI_T) }
        r.register(.cleaningMode) { OnDemandTool() }
        r.register(.fanSafeMode) { [weak self, fanRunner] in
            FanTool(runner: fanRunner) { [weak self] in
                guard let panel = self?.panelController, panel.isShown else { return false }
                return panel.panel.route == .fanSafeMode
            }
        }
        r.register(.mouseMover) { [mouseMover] in MouseMoverTool(mouseMover) }
        return r
    }()
    private let battery = BatterySampler()
    private let chargeLimit = ChargeLimitSettings()
    private let chargeController: ChargeController = HelperChargeController()
    /// The single writer to the root helper. Holds at 80% and up go through macOS's own charge limit instead of a charger cut,
    /// so the Mac stays on the charger and the display does not dim.
    private lazy var chargeLimiter = ChargeLimiter(settings: chargeLimit, controller: chargeController, native: PowerUINativeChargeLimit())
    private let fanController: FanController = HelperFanController()
    /// The single writer of fan commands.
    private lazy var fanRunner = FanRunner(settings: FanSettings(), controller: fanController)
    private let ledController: LEDController = HelperLEDController()
    /// The single writer of MagSafe light commands; follows the charge limiter.
    private lazy var ledRunner = LEDRunner(settings: chargeLimit, limiter: chargeLimiter, controller: ledController)
    private let systemSampler = SystemSampler()
    // A fresh ChargeLimitSettings reads the saved limit (and Top Up) every check, so it is never stale.
    private let keepAwake = KeepAwake(chargeLimit: { ChargeLimitSettings().effectiveLimit })
    private let micMute = MicMute()
    private let micShortcut = MicShortcut()
    private let volumeGuard = VolumeGuard(audio: CoreAudioOutput(),
                                          maxPercent: { UserDefaults.standard.object(forKey: "volumeGuard.max") as? Int ?? 70 })
    private let updater = Updater()
    private let launchAtLogin = LaunchAtLogin(item: SMLoginItem())
    /// Provisional until the public name and support inbox are chosen (launch blockers).
    private static let supportAddress = "support@rarecreatures.app"
    private let hotKeys = HotKeyCenter()
    private let toast = Toast()
    private lazy var screenReader = ScreenReader(picker: RegionPicker(), capturer: ScreenCapturer(), pasteboard: SystemPasteboard(),
                                                 toast: { [toast] in toast.show($0) })
    private lazy var clipboard = ClipboardHistory(
        pasteboard: SystemPasteboard(),
        folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Apple Cart/Clipboard"))
    private let cleaningMode = CleaningMode(blocker: EventTapBlocker())
    private let cleaningOverlay = BlackoutOverlay()
    private let mouseMover = MouseMover(driver: QuartzPointer())
    private let blackout = BlackoutOverlay()
    private lazy var readoutSettings = ReadoutSettings(store: store)
    let glyphStyle = GlyphStyleSettings()
    private var statusReadout: StatusReadout?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // "Keep the display on too" applies to a running Keep awake session at once, not only to the next one.
        // Mouse mover settings (idle start, black screen) also apply at once.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [keepAwake, mouseMover] _ in
            MainActor.assumeIsolated { keepAwake.setKeepDisplayOn(KeepAwakeOptions.storedKeepDisplayOn()); mouseMover.settingsChanged() }
        }
        // Process-local fallback. Respect explicit system preferences and never write global defaults.
        // AppKit versions that ignore this hint retain their standard outside margins.
        UserDefaults.standard.register(defaults: ["NSStatusItemSpacing": 4])
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: MenuBarReadout.symbol(for: nil), accessibilityDescription: "Apple Cart")
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
        chargeLimiter.fans = fanRunner
        chargeLimiter.light = ledRunner
        chargeLimiter.checkGauging = { await GaugingCheck.recent() }
        chargeLimiter.onWarning = { [toast] message in toast.show("Battery · " + message) }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [mouseMover, chargeLimiter] _ in
            MainActor.assumeIsolated { chargeLimiter.systemWillSleep(); mouseMover.stop(reason: "Stopped when the Mac went to sleep") }
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // The helper put the charger back on before sleep; check it and watch that charging resumes.
                if let limiter = self?.chargeLimiter { Task { await limiter.systemDidWake() } }
                // The helper gave the fans to macOS before sleep; they stay there unless Resume is on.
                if let fans = self?.fanRunner { Task { await fans.systemDidWake() } }
                // The helper handed the light back before sleep; force it again if the setting wants it.
                if let led = self?.ledRunner { Task { await led.systemDidWake() } }
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [clipboard, mouseMover] _ in
            MainActor.assumeIsolated {
                clipboard.screenLocked()
                mouseMover.stop(reason: "Stopped when the screen locked")
            }
        }
        cleaningMode.onChange = { [weak self] on in
            guard let self else { return }
            if on { self.panelController?.close(); self.cleaningOverlay.show(mode: self.cleaningMode) } else { self.cleaningOverlay.hide() }
        }
        mouseMover.onBlackoutChange = { [blackout] on in if on { blackout.show() } else { blackout.hide() } }
        defer { if UserDefaults.standard.bool(forKey: BatteryWidgetSettings.startupKey) { panelController?.toggle() } }
        statusReadout = StatusReadout(item: item, button: item.button, sampler: battery, registry: registry, settings: readoutSettings, glyphStyle: glyphStyle)
        panelController = PanelController(registry: registry, store: store, anchor: item.button,
                                          openSettings: { [weak self] in self?.openSettings() },
                                          firstRun: FirstRunModel(store: store), readout: readoutSettings,
                                          chargeLimit: chargeLimit, chargeLimiter: chargeLimiter,
                                          toolView: { [weak self, battery, chargeLimit, chargeLimiter, ledRunner, fanRunner, systemSampler, keepAwake, volumeGuard, micMute, micShortcut, cleaningMode, mouseMover, clipboard, screenReader] id, panel in
            switch id {
            case .battery: AnyView(BatteryView(sampler: battery, active: panel.isOpen && panel.route == .battery, limiter: chargeLimiter, chargeLimit: chargeLimit, led: ledRunner))
            case .system: AnyView(SystemView(sampler: systemSampler, active: panel.isOpen && panel.route == .system))
            case .fanSafeMode: AnyView(FanSpeedView(runner: fanRunner).task {
                // Populate the tab immediately when returning from a long idle period.
                await fanRunner.refreshDisplay(using: FanTool.sample)
            })
            case .keepAwake: AnyView(KeepAwakeView(keepAwake: keepAwake))
            case .micMute: AnyView(MicMuteView(mic: micMute, shortcut: micShortcut))
            case .volumeGuard: AnyView(VolumeGuardView(guardTool: volumeGuard))
            case .cleaningMode: AnyView(CleaningModeView(mode: cleaningMode, openAccessibility: { if !requestAccessibility() { NSWorkspace.shared.open(Permission.accessibility.settingsURL) } }))
            case .mouseMover: AnyView(MouseMoverView(mover: mouseMover, start: { [weak self] in self?.panelController?.close(); mouseMover.startSoon() }))
            case .clipboard: AnyView(ClipboardView(history: clipboard, close: { [weak self] in self?.panelController?.close() }))
            case .copyText: AnyView(ScreenReadView(reader: screenReader, start: { [weak self] in self?.panelController?.close(); Task { await self?.screenReader.run() } },
                                                   openSettings: { NSWorkspace.shared.open(Permission.screenRecording.settingsURL) }))
            default: nil
            }
        })
    }

    @objc private func statusItemClicked() {
        guard let item = statusItem else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            panelController?.close()
            let menu = NSMenu()
            menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
            let extra = readoutSettings.rightClick
            if updater.isConfigured && extra.contains(.checkForUpdates) { menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self }
            if extra.contains(.copyStatus) { menu.addItem(withTitle: RightClickAction.copyStatus.title, action: #selector(copyBatteryStatus), keyEquivalent: "").target = self }
            if extra.contains(.openMacBatterySettings) { menu.addItem(withTitle: RightClickAction.openMacBatterySettings.title, action: #selector(openMacBatterySettings), keyEquivalent: "").target = self }
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit Apple Cart", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil // keep left click as the panel toggle
        } else {
            panelController?.toggle()
        }
    }

    @objc private func copyBatteryStatus() {
        let change = NSPasteboard.general.changeCount
        Task {
            guard let r = await BatteryReader.snapshot(), NSPasteboard.general.changeCount == change else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("\(r.percent)%, \(r.stateText.lowercased())", forType: .string)
        }
    }

    @objc private func openMacBatterySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    @objc private func checkForUpdates() { updater.checkForUpdates() }

    /// Put the charger back on and the fans and light back to macOS before quitting instead of waiting for the helper's lease to run out.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if dataErased { return .terminateNow } // deleteAllData already shut both down
        clipboard.stop()
        Task {
            await chargeLimiter.shutdown()
            await fanRunner.shutdown()
            await ledRunner.shutdown()
            await clipboard.flush()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func sendDebugLogs() {
        Task {
            let checker = SystemPermissionChecker()
            var perms: [String: String] = [:]
            for p in Permission.allCases { perms[p.title] = await checker.status(of: p) == .granted ? "granted" : "not granted" }
            let info = Bundle.main.infoDictionary
            var size = 0; sysctlbyname("hw.model", nil, &size, nil, 0)
            var model = [CChar](repeating: 0, count: max(size, 1)); sysctlbyname("hw.model", &model, &size, nil, 0)
            let report = DebugReport(appVersion: info?["CFBundleShortVersionString"] as? String ?? "?", build: info?["CFBundleVersion"] as? String ?? "?",
                                     macOS: ProcessInfo.processInfo.operatingSystemVersionString, model: String(decoding: model.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self),
                                     enabledTools: registry.enabled.map(\.title), permissions: perms)
            if let url = report.mailto(Self.supportAddress) { NSWorkspace.shared.open(url) }
        }
    }

    private func deleteAllData() {
        let alert = NSAlert()
        alert.messageText = "Delete all Apple Cart data?"
        alert.informativeText = "This removes every setting and saved item, such as clipboard history and battery history, from this Mac. It cannot be undone, and Apple Cart will quit. The helper stays installed until you remove it in Settings."
        alert.addButton(withTitle: "Delete and Quit"); alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .critical
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        for id in registry.enabled { registry.setEnabled(false, for: id) } // stop every tool first so nothing rewrites its data
        Task {
            await chargeLimiter.shutdown() // charger back to normal (resetAll) before the data goes
            await fanRunner.shutdown() // fans back to macOS
            await ledRunner.shutdown() // light back to macOS
            await clipboard.flush()
            settingsWindow?.setFrameAutosaveName("") // or the window frame is written back into the erased preferences
            let fm = FileManager.default
            let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Apple Cart")
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(Bundle.main.bundleIdentifier ?? "app.rarecreatures.applecart")
            AppDataEraser(defaultsDomain: Bundle.main.bundleIdentifier ?? "app.rarecreatures.applecart", folders: [support, caches]).eraseAll()
            dataErased = true
            NSApp.terminate(nil)
        }
    }

    // A retained hosting view continues evaluating its dashboard and Charts after close.
    // SettingsSelection and the autosaved frame restore the last page and position.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        window.contentView = nil
        settingsWindow = nil
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 780, height: 540),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false)
            window.title = "Apple Cart Settings"
            window.contentMinSize = NSSize(width: 680, height: 460)
            window.contentView = NSHostingView(rootView: SettingsView(
                registry: registry,
                permissions: PermissionsModel(checker: SystemPermissionChecker(), registry: registry),
                readout: readoutSettings,
                login: launchAtLogin,
                general: GeneralActions(updatesConfigured: updater.isConfigured, checkForUpdates: { [updater] in updater.checkForUpdates() },
                                        automaticChecks: { [updater] in updater.automaticChecks }, setAutomaticChecks: { [updater] in updater.automaticChecks = $0 },
                                        sendDebugLogs: { [weak self] in self?.sendDebugLogs() }, deleteAllData: { [weak self] in self?.deleteAllData() }),
                tools: SettingsTools(clipboard: clipboard, micShortcut: micShortcut,
                                     chargeLimit: chargeLimit, chargeLimiter: chargeLimiter, fanRunner: fanRunner, ledRunner: ledRunner,
                                     chargeHelper: ChargeHelperActions(
                                        install: { await ChargeHelperInstaller.install() },
                                        repair: { await ChargeHelperInstaller.repair() },
                                        remove: { [chargeController, fanController, ledController] in
                                            await ChargeHelperInstaller.remove(controller: chargeController, fans: fanController, led: ledController)
                                        },
                                        openLoginItems: { ChargeHelperInstaller.openLoginItems() }),
                                     battery: battery),
                glyphStyle: glyphStyle,
                open: { NSWorkspace.shared.open($0) }))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("AppleCartSettings") // remembers size and place between launches
            settingsWindow = window
        }
        NSApp.activate()
        if settingsWindow?.isMiniaturized == true { settingsWindow?.deminiaturize(nil) }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
