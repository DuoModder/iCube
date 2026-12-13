# SteamControllerKit

Vendored into DuoModder/iCube from DuoModder/NX2Apple. The license, credits, and
sources below are the package's own. iCube links it; it does not contain iCube
or Dolphin code.

A small Swift package that reads the 2026 Valve Steam Controller over Bluetooth
and hands your app a normal gamepad.

On iOS the controller pairs, then pretends to be a keyboard and a mouse
("lizard mode"). Apple's GameController framework does not build an extended
gamepad for it, so a game that only asks for `GCController.extendedGamepad`
sees nothing. This package talks to Valve's own Bluetooth service, turns that
keyboard and mouse mode off, and decodes the controller reports.

It does not depend on any game or emulator. NX2Apple is one app that uses it.
The same library can be dropped into another iOS app.

License: **MIT**. See [LICENSE](LICENSE) and [CREDITS.md](CREDITS.md). MIT can
be linked from a GPL-2.0-only app and from a BSD app. The package does not
contain EmuPC's GPL-3.0 code. The decoder follows SDL 3's zlib-licensed
Triton driver (`SDL_hidapi_steam_triton.c`) for the report layout and the
lizard-mode setting. EmuPC is credited only as protocol research.

## Add it to an app

The package lives at the top of this repository. Point Swift Package Manager
at that folder, or copy `SteamControllerKit` into its own repository later
(the folder has its own license, credits, and this readme).

```swift
// Package.swift
.package(path: "../SteamControllerKit")
```

The app target depends on the `SteamControllerKit` product.

iOS needs a reason string or the system will refuse Bluetooth:

```xml
<key>NSBluetoothAlwaysUsageDescription</key>
<string>Uses Bluetooth to play a Steam Controller as a gamepad.</string>
```

The switch `SteamControllerPreferences` is on unless the player turns it off.
The first `start()` asks for Bluetooth permission.

## Samples

```swift
import SteamControllerKit

let pads = SteamControllerCenter()
pads.onGamepadState = { controller in
    // controller.state.pressed is a set of SteamGamepadButton.
    // Sticks are -1...1 (positive Y is up). Triggers are 0...1.
    print(controller.name, controller.state.pressed, controller.state.leftStick)
}
pads.onControllersChange = { list in
    print(list.map(\.name))
}
pads.start()
```

The same events are available through `SteamControllerDelegate` if you would
rather use a delegate than closures. Both are called on the main queue.

`SteamGamepadButton.south` is the bottom face button, `east` the right one,
`west` the left one, and `north` the top one. `menu` is start / plus. `view`
is back / minus. `guide` is the Steam button. `quickAccess` is the QAM button and is not the
guide button. Rear grips are not mixed into the face buttons unless you set
`inputOptions.backButtons`. Trackpads are reported only when you opt in.
See "Bridges for other apps" below. Positive stick Y is up. SDL's own axis
is the opposite sign because SDL treats positive Y as down.

## Bridges for other apps

`addBridge` forwards each sample with setters a port can implement:

- `setButton(_:pressed:slot:)` — Metaspero's `setButton:pressed:`
- `setLeftStick(x:y:slot:)` and `setRightStick(x:y:slot:)` — `setLeftStickX:y:`
- `setTriggers(left:right:slot:)` — `setTriggerL2:r2:`

`slot` is the SDL gamepad index. The first pad is 0, which is what ARMSX2's
SDL3 slots use. `SteamController.sdlSlot` is the same index.
`SteamSDLSlots` stores four slots if you would rather poll than take callbacks.

Buttons are sent only when they change. Sticks and triggers are sent when
their values change. A disconnect sends a release.

Rear grips are not face buttons unless you set
`inputOptions.backButtons` (`.normalGamepad` maps L4/R4 to stick clicks and
L5/R5 to the bottom and right face buttons). Trackpads are not sticks unless
you turn on `rightTrackpadIsRightStick` or `leftTrackpadClickIsDpad`. Both
match SDL's default: the stick fields are the sticks.

## Extended gamepad

Turn this on if the rest of the app already reads `GCController` and you do
not want a second input path:

```swift
pads.publishExtendedGamepad = true
pads.start()
```

On iOS the first connected pad is published as a hidden `GCVirtualController`.
Its `extendedGamepad` has the sticks, triggers, face buttons, bumpers, D-pad,
menu, view, stick clicks, and the Steam button (`buttonHome`). Nothing is
drawn on screen. `pads.extendedController` is that `GCController`, or nil when
no pad is connected. `onExtendedControllerChange` runs when it appears or
goes away. Delta (GameController) and Provenance (`PVControllerManager`) can
watch that controller the same way they watch a DualSense. The app's
`Info.plist` must contain `NSBluetoothAlwaysUsageDescription` or iOS will not
scan.

Only the first pad is published this way. Further pads still arrive through
`onGamepadState`. The bridge exists on iOS. On other platforms the flag is
ignored and the samples are the API.

## Keyboard and mouse

Lizard mode makes iOS deliver key presses and mouse moves. The package writes
Valve's "digital IO off" command as soon as the pad is connected, and repeats
it every three seconds so the pad does not turn lizard mode back on.

It also ignores keyboard and mouse callbacks from a device named like a Steam
or Valve product while a pad session is active, and from a keyboard or mouse
that appears as the session starts when none was connected before. A keyboard
that was already connected, and whose name is not Steam or Valve, is left
alone. `onSystemKeyboardSuppressionChange` tells the app when shell shortcuts
should ignore the keyboard so those keys are not handled twice.

Rumble and gyro are not forwarded.

## Pairing

Turn the controller off. Hold the right bumper, B, and the Steam button for
about ten seconds while turning it on, until the light blinks. In the
phone's Settings, open Bluetooth and tap the controller. Then start the driver.
