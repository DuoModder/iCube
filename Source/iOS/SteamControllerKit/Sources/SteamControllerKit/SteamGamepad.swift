import Foundation

/// Xbox-style names for one 2026 Steam Controller.
///
/// `south` is the bottom face button (Xbox A). `east` is the right face button
/// (Xbox B). `menu` is start / plus. `view` is back / minus. `guide` is the
/// Steam button.
public enum SteamGamepadButton: String, CaseIterable, Sendable, Hashable {
    case south, east, west, north
    case leftBumper, rightBumper
    case leftStick, rightStick
    case menu, view, guide, quickAccess
    case dpadUp, dpadDown, dpadLeft, dpadRight
}

/// Where one rear grip button goes. `nil` means the grip does nothing.
public struct SteamBackButtonMap: Equatable, Sendable {
    public var l4: SteamGamepadButton?
    public var r4: SteamGamepadButton?
    public var l5: SteamGamepadButton?
    public var r5: SteamGamepadButton?

    /// Rear grips stay off the face buttons. SDL reports them as their own buttons.
    public static let standard = SteamBackButtonMap()

    /// Optional map for an app that only has a normal gamepad: L4 and R4 click
    /// the sticks, L5 is the bottom face button, and R5 is the right face button.
    public static let normalGamepad = SteamBackButtonMap(l4: .leftStick, r4: .rightStick, l5: .south, r5: .east)

    public init(l4: SteamGamepadButton? = nil, r4: SteamGamepadButton? = nil,
                l5: SteamGamepadButton? = nil, r5: SteamGamepadButton? = nil) {
        self.l4 = l4
        self.r4 = r4
        self.l5 = l5
        self.r5 = r5
    }
}

/// How a raw report becomes a gamepad. The defaults match a normal controller:
/// real sticks win, and the trackpads fill in when a stick is idle.
public struct SteamInputOptions: Equatable, Sendable {
    public var backButtons: SteamBackButtonMap
    /// Touches on the right trackpad move the right stick while that stick is
    /// near the center. A click is the right stick button.
    public var rightTrackpadIsRightStick: Bool
    /// A click on the left trackpad is the D-pad in the direction of the touch,
    /// or the left stick button when the touch is in the center.
    public var leftTrackpadClickIsDpad: Bool

    public static let standard = SteamInputOptions()

    public init(backButtons: SteamBackButtonMap = .standard,
                rightTrackpadIsRightStick: Bool = false,
                leftTrackpadClickIsDpad: Bool = false) {
        self.backButtons = backButtons
        self.rightTrackpadIsRightStick = rightTrackpadIsRightStick
        self.leftTrackpadClickIsDpad = leftTrackpadClickIsDpad
    }
}

/// One stick, each axis from -1 to 1. Positive Y is up.
public struct SteamStick: Equatable, Sendable {
    public var x: Float
    public var y: Float
    public static let center = SteamStick(x: 0, y: 0)

    public init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }
}

/// One sample from the pad, already scaled for a game.
public struct SteamGamepadState: Equatable, Sendable {
    public var pressed: Set<SteamGamepadButton>
    public var leftStick: SteamStick
    public var rightStick: SteamStick
    /// 0 at rest, 1 fully pulled.
    public var leftTrigger: Float
    /// 0 at rest, 1 fully pulled.
    public var rightTrigger: Float
    public var sequence: UInt8

    public init(pressed: Set<SteamGamepadButton> = [],
                leftStick: SteamStick = .center,
                rightStick: SteamStick = .center,
                leftTrigger: Float = 0,
                rightTrigger: Float = 0,
                sequence: UInt8 = 0) {
        self.pressed = pressed
        self.leftStick = leftStick
        self.rightStick = rightStick
        self.leftTrigger = leftTrigger
        self.rightTrigger = rightTrigger
        self.sequence = sequence
    }

    public func isPressed(_ button: SteamGamepadButton) -> Bool {
        pressed.contains(button)
    }

    public static let idle = SteamGamepadState()
}

/// Battery percentage reported by the pad.
public struct SteamBattery: Equatable, Sendable {
    public var percent: Int
    public var charging: Bool

    public init(percent: Int, charging: Bool) {
        self.percent = percent
        self.charging = charging
    }
}

/// One connected pad. `state` is the latest sample.
public struct SteamController: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var state: SteamGamepadState
    public var battery: SteamBattery?
    /// SDL gamepad slot. The first connected pad is 0.
    public var sdlSlot: Int

    public init(id: UUID, name: String, state: SteamGamepadState, battery: SteamBattery? = nil, sdlSlot: Int = 0) {
        self.id = id
        self.name = name
        self.state = state
        self.battery = battery
        self.sdlSlot = sdlSlot
    }
}

