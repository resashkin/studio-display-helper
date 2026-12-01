import Foundation
import ObjectiveC

/// Keeps the keyboard backlight on while the built-in screen is switched off
/// (macOS turns it off together with the screen). Uses private CoreBrightness KeyboardBrightnessClient.
final class KeyboardLight {
    static let shared = KeyboardLight()

    private let client: NSObject?
    private let cls: AnyClass?
    private var keyboardID: UInt64 = 0
    private var timer: Timer?
    private var builtinOff = false
    private var savedLevel: Float = 0.5

    var keepOn: Bool {
        get { UserDefaults.standard.object(forKey: "keepKeyboardLight") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepKeyboardLight"); update() }
    }

    private init() {
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)
        cls = NSClassFromString("KeyboardBrightnessClient")
        client = (cls as? NSObject.Type)?.init()
        if let ids = client?.perform(NSSelectorFromString("copyKeyboardBacklightIDs"))?.takeRetainedValue() as? [NSNumber] {
            keyboardID = ids.first?.uint64Value ?? 0
        }
        savedLevel = UserDefaults.standard.object(forKey: "keyboardLevel") as? Float ?? 0.5
    }

    private func imp(_ name: String) -> (IMP, Selector)? {
        guard let cls, client != nil, keyboardID != 0 else { return nil }
        let sel = NSSelectorFromString(name)
        guard let i = class_getMethodImplementation(cls, sel) else { return nil }
        return (i, sel)
    }

    var brightness: Float {
        guard let (i, s) = imp("brightnessForKeyboard:") else { return 0 }
        typealias F = @convention(c) (AnyObject, Selector, UInt64) -> Float
        return unsafeBitCast(i, to: F.self)(client!, s, keyboardID)
    }

    private func flag(_ name: String) -> Bool {
        guard let (i, s) = imp(name) else { return false }
        typealias F = @convention(c) (AnyObject, Selector, UInt64) -> Bool
        return unsafeBitCast(i, to: F.self)(client!, s, keyboardID)
    }

    private func setBrightness(_ v: Float) {
        guard let (i, s) = imp("setBrightness:forKeyboard:") else { return }
        typealias F = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
        _ = unsafeBitCast(i, to: F.self)(client!, s, v, keyboardID)
    }

    /// Call right before the built-in screen goes off, while the light is still in the user's state.
    func rememberLevel() {
        let b = brightness
        if b > 0.01 { savedLevel = b; UserDefaults.standard.set(b, forKey: "keyboardLevel") }
    }

    func displayChanged(builtinOff off: Bool) {
        builtinOff = off
        update()
        // macOS kills the light a moment after the reconfiguration; check again shortly.
        for d in [0.5, 1.5, 3.0] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { self.enforce() } }
    }

    private func update() {
        timer?.invalidate(); timer = nil
        guard builtinOff && keepOn else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in self.enforce() }
    }

    private func enforce() {
        guard builtinOff && keepOn else { return }
        let b = brightness
        if b > 0.01 && !flag("isBacklightSuppressedOnKeyboard:") {
            savedLevel = b   // user changed it with the keys: follow them
            return
        }
        if flag("isBacklightSuppressedOnKeyboard:") || b <= 0.01 {
            hlog("keyboard light restored to \(savedLevel) (was \(b))")
            setBrightness(savedLevel)
        }
    }
}
