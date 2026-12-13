import Foundation

#if os(iOS)
import GameController

/// Publishes the first connected pad as a hidden extended gamepad.
///
/// `GCVirtualController` is the supported way to add a `GCController` whose
/// `extendedGamepad` is non-nil. Every element is hidden, so the system does
/// not draw touch controls over the game. Apps that already read
/// `GCController` then see sticks, triggers, face buttons, bumpers, the D-pad,
/// menu, view, stick clicks, and the Steam button.
final class SteamVirtualGamepad {
    private(set) var controller: GCController?
    var onChange: (() -> Void)?
    private var virtual: GCVirtualController?
    private var connecting = false
    private var pending: SteamGamepadState?

    func apply(_ state: SteamGamepadState?) {
        guard let state else {
            pending = nil
            shutdown()
            return
        }
        pending = state
        if virtual == nil, !connecting {
            connect()
        }
        push(state)
    }

    func shutdown() {
        push(.idle)
        virtual?.disconnect()
        virtual = nil
        controller = nil
        connecting = false
        pending = nil
        onChange?()
    }

    private static let elements: [String] = [
        GCInputButtonA, GCInputButtonB, GCInputButtonX, GCInputButtonY,
        GCInputLeftShoulder, GCInputRightShoulder,
        GCInputLeftTrigger, GCInputRightTrigger,
        GCInputLeftThumbstick, GCInputRightThumbstick,
        // The D-pad cannot be listed together with the left thumbstick.
        // Menu, Options, Home and the stick clicks are not allowed here:
        // GCVirtualController throws (and the app aborts) when its
        // configuration includes any of them. Apps that use
        // SteamControllerCenter.onGamepadState still get those buttons.
    ]

    private func connect() {
        let configuration = GCVirtualController.Configuration()
        configuration.elements = Set(Self.elements)
        let created = GCVirtualController(configuration: configuration)
        virtual = created
        connecting = true
        hideElements(on: created)
        created.connect { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.virtual === created else { return }
                self.connecting = false
                if error != nil {
                    self.virtual = nil
                    self.controller = nil
                    self.onChange?()
                    return
                }
                self.hideElements(on: created)
                self.controller = created.controller
                self.onChange?()
                if let pending = self.pending { self.push(pending) }
            }
        }
    }

    private func hideElements(on virtual: GCVirtualController) {
        for name in Self.elements {
            virtual.updateConfiguration(forElement: name) { element in
                element.isHidden = true
                return element
            }
        }
    }

    private func push(_ state: SteamGamepadState) {
        guard let virtual, !connecting else { return }
        func hold(_ button: SteamGamepadButton, _ name: String) {
            virtual.setValue(state.isPressed(button) ? 1 : 0, forButtonElement: name)
        }
        hold(.south, GCInputButtonA)
        hold(.east, GCInputButtonB)
        hold(.west, GCInputButtonX)
        hold(.north, GCInputButtonY)
        hold(.leftBumper, GCInputLeftShoulder)
        hold(.rightBumper, GCInputRightShoulder)
        virtual.setValue(CGFloat(clamp01(state.leftTrigger)), forButtonElement: GCInputLeftTrigger)
        virtual.setValue(CGFloat(clamp01(state.rightTrigger)), forButtonElement: GCInputRightTrigger)
        // No separate D-pad is allowed, so a held D-pad drives the left stick while the stick rests.
        let pad = dpad(state)
        let left = (pad.x != 0 || pad.y != 0) ? pad : point(state.leftStick)
        virtual.setPosition(left, forDirectionPadElement: GCInputLeftThumbstick)
        virtual.setPosition(point(state.rightStick), forDirectionPadElement: GCInputRightThumbstick)
    }

    /// Apple's virtual pad axes are -1...1, with 0 at rest (0.5 here held both sticks pushed up and right).
    private func point(_ stick: SteamStick) -> CGPoint {
        CGPoint(x: unit(stick.x), y: unit(stick.y))
    }

    private func dpad(_ state: SteamGamepadState) -> CGPoint {
        let x: Float = state.isPressed(.dpadRight) ? 1 : (state.isPressed(.dpadLeft) ? -1 : 0)
        let y: Float = state.isPressed(.dpadUp) ? 1 : (state.isPressed(.dpadDown) ? -1 : 0)
        return CGPoint(x: unit(x), y: unit(y))
    }

    private func unit(_ value: Float) -> CGFloat {
        CGFloat(clamp11(value))
    }

    private func clamp11(_ value: Float) -> Float { min(1, max(-1, value)) }
    private func clamp01(_ value: Float) -> Float { min(1, max(0, value)) }
}
#endif