/// Saved switch for the driver. Missing means on.
public enum SteamControllerPreferences {
    public static let enabledKey = "SteamControllerKit.enabled"
    public static let changedNotification = Notification.Name("SteamControllerKit.enabledChanged")

    public static var isEnabled: Bool {
        if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: enabledKey)
    }

    public static func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: enabledKey)
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }
}

/// Valve's GATT ids for the 2026 pad, and the pure report decoder.
public enum SteamControllerGATT {
    public static let service = "100F6C32-1735-4313-B402-38567131E5F3"
    public static let settings = "100F6C34-1735-4313-B402-38567131E5F3"
    public static let stateReport = "100F6C77-1735-4313-B402-38567131E5F3"
    public static let batteryReport = "100F6C78-1735-4313-B402-38567131E5F3"
    public static let inputReport = "100F6C7A-1735-4313-B402-38567131E5F3"
    public static let timestampedInputReport = "100F6C7C-1735-4313-B402-38567131E5F3"

    public static let stateReportID: UInt8 = 0x42
    public static let batteryReportID: UInt8 = 0x43
    public static let inputReportID: UInt8 = 0x45
    public static let timestampedInputReportID: UInt8 = 0x47

    public static let payloadLength = 45

    /// Settings message that turns lizard mode off.
    ///
    /// SDL's Triton driver writes a feature report whose first byte is the HID
    /// report id. The bytes after that are this message: command
    /// `ID_SET_SETTINGS_VALUES` (0x87), one 3-byte setting, setting number 9
    /// (`SETTING_LIZARD_MODE`), value 0 (`LIZARD_MODE_OFF`). The Bluetooth
    /// settings characteristic is that message without the HID report id.
    /// Repeat it about every three seconds. The pad turns lizard mode back on
    /// by itself if the write stops.
    public static func lizardModeOffCommand() -> Data {
        var bytes = [UInt8](repeating: 0, count: 63)
        bytes[0] = 0x87
        bytes[1] = 0x03
        bytes[2] = 0x09
        return Data(bytes)
    }

    public static func isValveName(_ name: String?) -> Bool {
        let folded = (name ?? "").lowercased()
        return folded.contains("steam") || folded.contains("valve")
    }

    /// Decode one state notification. `reportID` is the id implied by the
    /// characteristic when the bytes themselves have no leading id.
    /// Returns nil when the buffer is too short or the id is not a state report.
    public static func parseState(_ data: Data,
                                  reportID: UInt8? = nil,
                                  options: SteamInputOptions = .standard) -> SteamGamepadState? {
        let bytes = [UInt8](data)
        guard let body = stateBody(bytes, hintedID: reportID) else { return nil }
        guard body.bytes.count >= payloadLength else { return nil }
        let raw = body.bytes

        let buttons = readU32(raw, 1)
        var pressed = Set<SteamGamepadButton>()
        func hold(_ mask: UInt32, _ button: SteamGamepadButton) {
            if buttons & mask != 0 { pressed.insert(button) }
        }
        hold(0x0000_0001, .south)
        hold(0x0000_0002, .east)
        hold(0x0000_0004, .west)
        hold(0x0000_0008, .north)
        hold(0x0000_0200, .rightBumper)
        hold(0x0008_0000, .leftBumper)
        hold(0x0000_0040, .menu)
        hold(0x0000_4000, .view)
        hold(0x0000_8000, .leftStick)
        hold(0x0000_0020, .rightStick)
        hold(0x0000_2000, .dpadUp)
        hold(0x0000_0400, .dpadDown)
        hold(0x0000_1000, .dpadLeft)
        hold(0x0000_0800, .dpadRight)
        if buttons & 0x0001_0000 != 0 { pressed.insert(.guide) }
        if buttons & 0x0000_0010 != 0 { pressed.insert(.quickAccess) }
        if let button = options.backButtons.l4, buttons & 0x0002_0000 != 0 { pressed.insert(button) }
        if let button = options.backButtons.r4, buttons & 0x0000_0080 != 0 { pressed.insert(button) }
        if let button = options.backButtons.l5, buttons & 0x0004_0000 != 0 { pressed.insert(button) }
        if let button = options.backButtons.r5, buttons & 0x0000_0100 != 0 { pressed.insert(button) }

        let rawLeft = readI16(raw, 5)
        let rawRight = readI16(raw, 7)
        // The click bits are separate from the analog pull. The axis follows the
        // analog value, the same way SDL reports the trigger axes.
        let leftTrigger = triggerLevel(raw: rawLeft)
        let rightTrigger = triggerLevel(raw: rawRight)

        let left = SteamStick(x: stickAxis(readI16(raw, 9)), y: stickAxis(readI16(raw, 11)))
        var right = SteamStick(x: stickAxis(readI16(raw, 13)), y: stickAxis(readI16(raw, 15)))
        let pads = trackpads(raw, reportID: body.id)
        let rightTouched = buttons & 0x0020_0000 != 0
        let rightPadClick = buttons & 0x0040_0000 != 0
        let leftPadClick = buttons & 0x0400_0000 != 0

        if options.rightTrackpadIsRightStick {
            let rx = readI16(raw, 13)
            let ry = readI16(raw, 15)
            if rightTouched, abs(Int(rx)) < 4000, abs(Int(ry)) < 4000 {
                right = SteamStick(x: stickAxis(pads.rightX), y: stickAxis(pads.rightY))
            }
            if rightPadClick { pressed.insert(.rightStick) }
        }
        if options.leftTrackpadClickIsDpad, leftPadClick {
            let threshold: Int16 = 8000
            var aimed = false
            if pads.leftY > threshold { pressed.insert(.dpadUp); aimed = true }
            else if pads.leftY < -threshold { pressed.insert(.dpadDown); aimed = true }
            if pads.leftX > threshold { pressed.insert(.dpadRight); aimed = true }
            else if pads.leftX < -threshold { pressed.insert(.dpadLeft); aimed = true }
            if !aimed { pressed.insert(.leftStick) }
        }

        return SteamGamepadState(pressed: pressed, leftStick: left, rightStick: right,
                                 leftTrigger: leftTrigger, rightTrigger: rightTrigger,
                                 sequence: raw[0])
    }

