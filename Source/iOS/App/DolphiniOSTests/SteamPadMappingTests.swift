// Copyright 2026 DolphiniOS Project
// SPDX-License-Identifier: GPL-2.0-or-later

import SteamControllerKit
import XCTest
@testable import iCube

final class SteamPadMappingTests: XCTestCase {
  func testRestingStickStaysAtZero() {
    let axes = SteamPadMapping.axes(from: .idle, stickFollowsDPad: false)
    XCTAssertEqual(axes, .center)
  }

  func testStickRangeIsMinusOneToOne() {
    var state = SteamGamepadState()
    state.leftStick = SteamStick(x: 2, y: -2)
    state.rightStick = SteamStick(x: 0.5, y: 0)
    state.leftTrigger = -1
    state.rightTrigger = 4
    let axes = SteamPadMapping.axes(from: state, stickFollowsDPad: false)
    XCTAssertEqual(axes.leftX, 1)
    XCTAssertEqual(axes.leftY, -1)
    XCTAssertEqual(axes.rightX, 0.5)
    XCTAssertEqual(axes.rightY, 0)
    XCTAssertEqual(axes.leftTrigger, 0)
    XCTAssertEqual(axes.rightTrigger, 1)
  }

  func testPositiveStickYIsUp() {
    var state = SteamGamepadState()
    state.leftStick = SteamStick(x: 0, y: 1)
    let axes = SteamPadMapping.axes(from: state, stickFollowsDPad: false)
    XCTAssertEqual(axes.leftY, 1)
    XCTAssertEqual(axes.leftX, 0)
  }

  func testDPadDoesNotMoveTheStickDuringPlay() {
    var state = SteamGamepadState()
    state.pressed = [.dpadUp, .dpadLeft]
    let axes = SteamPadMapping.axes(from: state, stickFollowsDPad: false)
    XCTAssertEqual(axes.leftX, 0)
    XCTAssertEqual(axes.leftY, 0)
  }

  func testDPadNudgesARestingStickInMenus() {
    var state = SteamGamepadState()
    state.pressed = [.dpadRight]
    let axes = SteamPadMapping.axes(from: state, stickFollowsDPad: true)
    XCTAssertEqual(axes.leftX, 1)
    XCTAssertEqual(axes.leftY, 0)
  }

  func testAHeldStickWinsOverTheDPadInMenus() {
    var state = SteamGamepadState()
    state.pressed = [.dpadDown]
    state.leftStick = SteamStick(x: 0, y: 0.8)
    let axes = SteamPadMapping.axes(from: state, stickFollowsDPad: true)
    XCTAssertEqual(axes.leftY, 0.8)
  }

  func testFaceButtonsFollowXboxPositions() {
    let face = SteamPadMapping.face(from: SteamGamepadState(pressed: [.south, .west, .rightBumper]))
    XCTAssertTrue(face.a)
    XCTAssertTrue(face.x)
    XCTAssertTrue(face.rightBumper)
    XCTAssertFalse(face.b)
    XCTAssertFalse(face.y)
    XCTAssertFalse(face.leftBumper)
  }

  func testStartAndDPadAreSeparateFromTheSticks() {
    let writes = SteamPadMapping.auxWrites(from: SteamGamepadState(pressed: [.menu, .dpadUp, .view]))
    XCTAssertTrue(writes.contains(SteamPadMapping.AuxWrite(
      controllerID: SteamPadMapping.gcAuxControllerID,
      button: TCButtonType.gcButtonStart.rawValue, pressed: true)))
    XCTAssertTrue(writes.contains(SteamPadMapping.AuxWrite(
      controllerID: SteamPadMapping.gcAuxControllerID,
      button: TCButtonType.gcButtonUp.rawValue, pressed: true)))
    XCTAssertTrue(writes.contains(SteamPadMapping.AuxWrite(
      controllerID: SteamPadMapping.gcAuxControllerID,
      button: TCButtonType.gcButtonDown.rawValue, pressed: false)))
    XCTAssertTrue(writes.contains(SteamPadMapping.AuxWrite(
      controllerID: SteamPadMapping.wiiAuxControllerID,
      button: TCButtonType.wiiButtonPlus.rawValue, pressed: true)))
    XCTAssertTrue(writes.contains(SteamPadMapping.AuxWrite(
      controllerID: SteamPadMapping.wiiAuxControllerID,
      button: TCButtonType.wiiButtonMinus.rawValue, pressed: true)))
    XCTAssertFalse(writes.contains { $0.button == TCButtonType.gcButtonA.rawValue })
  }

  func testGameCubeExpressionsCoverStartAndDPad() {
    let controls = SteamPadMapping.gcControls
    XCTAssertEqual(controls.map(\.expression), [
      "`iOS/3/Touchscreen:Button 2`",
      "`iOS/3/Touchscreen:Button 6`",
      "`iOS/3/Touchscreen:Button 7`",
      "`iOS/3/Touchscreen:Button 8`",
      "`iOS/3/Touchscreen:Button 9`",
    ])
    XCTAssertEqual(controls.first?.group, SteamPadMapping.gcButtonsGroup)
    XCTAssertEqual(controls.first?.index, SteamPadMapping.gcStartIndex)
    XCTAssertEqual(controls.dropFirst().map(\.group), Array(repeating: SteamPadMapping.gcDPadGroup, count: 4))
  }

  func testWiiExpressionsCoverPlusMinusAndDPad() {
    let controls = SteamPadMapping.wiiControls
    XCTAssertEqual(controls.map(\.expression), [
      "`iOS/7/Touchscreen:Button 102`",
      "`iOS/7/Touchscreen:Button 103`",
      "`iOS/7/Touchscreen:Button 107`",
      "`iOS/7/Touchscreen:Button 108`",
      "`iOS/7/Touchscreen:Button 109`",
      "`iOS/7/Touchscreen:Button 110`",
    ])
    XCTAssertEqual(controls[0].index, SteamPadMapping.wiiMinusIndex)
    XCTAssertEqual(controls[1].index, SteamPadMapping.wiiPlusIndex)
  }

  func testMatchingPortsIgnoresOtherDevices() {
    let ports = SteamPadMapping.matchingPorts(
      qualifier: "MFi/0/Gamepad",
      devices: ["iOS/0/Touchscreen", "MFi/0/Gamepad", "", "MFi/0/Gamepad"])
    XCTAssertEqual(ports, [2, 4])
    XCTAssertEqual(SteamPadMapping.matchingPorts(qualifier: "", devices: ["MFi/0/Gamepad"]), [])
  }
}
