import Foundation

/// Where one pad's sample goes.
///
/// The method names follow the setters used by ports that already have a
/// software gamepad: a button, the two sticks, and the two triggers. `slot`
/// is the SDL gamepad index (0 is the first pad). The no-slot methods talk
/// to slot 0.
///
/// Delta and Provenance can ignore this and read `extendedController` instead.
/// ARMSX2 can read `SteamSDLSlots` or `SteamController.sdlSlot`.
public protocol SteamGamepadBridge: AnyObject {
    func setButton(_ button: SteamGamepadButton, pressed: Bool, slot: Int)
    func setLeftStick(x: Float, y: Float, slot: Int)
    func setRightStick(x: Float, y: Float, slot: Int)
    func setTriggers(left: Float, right: Float, slot: Int)
}

public extension SteamGamepadBridge {
    func setButton(_ button: SteamGamepadButton, pressed: Bool) {
        setButton(button, pressed: pressed, slot: 0)
    }

    func setLeftStick(x: Float, y: Float) {
        setLeftStick(x: x, y: y, slot: 0)
    }

    func setRightStick(x: Float, y: Float) {
        setRightStick(x: x, y: y, slot: 0)
    }

    func setTriggers(left: Float, right: Float) {
        setTriggers(left: left, right: right, slot: 0)
    }
}

enum SteamGamepadPush {
    static func apply(_ state: SteamGamepadState, previous: SteamGamepadState, slot: Int, to bridge: SteamGamepadBridge) {
        let changed = state.pressed.symmetricDifference(previous.pressed)
        for button in changed {
            bridge.setButton(button, pressed: state.pressed.contains(button), slot: slot)
        }
        if state.leftStick != previous.leftStick {
            bridge.setLeftStick(x: state.leftStick.x, y: state.leftStick.y, slot: slot)
        }
        if state.rightStick != previous.rightStick {
            bridge.setRightStick(x: state.rightStick.x, y: state.rightStick.y, slot: slot)
        }
        if state.leftTrigger != previous.leftTrigger || state.rightTrigger != previous.rightTrigger {
            bridge.setTriggers(left: state.leftTrigger, right: state.rightTrigger, slot: slot)
        }
    }

    static func release(slot: Int, to bridge: SteamGamepadBridge, previous: SteamGamepadState) {
        apply(.idle, previous: previous, slot: slot, to: bridge)
    }
}

/// Forwards samples to every bridge that was added. Used by the Bluetooth center.
final class SteamBridgeFanout {
    private final class Box {
        weak var bridge: SteamGamepadBridge?
        init(_ bridge: SteamGamepadBridge) { self.bridge = bridge }
    }

    private var boxes: [Box] = []
    private var previous: [UUID: SteamGamepadState] = [:]

    func add(_ bridge: SteamGamepadBridge) {
        boxes.append(Box(bridge))
    }

    func push(_ controller: SteamController) {
        let prior = previous[controller.id] ?? .idle
        previous[controller.id] = controller.state
        for box in boxes {
            guard let bridge = box.bridge else { continue }
            SteamGamepadPush.apply(controller.state, previous: prior, slot: controller.sdlSlot, to: bridge)
        }
        boxes.removeAll { $0.bridge == nil }
    }

    func release(_ controller: SteamController) {
        let prior = previous[controller.id] ?? controller.state
        previous[controller.id] = nil
        for box in boxes {
            guard let bridge = box.bridge else { continue }
            SteamGamepadPush.release(slot: controller.sdlSlot, to: bridge, previous: prior)
        }
    }
}

/// Four SDL gamepad slots. ARMSX2-style code can poll `state(forSlot:)`.
public final class SteamSDLSlots: SteamGamepadBridge {
    public static let capacity = 4
    private var states: [SteamGamepadState?]

    public init() {
        states = Array(repeating: nil, count: Self.capacity)
    }

    public func state(forSlot slot: Int) -> SteamGamepadState? {
        guard states.indices.contains(slot) else { return nil }
        return states[slot]
    }

    public func setButton(_ button: SteamGamepadButton, pressed: Bool, slot: Int) {
        guard var state = existing(slot) else { return }
        if pressed { state.pressed.insert(button) } else { state.pressed.remove(button) }
        states[slot] = state
    }

    public func setLeftStick(x: Float, y: Float, slot: Int) {
        guard var state = existing(slot) else { return }
        state.leftStick = SteamStick(x: x, y: y)
        states[slot] = state
    }

    public func setRightStick(x: Float, y: Float, slot: Int) {
        guard var state = existing(slot) else { return }
        state.rightStick = SteamStick(x: x, y: y)
        states[slot] = state
    }

    public func setTriggers(left: Float, right: Float, slot: Int) {
        guard var state = existing(slot) else { return }
        state.leftTrigger = left
        state.rightTrigger = right
        states[slot] = state
    }

    private func existing(_ slot: Int) -> SteamGamepadState? {
        guard states.indices.contains(slot) else { return nil }
        if states[slot] == nil { states[slot] = .idle }
        return states[slot]
    }
}
