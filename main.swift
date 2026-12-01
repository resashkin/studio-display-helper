import AppKit
import ApplicationServices
import ServiceManagement

/// Menu bar app: Studio Display helper.
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var cmdPresses: [TimeInterval] = []
    private var cmdWasDown = false
    private var otherKeySinceCmd = false

    func applicationDidFinishLaunching(_ n: Notification) {
        hlog("started")
        // Only one copy (e.g. login item + manual launch).
        let me = NSRunningApplication.current
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .contains(where: { $0 != me }) { hlog("already running, exit"); exit(0) }
        // Start at login by default (first launch only); the menu toggles it.
        if !UserDefaults.standard.bool(forKey: "loginItemSet") {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: "loginItemSet")
        }
        item.button?.image = NSImage(systemSymbolName: "display", accessibilityDescription: "Studio Display Helper")
        menu.delegate = self
        item.menu = menu

        DisplayManager.shared.onChange = { [weak self] in self?.updateIcon() }
        BassCut.shared.onChange = { [weak self] in self?.updateIcon() }
        DisplayManager.shared.start()
        BassCut.shared.start()
        startCommandWatcher()
        updateIcon()
    }

    func applicationWillTerminate(_ n: Notification) {
        BassCut.shared.stop()
        // Never leave the laptop dark when the helper quits without an external screen.
        if !DisplayManager.shared.hasExternal && !DisplayManager.shared.builtinEnabled { DisplayManager.shared.userSetBuiltin(true) }
    }

    private func updateIcon() {
        let eq = BassCut.shared.state == .running
        item.button?.image = NSImage(systemSymbolName: eq ? "display.and.arrow.down" : "display",
                                     accessibilityDescription: "Studio Display Helper")
        if BassCut.shared.state == .failed {
            item.button?.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        }
    }

    // MARK: ⌘ pressed 5 times in a row → built-in screen on

    private func startCommandWatcher() {
        let trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        hlog("accessibility trusted: \(trusted)")
        // Without Accessibility macOS still delivers ⌘ itself but hides the other keys, so ⌘C/⌘V/⌘Tab
        // would look like bare ⌘ presses. Only watch once access is granted.
        if trusted { installKeyMonitors(); return }
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] t in
            guard AXIsProcessTrusted() else { return }
            t.invalidate(); hlog("accessibility granted"); self?.installKeyMonitors()
        }
    }

    private func installKeyMonitors() {
        NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] e in self?.handle(e) }
        NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] e in self?.handle(e); return e }
    }

    private var cmdDownAt: TimeInterval = 0

    private func handle(_ e: NSEvent) {
        if e.type == .keyDown { cmdPresses.removeAll(); otherKeySinceCmd = true; return }
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmdDown = flags.contains(.command)
        let onlyCmd = flags.subtracting([.command, .capsLock, .function, .numericPad]).isEmpty
        if cmdDown && !cmdWasDown {
            otherKeySinceCmd = !onlyCmd
            cmdDownAt = e.timestamp
        } else if !cmdDown && cmdWasDown {
            let now = e.timestamp
            // A deliberate tap: short (<0.35 s) and close to the previous one (<0.6 s).
            if !otherKeySinceCmd && now - cmdDownAt < 0.35 {
                if let last = cmdPresses.last, now - last > 0.6 { cmdPresses.removeAll() }
                cmdPresses.append(now)
                if cmdPresses.count >= 5 {
                    cmdPresses.removeAll()
                    hlog("⌘×5 → built-in on")
                    DisplayManager.shared.userSetBuiltin(true)
                }
            } else { cmdPresses.removeAll() }
        } else if !onlyCmd { otherKeySinceCmd = true }
        cmdWasDown = cmdDown
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let d = DisplayManager.shared, eq = BassCut.shared, kb = KeyboardLight.shared

        menu.addItem(header(L("Displays", "Дисплеи")))
        menu.addItem(info(L("External: ", "Внешний: ") + d.externalName))
        menu.addItem(info(L("Built-in screen: ", "Экран MacBook: ") + (d.builtinEnabled ? L("on", "включён") : L("off", "выключен"))))
        if d.builtinEnabled {
            if d.hasExternal { menu.addItem(action(L("Turn Built-in Screen Off", "Выключить экран MacBook"), #selector(builtinOff))) }
        } else {
            menu.addItem(action(L("Turn Built-in Screen On  (or ⌘ ×5)", "Включить экран MacBook  (или ⌘ ×5)"), #selector(builtinOn)))
        }
        menu.addItem(toggle(L("Turn off built-in screen when external is connected", "Гасить экран MacBook при внешнем дисплее"), d.autoDisable, #selector(toggleAuto)))
        menu.addItem(toggle(L("Keep keyboard backlight on", "Не гасить подсветку клавиатуры"), kb.keepOn, #selector(toggleKeyboard)))
        if !AXIsProcessTrusted() {
            menu.addItem(action(L("⚠︎ Grant Accessibility access for ⌘ ×5…", "⚠︎ Дать доступ «Универсальный доступ» для ⌘ ×5…"), #selector(openAccessibility)))
        }

        menu.addItem(.separator())
        menu.addItem(header(L("Studio Display Speakers", "Звук Studio Display")))
        menu.addItem(toggle(L("Cut bass", "Срезать басы"), eq.enabled, #selector(toggleEQ)))
        let st: String
        switch eq.state {
        case .off: st = L("off", "выключен")
        case .running: st = L("active", "работает")
        case .waiting: st = L("waiting for Studio Display Speakers", "ждёт Studio Display Speakers")
        case .failed: st = L("error — see log", "ошибка — см. лог")
        }
        menu.addItem(info(L("Status: ", "Статус: ") + st))
        menu.addItem(sliderItem())
        if eq.state == .failed {
            menu.addItem(action(L("⚠︎ Open System Audio Recording settings…", "⚠︎ Открыть доступ «Запись звука»…"), #selector(openAudioPrivacy)))
        }

        menu.addItem(.separator())
        menu.addItem(toggle(L("Open at Login", "Открывать при входе"), SMAppService.mainApp.status == .enabled, #selector(toggleLogin)))
        menu.addItem(action(L("Open Log", "Открыть лог"), #selector(openLog)))
        menu.addItem(NSMenuItem(title: L("Quit", "Выйти"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func header(_ t: String) -> NSMenuItem {
        if #available(macOS 14.0, *) { return NSMenuItem.sectionHeader(title: t) }
        return info(t)
    }
    private func info(_ t: String) -> NSMenuItem { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.isEnabled = false; return i }
    private func action(_ t: String, _ s: Selector) -> NSMenuItem { let i = NSMenuItem(title: t, action: s, keyEquivalent: ""); i.target = self; return i }
    private func toggle(_ t: String, _ on: Bool, _ s: Selector) -> NSMenuItem { let i = action(t, s); i.state = on ? .on : .off; return i }

    private var sliderLabel: NSTextField?
    private func sliderItem() -> NSMenuItem {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 30))
        let label = NSTextField(labelWithString: String(format: L("Bass: %.0f dB", "Бас: %.0f dB"), BassCut.shared.gainDB))
        label.frame = NSRect(x: 20, y: 6, width: 80, height: 18)
        label.font = .menuFont(ofSize: 0)
        let s = NSSlider(value: BassCut.shared.gainDB, minValue: -24, maxValue: 0, target: self, action: #selector(sliderMoved(_:)))
        s.frame = NSRect(x: 100, y: 4, width: 165, height: 22)
        s.isContinuous = true
        v.addSubview(label); v.addSubview(s)
        sliderLabel = label
        let i = NSMenuItem(); i.view = v
        return i
    }

    @objc private func sliderMoved(_ s: NSSlider) {
        let v = s.doubleValue.rounded()
        BassCut.shared.gainDB = v
        sliderLabel?.stringValue = String(format: L("Bass: %.0f dB", "Бас: %.0f dB"), v)
    }
    @objc private func builtinOn() { DisplayManager.shared.userSetBuiltin(true) }
    @objc private func builtinOff() { DisplayManager.shared.userSetBuiltin(false) }
    @objc private func toggleAuto() { DisplayManager.shared.autoDisable.toggle() }
    @objc private func toggleKeyboard() { KeyboardLight.shared.keepOn.toggle() }
    @objc private func toggleEQ() { BassCut.shared.enabled.toggle() }
    @objc private func toggleLogin() {
        if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }
        else { try? SMAppService.mainApp.register() }
    }
    @objc private func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc private func openAudioPrivacy() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
    }
    @objc private func openLog() {
        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/studio_display_helper.log"))
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
signal(SIGTERM, SIG_IGN)
let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
sigterm.setEventHandler { NSApp.terminate(nil) }
sigterm.resume()
app.run()
