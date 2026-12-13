import Foundation

#if canImport(GameController) && canImport(ObjectiveC)
import GameController
import ObjectiveC

/// Drops keyboard and mouse callbacks that belong to the pad's lizard-mode
/// HID devices while a gamepad session is active. The settings write is what
/// actually stops those reports; this catches events that are already queued.
enum SteamLizardGuard {
    static var onChange: ((Bool) -> Void)?

    private static var installed = false
    private static var sessionActive = false
    private static var keyboardWasAbsent = false
    private static var mouseWasAbsent = false
    private static var claimedKeyboard: GCKeyboard?
    private static var claimedMouse: GCMouse?
    private static var observers: [NSObjectProtocol] = []
    private static var suppresses = false

    static func beginSession() {
        installIfNeeded()
        sessionActive = true
        keyboardWasAbsent = GCKeyboard.coalesced == nil
        if #available(iOS 14.0, macOS 11.0, *) {
            mouseWasAbsent = GCMouse.mice().isEmpty
        }
        if let keyboard = GCKeyboard.coalesced {
            considerKeyboard(keyboard, appearedAfterReady: false)
        }
        if #available(iOS 14.0, macOS 11.0, *) {
            for mouse in GCMouse.mice() {
                considerMouse(mouse, appearedAfterReady: false)
            }
        }
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard sessionActive else { return }
            if let keyboard = GCKeyboard.coalesced {
                considerKeyboard(keyboard, appearedAfterReady: keyboardWasAbsent)
            }
            refresh()
        }
    }

    static func endSession() {
        sessionActive = false
        claimedKeyboard = nil
        claimedMouse = nil
        refresh()
    }

    private static func installIfNeeded() {
        guard !installed else { return }
        installed = true
        swizzle(className: "GCKeyboardInput", setter: "setKeyChangedHandler:", wrap: wrapKeyHandler)
        if #available(iOS 14.0, macOS 11.0, *) {
            swizzle(className: "GCMouseInput", setter: "setMouseMovedHandler:", wrap: wrapMouseMove)
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { note in
            guard let keyboard = note.object as? GCKeyboard else { return }
            considerKeyboard(keyboard, appearedAfterReady: true)
            refresh()
        })
        if #available(iOS 14.0, macOS 11.0, *) {
            observers.append(center.addObserver(forName: .GCMouseDidConnect, object: nil, queue: .main) { note in
                guard let mouse = note.object as? GCMouse else { return }
                considerMouse(mouse, appearedAfterReady: true)
                refresh()
            })
        }
    }

    private static func considerKeyboard(_ keyboard: GCKeyboard, appearedAfterReady: Bool) {
        guard sessionActive else { return }
        let named = SteamControllerGATT.isValveName(keyboard.vendorName)
        if named || (appearedAfterReady && keyboardWasAbsent) {
            claimedKeyboard = keyboard
        }
    }

    private static func considerMouse(_ mouse: GCMouse, appearedAfterReady: Bool) {
        guard sessionActive else { return }
        let named = SteamControllerGATT.isValveName(mouse.vendorName)
        if named || (appearedAfterReady && mouseWasAbsent) {
            claimedMouse = mouse
        }
    }

    private static func refresh() {
        let drop = sessionActive && claimedKeyboard != nil
        guard drop != suppresses else { return }
        suppresses = drop
        onChange?(drop)
    }

    private static func shouldDropKeyboard(_ input: AnyObject) -> Bool {
        guard sessionActive else { return false }
        if let keyboardInput = claimedKeyboard?.keyboardInput, (keyboardInput as AnyObject) === input { return true }
        if let coalesced = GCKeyboard.coalesced?.keyboardInput, (coalesced as AnyObject) === input,
           SteamControllerGATT.isValveName(GCKeyboard.coalesced?.vendorName) {
            return true
        }
        return false
    }

    private static func shouldDropMouse(_ input: AnyObject) -> Bool {
        guard sessionActive, let mouseInput = claimedMouse?.mouseInput else { return false }
        return (mouseInput as AnyObject) === input
    }

    private typealias KeyBlock = @convention(block) (AnyObject, AnyObject, Int, Bool) -> Void
    private typealias MoveBlock = @convention(block) (AnyObject, Float, Float) -> Void

    private static func wrapKeyHandler(_ handler: AnyObject?) -> AnyObject? {
        guard let handler else { return nil }
        let original = unsafeBitCast(handler, to: KeyBlock.self)
        let wrapped: KeyBlock = { keyboard, key, code, pressed in
            if shouldDropKeyboard(keyboard) { return }
            original(keyboard, key, code, pressed)
        }
        return wrapped as AnyObject
    }

    private static func wrapMouseMove(_ handler: AnyObject?) -> AnyObject? {
        guard let handler else { return nil }
        let original = unsafeBitCast(handler, to: MoveBlock.self)
        let wrapped: MoveBlock = { mouse, dx, dy in
            if shouldDropMouse(mouse) { return }
            original(mouse, dx, dy)
        }
        return wrapped as AnyObject
    }

    private static func swizzle(className: String, setter: String, wrap: @escaping (AnyObject?) -> AnyObject?) {
        guard let cls = NSClassFromString(className) else { return }
        let selector = NSSelectorFromString(setter)
        guard let method = class_getInstanceMethod(cls, selector) else { return }
        let original = method_getImplementation(method)
        typealias Setter = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        let call = unsafeBitCast(original, to: Setter.self)
        let block: @convention(block) (AnyObject, AnyObject?) -> Void = { object, handler in
            call(object, selector, wrap(handler))
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}
#else
enum SteamLizardGuard {
    static var onChange: ((Bool) -> Void)?
    static func beginSession() {}
    static func endSession() {}
}
#endif
