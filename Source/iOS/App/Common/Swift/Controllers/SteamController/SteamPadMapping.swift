// Copyright 2026 DolphiniOS Project
// SPDX-License-Identifier: GPL-2.0-or-later

#if os(iOS)
import Foundation
import SteamControllerKit

/// How a Steam Controller sample becomes a GameCube / Wii pad.
///
/// `GCVirtualController` can publish face buttons, shoulders, triggers and both
/// sticks. It aborts if the configuration also asks for a D-pad, Menu, or the
/// stick clicks, and a D-pad cannot be listed next to the left stick. Those
/// missing buttons are written to spare Touchscreen devices the core already
/// polls (`iOS/3` for GameCube, `iOS/7` for Wii — the last slot of each group
/// in `iOS.mm`), and the port's mapping is pointed at them. The left stick is
/// never driven by the D-pad while a game is playing.
enum SteamPadMapping {
  /// Player 4's GameCube touchscreen. Player 1's on-screen controls use id 0.
  static let gcAuxControllerID = 3
  static let gcAuxQualifier = "iOS/3/Touchscreen"
  /// Wii Remote 4's touchscreen. Wii Remote 1's on-screen controls use id 4.
  static let wiiAuxControllerID = 7
  static let wiiAuxQualifier = "iOS/7/Touchscreen"

  /// `PadGroup::Buttons` / `PadGroup::DPad` in `GCPadEmu.h`.
  static let gcButtonsGroup = 0
  static let gcDPadGroup = 3
  /// Start is the sixth Buttons control (A, B, X, Y, Z, Start).
  static let gcStartIndex = 5
  /// `WiimoteGroup::Buttons` / `WiimoteGroup::DPad` in `WiimoteEmu.h`.
  static let wiiButtonsGroup = 0
  static let wiiDPadGroup = 1
  /// Minus, then Plus, in the Wii Remote button group (A, B, 1, 2, -, +).
  static let wiiMinusIndex = 4
  static let wiiPlusIndex = 5

  /// Below this, a stick counts as resting so a menu can borrow it for the D-pad.
  static let stickRest: Float = 0.25

  struct Face: Equatable {
    var a = false
    var b = false
    var x = false
    var y = false
    var leftBumper = false
    var rightBumper = false

    static let released = Face()
  }

  struct Axes: Equatable {
    var leftX: Float = 0
    var leftY: Float = 0
    var rightX: Float = 0
    var rightY: Float = 0
    var leftTrigger: Float = 0
    var rightTrigger: Float = 0

    static let center = Axes()
  }

  struct AuxWrite: Equatable {
    var controllerID: Int
    var button: Int
    var pressed: Bool
  }

  struct Control: Equatable {
    var group: Int
    var index: Int
    var expression: String
  }

  /// Positional face buttons, matching `Physical Controller.ini` (`Button A` is the bottom one).
  static func face(from state: SteamGamepadState) -> Face {
    Face(
      a: state.isPressed(.south),
      b: state.isPressed(.east),
      x: state.isPressed(.west),
      y: state.isPressed(.north),
      leftBumper: state.isPressed(.leftBumper),
      rightBumper: state.isPressed(.rightBumper))
  }

  /// Sticks are -1...1 with 0 at rest. Triggers are 0...1 with 0 at rest.
  /// `stickFollowsDPad` is for menus only: a held D-pad nudges the left stick
  /// while that stick is at rest. During play the D-pad stays off the stick.
  static func axes(from state: SteamGamepadState, stickFollowsDPad: Bool) -> Axes {
    var leftX = clampStick(state.leftStick.x)
    var leftY = clampStick(state.leftStick.y)
    if stickFollowsDPad, abs(leftX) < stickRest, abs(leftY) < stickRest {
      let dx = direction(positive: state.isPressed(.dpadRight), negative: state.isPressed(.dpadLeft))
      let dy = direction(positive: state.isPressed(.dpadUp), negative: state.isPressed(.dpadDown))
      if dx != 0 || dy != 0 {
        leftX = dx
        leftY = dy
      }
    }
    return Axes(
      leftX: leftX,
      leftY: leftY,
      rightX: clampStick(state.rightStick.x),
      rightY: clampStick(state.rightStick.y),
      leftTrigger: clampTrigger(state.leftTrigger),
      rightTrigger: clampTrigger(state.rightTrigger))
  }

