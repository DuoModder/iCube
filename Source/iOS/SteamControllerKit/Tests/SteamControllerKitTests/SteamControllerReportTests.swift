import XCTest
@testable import SteamControllerKit

final class SteamControllerReportTests: XCTestCase {
    func testShortAndUnknownReportsAreRejected() throws {
        XCTAssertNil(SteamControllerGATT.parseState(Data(repeating: 0, count: 44)))
        XCTAssertNil(SteamControllerGATT.parseState(Data(repeating: 0, count: 45), reportID: 0x03))
        XCTAssertNil(SteamControllerGATT.parseBattery(Data([1])))
    }

    func testFaceButtonsBumpersDpadMenuViewAndGuide() throws {
        var buttons: UInt32 = 0
        buttons |= 0x0000_0001 // south
        buttons |= 0x0000_0002 // east
        buttons |= 0x0000_0004 // west
        buttons |= 0x0000_0008 // north
        buttons |= 0x0008_0000 // left bumper
        buttons |= 0x0000_0200 // right bumper
        buttons |= 0x0000_2000 // d-pad up
        buttons |= 0x0000_0400 // d-pad down
        buttons |= 0x0000_1000 // d-pad left
        buttons |= 0x0000_0800 // d-pad right
        buttons |= 0x0000_0040 // start
        buttons |= 0x0000_4000 // back
        buttons |= 0x0001_0000 // Steam
        buttons |= 0x0000_8000 // left stick click
        buttons |= 0x0000_0020 // right stick click
        let state = try decode(packet(buttons: buttons))
        XCTAssertEqual(state.pressed, [
            .south, .east, .west, .north,
            .leftBumper, .rightBumper,
            .dpadUp, .dpadDown, .dpadLeft, .dpadRight,
            .menu, .view, .guide, .leftStick, .rightStick,
        ])
    }

    func testQuickAccessIsNotTheGuideButton() throws {
        let state = try decode(packet(buttons: 0x0000_0010))
        XCTAssertTrue(state.isPressed(.quickAccess))
        XCTAssertFalse(state.isPressed(.guide))
        XCTAssertFalse(state.isPressed(.menu))
    }

    func testSticksKeepSignAndFullScale() throws {
        let state = try decode(packet(lx: 32767, ly: -32768, rx: 0, ry: 16384))
        XCTAssertEqual(state.leftStick.x, 1, accuracy: 0.0001)
        XCTAssertEqual(state.leftStick.y, -1, accuracy: 0.0001)
        XCTAssertEqual(state.rightStick.x, 0, accuracy: 0.0001)
        XCTAssertEqual(state.rightStick.y, Float(16384) / 32767, accuracy: 0.0001)
    }

    func testTriggersScaleAndClicksForceFullPull() throws {
        let resting = try decode(packet())
        XCTAssertEqual(resting.leftTrigger, 0)
        XCTAssertEqual(resting.rightTrigger, 0)

        let half = try decode(packet(lt: 16384, rt: 32767))
        XCTAssertEqual(half.leftTrigger, Float(128) / 255, accuracy: 0.0001)
        XCTAssertEqual(half.rightTrigger, 1, accuracy: 0.0001)

        let clicked = try decode(packet(buttons: 0x0800_0000 | 0x0080_0000))
        XCTAssertEqual(clicked.leftTrigger, 0, "a click bit does not replace the analog pull")
        XCTAssertEqual(clicked.rightTrigger, 0)
    }

    func testBackGripsStayOffTheFaceButtonsUnlessMapped() throws {
        let standard = try decode(packet(buttons: 0x0002_0000 | 0x0000_0080 | 0x0004_0000 | 0x0000_0100))
        XCTAssertFalse(standard.isPressed(.leftStick))
        XCTAssertFalse(standard.isPressed(.south))

        var mapped = SteamInputOptions.standard
        mapped.backButtons = .normalGamepad
        let grips = try decode(packet(buttons: 0x0002_0000 | 0x0000_0080 | 0x0004_0000 | 0x0000_0100), options: mapped)
        XCTAssertTrue(grips.isPressed(.leftStick))
        XCTAssertTrue(grips.isPressed(.rightStick))
        XCTAssertTrue(grips.isPressed(.south))
        XCTAssertTrue(grips.isPressed(.east))

        var options = SteamInputOptions.standard
        options.backButtons = SteamBackButtonMap(l4: nil, r4: .menu, l5: .view, r5: nil)
        let remapped = try decode(packet(buttons: 0x0002_0000 | 0x0000_0080 | 0x0004_0000 | 0x0000_0100), options: options)
        XCTAssertFalse(remapped.isPressed(.leftStick))
        XCTAssertTrue(remapped.isPressed(.menu))
        XCTAssertTrue(remapped.isPressed(.view))
        XCTAssertFalse(remapped.isPressed(.east))
    }