    /// Battery notification. `nil` when fewer than two payload bytes are present.
    /// Charge state 2 means charging. The level is clamped to 0...100.
    public static func parseBattery(_ data: Data) -> SteamBattery? {
        var bytes = [UInt8](data)
        if bytes.count >= 3, bytes[0] == batteryReportID {
            bytes.removeFirst()
        }
        guard bytes.count >= 2 else { return nil }
        return SteamBattery(percent: min(100, Int(bytes[1])), charging: bytes[0] == 2)
    }

    /// Full-scale stick axis. The hardware uses the signed 16-bit range.
    public static func stickAxis(_ raw: Int16) -> Float {
        if raw <= -32767 { return -1 }
        if raw >= 32767 { return 1 }
        return Float(raw) / 32767
    }

    /// Trigger axis. 0...32767 maps to 0...1.
    public static func triggerLevel(raw: Int16) -> Float {
        if raw <= 0 { return 0 }
        let steps = (Int(raw) * 255 + 16383) / 32767
        return Float(min(255, max(0, steps))) / 255
    }

    private struct Body {
        var id: UInt8
        var bytes: [UInt8]
    }

    private static func stateBody(_ bytes: [UInt8], hintedID: UInt8?) -> Body? {
        let known: Set<UInt8> = [stateReportID, inputReportID, timestampedInputReportID]
        if bytes.count >= payloadLength + 1, let hintedID, bytes[0] == hintedID, known.contains(hintedID) {
            return Body(id: hintedID, bytes: Array(bytes.dropFirst()))
        }
        if hintedID == nil, bytes.count >= payloadLength + 1, let first = bytes.first, known.contains(first) {
            return Body(id: first, bytes: Array(bytes.dropFirst()))
        }
        let id = hintedID ?? inputReportID
        guard bytes.count >= payloadLength, known.contains(id) else { return nil }
        return Body(id: id, bytes: bytes)
    }

    private struct Pads {
        var leftX: Int16
        var leftY: Int16
        var rightX: Int16
        var rightY: Int16
    }

    /// Report 0x47 inserts a 16-bit trackpad timestamp before the pad axes.
    private static func trackpads(_ raw: [UInt8], reportID: UInt8) -> Pads {
        let origin = reportID == timestampedInputReportID ? 19 : 17
        return Pads(leftX: readI16(raw, origin), leftY: readI16(raw, origin + 2),
                    rightX: readI16(raw, origin + 6), rightY: readI16(raw, origin + 8))
    }

    private static func readU16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readI16(_ bytes: [UInt8], _ offset: Int) -> Int16 {
        Int16(bitPattern: readU16(bytes, offset))
    }

    private static func readU32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}
