import AppKit
import CoreGraphics

// Private CoreGraphics call (used by Lunar too): turns a display fully off/on, as if unplugged.
@_silgen_name("CGSConfigureDisplayEnabled")
private func CGSConfigureDisplayEnabled(_ config: CGDisplayConfigRef, _ display: CGDirectDisplayID, _ enabled: Bool) -> CGError

/// Watches displays. When an external display is connected it switches the MacBook's
/// built-in screen off; when the external one goes away it switches the built-in back on.
final class DisplayManager {
    static let shared = DisplayManager()

    var onChange: (() -> Void)?
    /// Set when the user turned the built-in screen on by hand (menu or ⌘×5) while the
    /// external display is connected; auto mode then leaves it on until the external reconnects.
    private(set) var userKeepsBuiltinOn = false
    private var hadExternal = false
    private var pending: DispatchWorkItem?

    var autoDisable: Bool {
        get { UserDefaults.standard.object(forKey: "autoDisableBuiltin") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoDisableBuiltin"); evaluate() }
    }

    /// The built-in display's ID, remembered while it is visible (it vanishes from the list once disabled).
    private var builtinID: CGDirectDisplayID {
        get { CGDirectDisplayID(UserDefaults.standard.integer(forKey: "builtinDisplayID").nonZero ?? 1) }
        set { UserDefaults.standard.set(Int(newValue), forKey: "builtinDisplayID") }
    }

    private func onlineDisplays() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &count)
        return Array(ids.prefix(Int(count)))
    }

    /// External displays that are really alive. A powered-off Studio Display lingers in the
    /// CoreGraphics list for a long time, but its USB speakers vanish at once — use them as the signal.
    var externalDisplays: [CGDirectDisplayID] {
        let speakers = BassCut.shared.studioSpeakersPresent()
        return onlineDisplays().filter { id in
            guard CGDisplayIsBuiltin(id) == 0 else { return false }
            let isStudio = CGDisplayVendorNumber(id) == 1552 && CGDisplayModelNumber(id) == 44602
            return !isStudio || speakers
        }
    }
    var hasExternal: Bool { !externalDisplays.isEmpty }
    var builtinEnabled: Bool { onlineDisplays().contains { CGDisplayIsBuiltin($0) != 0 } }

    var externalName: String {
        guard let id = externalDisplays.first else { return L("none", "нет") }
        return NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }?.localizedName ?? L("external display", "внешний дисплей")
    }

    func start() {
        CGDisplayRegisterReconfigurationCallback({ _, flags, _ in
            if flags.contains(.beginConfigurationFlag) { return }
            DisplayManager.shared.scheduleEvaluate()
        }, nil)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            self.scheduleEvaluate(delay: 3)
        }
        hadExternal = hasExternal
        evaluate()
    }

    func scheduleEvaluate(delay: Double = 1.5) {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.evaluate() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    func evaluate() {
        if let b = onlineDisplays().first(where: { CGDisplayIsBuiltin($0) != 0 }) { builtinID = b }
        let external = hasExternal
        if external != hadExternal {
            hlog("external display \(external ? "connected: \(externalName)" : "gone")")
            userKeepsBuiltinOn = false
            hadExternal = external
        }
        if !external {
            if !builtinEnabled { setBuiltin(true, reason: "no external display") }
        } else if autoDisable && !userKeepsBuiltinOn && builtinEnabled {
            setBuiltin(false, reason: "external display present")
        }
        onChange?()
    }

    /// Called from the menu and by ⌘×5.
    func userSetBuiltin(_ on: Bool) {
        userKeepsBuiltinOn = on && hasExternal
        if on || hasExternal { setBuiltin(on, reason: "user") }
        onChange?()
    }

    private func setBuiltin(_ on: Bool, reason: String) {
        if !on { KeyboardLight.shared.rememberLevel() }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else { return }
        let err = CGSConfigureDisplayEnabled(cfg, builtinID, on)
        let done = CGCompleteDisplayConfiguration(cfg, .forSession)
        hlog("built-in \(builtinID) -> \(on ? "on" : "off") (\(reason)): \(err.rawValue)/\(done.rawValue)")
        KeyboardLight.shared.displayChanged(builtinOff: !on)
    }
}

private extension Int { var nonZero: Int? { self == 0 ? nil : self } }

func hlog(_ s: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/studio_display_helper.log")
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
    else { try? line.write(to: url, atomically: true, encoding: .utf8) }
}

/// Tiny localisation: Russian when the system prefers it, English otherwise.
let isRussian = Locale.preferredLanguages.first?.hasPrefix("ru") ?? false
func L(_ en: String, _ ru: String) -> String { isRussian ? ru : en }