  static func auxWrites(from state: SteamGamepadState) -> [AuxWrite] {
    let menu = state.isPressed(.menu)
    let view = state.isPressed(.view)
    func gc(_ button: TCButtonType, _ pressed: Bool) -> AuxWrite {
      AuxWrite(controllerID: gcAuxControllerID, button: button.rawValue, pressed: pressed)
    }
    func wii(_ button: TCButtonType, _ pressed: Bool) -> AuxWrite {
      AuxWrite(controllerID: wiiAuxControllerID, button: button.rawValue, pressed: pressed)
    }
    return [
      gc(.gcButtonStart, menu),
      gc(.gcButtonUp, state.isPressed(.dpadUp)),
      gc(.gcButtonDown, state.isPressed(.dpadDown)),
      gc(.gcButtonLeft, state.isPressed(.dpadLeft)),
      gc(.gcButtonRight, state.isPressed(.dpadRight)),
      wii(.wiiButtonPlus, menu),
      wii(.wiiButtonMinus, view),
      wii(.wiiPadUp, state.isPressed(.dpadUp)),
      wii(.wiiPadDown, state.isPressed(.dpadDown)),
      wii(.wiiPadLeft, state.isPressed(.dpadLeft)),
      wii(.wiiPadRight, state.isPressed(.dpadRight)),
    ]
  }

  /// GameCube controls the virtual gamepad cannot publish: Start and the D-pad.
  /// Z stays on `R Shoulder` in the physical profile (the right bumper).
  static var gcControls: [Control] {
    [
      control(gcButtonsGroup, gcStartIndex, gcAuxQualifier, TCButtonType.gcButtonStart),
      control(gcDPadGroup, 0, gcAuxQualifier, TCButtonType.gcButtonUp),
      control(gcDPadGroup, 1, gcAuxQualifier, TCButtonType.gcButtonDown),
      control(gcDPadGroup, 2, gcAuxQualifier, TCButtonType.gcButtonLeft),
      control(gcDPadGroup, 3, gcAuxQualifier, TCButtonType.gcButtonRight),
    ]
  }

  /// Wii Remote + and - (Menu and the stick clicks are not virtual-gamepad elements) and the D-pad.
  static var wiiControls: [Control] {
    [
      control(wiiButtonsGroup, wiiMinusIndex, wiiAuxQualifier, TCButtonType.wiiButtonMinus),
      control(wiiButtonsGroup, wiiPlusIndex, wiiAuxQualifier, TCButtonType.wiiButtonPlus),
      control(wiiDPadGroup, 0, wiiAuxQualifier, TCButtonType.wiiPadUp),
      control(wiiDPadGroup, 1, wiiAuxQualifier, TCButtonType.wiiPadDown),
      control(wiiDPadGroup, 2, wiiAuxQualifier, TCButtonType.wiiPadLeft),
      control(wiiDPadGroup, 3, wiiAuxQualifier, TCButtonType.wiiPadRight),
    ]
  }

  /// 1-based ports whose saved device is this controller.
  static func matchingPorts(qualifier: String, devices: [String]) -> [Int] {
    guard !qualifier.isEmpty else { return [] }
    return devices.enumerated().compactMap { offset, device in
      device == qualifier ? offset + 1 : nil
    }
  }

  static func clampStick(_ value: Float) -> Float { min(1, max(-1, value)) }
  static func clampTrigger(_ value: Float) -> Float { min(1, max(0, value)) }

  private static func direction(positive: Bool, negative: Bool) -> Float {
    if positive { return 1 }
    if negative { return -1 }
    return 0
  }

  private static func control(_ group: Int, _ index: Int, _ qualifier: String, _ button: TCButtonType) -> Control {
    Control(group: group, index: index,
            expression: "`\(qualifier):Button \(button.rawValue)`")
  }
}
#endif