    func testRightTrackpadFillsAnIdleStickAndARealStickWins() throws {
        var pads = SteamInputOptions.standard
        pads.rightTrackpadIsRightStick = true
        let fromPad = try decode(packet(buttons: 0x0020_0000, rpx: 16000, rpy: -8000), options: pads)
        XCTAssertEqual(fromPad.rightStick.x, SteamControllerGATT.stickAxis(16000), accuracy: 0.0001)
        XCTAssertEqual(fromPad.rightStick.y, SteamControllerGATT.stickAxis(-8000), accuracy: 0.0001)

        let fromStick = try decode(packet(buttons: 0x0020_0000, rx: 10000, ry: -10000, rpx: 16000, rpy: -8000), options: pads)
        XCTAssertEqual(fromStick.rightStick.x, SteamControllerGATT.stickAxis(10000), accuracy: 0.0001)
        XCTAssertEqual(fromStick.rightStick.y, SteamControllerGATT.stickAxis(-10000), accuracy: 0.0001)

        let click = try decode(packet(buttons: 0x0040_0000), options: pads)
        XCTAssertTrue(click.isPressed(.rightStick))
    }

    func testLeftTrackpadClickAimsTheDpadOrClicksTheStick() throws {
        var pads = SteamInputOptions.standard
        pads.leftTrackpadClickIsDpad = true
        let up = try decode(packet(buttons: 0x0400_0000, lpy: 10000), options: pads)
        XCTAssertTrue(up.isPressed(.dpadUp))
        XCTAssertFalse(up.isPressed(.leftStick))

        let center = try decode(packet(buttons: 0x0400_0000), options: pads)
        XCTAssertTrue(center.isPressed(.leftStick))
        XCTAssertFalse(center.pressed.contains(.dpadUp))

        var options = SteamInputOptions.standard
        options.rightTrackpadIsRightStick = false
        options.leftTrackpadClickIsDpad = false
        let ignored = try decode(packet(buttons: 0x0020_0000 | 0x0400_0000 | 0x0040_0000, lpy: 10000, rpx: 16000), options: options)
        XCTAssertEqual(ignored.rightStick, .center)
        XCTAssertFalse(ignored.isPressed(.dpadUp))
        XCTAssertFalse(ignored.isPressed(.leftStick))
        XCTAssertFalse(ignored.isPressed(.rightStick))
    }

    func testTimestampReportReadsPadsAfterTheExtraTimestamp() throws {
        var bytes = [UInt8](repeating: 0, count: 45)
        writeU32(0x0020_0000, into: &bytes, at: 1) // right trackpad touched, stick idle
        // The timestamp layout is only used when the caller asks for it. Touch fallback stays off here
        // unless options enable it, so set the option through a second parse below.
        writeI16(20000, into: &bytes, at: 25)
        writeI16(1, into: &bytes, at: 23) // a pressure word, not the pad axis
        var pads = SteamInputOptions.standard
        pads.rightTrackpadIsRightStick = true
        let state = try XCTUnwrap(SteamControllerGATT.parseState(Data(bytes), reportID: SteamControllerGATT.timestampedInputReportID, options: pads))
        XCTAssertEqual(state.rightStick.x, SteamControllerGATT.stickAxis(20000), accuracy: 0.0001)

        let plain = try decode(Data(bytes), reportID: SteamControllerGATT.inputReportID, options: pads)
        XCTAssertEqual(plain.rightStick.x, SteamControllerGATT.stickAxis(1), accuracy: 0.0001)
    }

    func testReportIDPrefixIsStrippedAndSequenceIsKept() throws {
        var body = packet(buttons: 0x0000_0001, seq: 7)
        body.insert(SteamControllerGATT.inputReportID, at: 0)
        let state = try decode(body, reportID: SteamControllerGATT.inputReportID)
        XCTAssertEqual(state.sequence, 7)
        XCTAssertTrue(state.isPressed(.south))

        var wired = packet(buttons: 0x0000_0008, seq: 3)
        wired.insert(SteamControllerGATT.stateReportID, at: 0)
        let fromWired = try decode(wired, reportID: SteamControllerGATT.stateReportID)
        XCTAssertEqual(fromWired.sequence, 3)
        XCTAssertTrue(fromWired.isPressed(.north))
    }

