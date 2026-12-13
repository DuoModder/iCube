import XCTest
@testable import SteamControllerKit

final class SteamGamepadBridgeTests: XCTestCase {
    func testEdgesSticksAndSlotAreForwardedOnce() {
        let fanout = SteamBridgeFanout()
        let recorder = Recorder()
        fanout.add(recorder)
        let id = UUID()
        var state = SteamGamepadState(pressed: [.south],
                                      leftStick: SteamStick(x: 0.5, y: -0.25),
                                      rightStick: SteamStick(x: -0.5, y: 0.75),
                                      leftTrigger: 0.4, rightTrigger: 1)
        fanout.push(SteamController(id: id, name: "Steam Controller", state: state, sdlSlot: 2))
        XCTAssertEqual(recorder.buttons.count, 1)
        XCTAssertEqual(recorder.buttons[0].0, .south)
        XCTAssertEqual(recorder.buttons[0].1, true)
        XCTAssertEqual(recorder.buttons[0].2, 2)
        XCTAssertEqual(recorder.left.count, 1)
        XCTAssertEqual(recorder.left[0].0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(recorder.left[0].2, 2)
        XCTAssertEqual(recorder.triggers.count, 1)
        XCTAssertEqual(recorder.triggers[0].0, 0.4, accuracy: 0.0001)
        XCTAssertEqual(recorder.triggers[0].1, 1, accuracy: 0.0001)
        XCTAssertEqual(recorder.triggers[0].2, 2)

        fanout.push(SteamController(id: id, name: "Steam Controller", state: state, sdlSlot: 2))
        XCTAssertEqual(recorder.buttons.count, 1, "a held button is not sent again")

        state.pressed = []
        state.leftTrigger = 0
        state.rightTrigger = 0
        fanout.push(SteamController(id: id, name: "Steam Controller", state: state, sdlSlot: 2))
        XCTAssertEqual(recorder.buttons.last?.0, .south)
        XCTAssertEqual(recorder.buttons.last?.1, false)
        XCTAssertEqual(recorder.triggers.last?.0, 0)
    }

    func testSDLSlotsRememberTheSample() {
        let slots = SteamSDLSlots()
        slots.setButton(.east, pressed: true, slot: 1)
        slots.setLeftStick(x: -1, y: 0.2, slot: 1)
        slots.setTriggers(left: 0.25, right: 0, slot: 1)
        let state = slots.state(forSlot: 1)
        XCTAssertEqual(state?.isPressed(.east), true)
        XCTAssertEqual(state?.leftStick.x ?? 0, -1, accuracy: 0.0001)
        XCTAssertEqual(state?.leftTrigger ?? 0, 0.25, accuracy: 0.0001)
        XCTAssertNil(slots.state(forSlot: 0))
        XCTAssertNil(slots.state(forSlot: 9))
    }
}

private final class Recorder: SteamGamepadBridge {
    var buttons: [(SteamGamepadButton, Bool, Int)] = []
    var left: [(Float, Float, Int)] = []
    var right: [(Float, Float, Int)] = []
    var triggers: [(Float, Float, Int)] = []

    func setButton(_ button: SteamGamepadButton, pressed: Bool, slot: Int) {
        buttons.append((button, pressed, slot))
    }
    func setLeftStick(x: Float, y: Float, slot: Int) {
        left.append((x, y, slot))
    }
    func setRightStick(x: Float, y: Float, slot: Int) {
        right.append((x, y, slot))
    }
    func setTriggers(left: Float, right: Float, slot: Int) {
        triggers.append((left, right, slot))
    }
}