    func testBatteryChargeAndClamp() throws {
        XCTAssertEqual(SteamControllerGATT.parseBattery(Data([2, 80])), SteamBattery(percent: 80, charging: true))
        XCTAssertEqual(SteamControllerGATT.parseBattery(Data([1, 15])), SteamBattery(percent: 15, charging: false))
        XCTAssertEqual(SteamControllerGATT.parseBattery(Data([4, 100])), SteamBattery(percent: 100, charging: false))
        XCTAssertEqual(
            SteamControllerGATT.parseBattery(Data([SteamControllerGATT.batteryReportID, 1, 150])),
            SteamBattery(percent: 100, charging: false)
        )
    }

    func testLizardModeCommand() throws {
        let command = [UInt8](SteamControllerGATT.lizardModeOffCommand())
        XCTAssertEqual(command.count, 63)
        XCTAssertEqual(Array(command.prefix(5)), [0x87, 0x03, 0x09, 0x00, 0x00])
        XCTAssertTrue(command.dropFirst(5).allSatisfy { $0 == 0 })
    }

    func testValveNames() throws {
        XCTAssertTrue(SteamControllerGATT.isValveName("Steam Controller"))
        XCTAssertTrue(SteamControllerGATT.isValveName("Valve Software"))
        XCTAssertFalse(SteamControllerGATT.isValveName("Xbox Wireless Controller"))
        XCTAssertFalse(SteamControllerGATT.isValveName(nil))
    }

    func testPreferenceDefaultsOn() throws {
        let defaults = UserDefaults.standard
        let key = SteamControllerPreferences.enabledKey
        let previous = defaults.object(forKey: key)
        defaults.removeObject(forKey: key)
        XCTAssertTrue(SteamControllerPreferences.isEnabled)
        SteamControllerPreferences.setEnabled(false)
        XCTAssertFalse(SteamControllerPreferences.isEnabled)
        if let previous {
            defaults.set(previous, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private func decode(_ data: Data, reportID: UInt8? = nil, options: SteamInputOptions = .standard) throws -> SteamGamepadState {
        try XCTUnwrap(SteamControllerGATT.parseState(data, reportID: reportID, options: options))
    }

    /// 45-byte state body. Pad axes sit at the 0x45 / 0x42 offsets.
    private func packet(buttons: UInt32 = 0, lt: Int16 = 0, rt: Int16 = 0,
                        lx: Int16 = 0, ly: Int16 = 0, rx: Int16 = 0, ry: Int16 = 0,
                        lpx: Int16 = 0, lpy: Int16 = 0, rpx: Int16 = 0, rpy: Int16 = 0,
                        seq: UInt8 = 1) -> Data {
        var bytes = [UInt8](repeating: 0, count: 45)
        bytes[0] = seq
        writeU32(buttons, into: &bytes, at: 1)
        writeI16(lt, into: &bytes, at: 5)
        writeI16(rt, into: &bytes, at: 7)
        writeI16(lx, into: &bytes, at: 9)
        writeI16(ly, into: &bytes, at: 11)
        writeI16(rx, into: &bytes, at: 13)
        writeI16(ry, into: &bytes, at: 15)
        writeI16(lpx, into: &bytes, at: 17)
        writeI16(lpy, into: &bytes, at: 19)
        writeI16(rpx, into: &bytes, at: 23)
        writeI16(rpy, into: &bytes, at: 25)
        return Data(bytes)
    }

    private func writeU32(_ value: UInt32, into bytes: inout [UInt8], at offset: Int) {
        bytes[offset] = UInt8(value & 0xFF)
        bytes[offset + 1] = UInt8((value >> 8) & 0xFF)
        bytes[offset + 2] = UInt8((value >> 16) & 0xFF)
        bytes[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    private func writeI16(_ value: Int16, into bytes: inout [UInt8], at offset: Int) {
        let bits = UInt16(bitPattern: value)
        bytes[offset] = UInt8(bits & 0xFF)
        bytes[offset + 1] = UInt8(bits >> 8)
    }
}
