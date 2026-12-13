# Credits

SteamControllerKit is an independent implementation. It is MIT licensed so a
GPL-2.0-only app and a BSD app can both link it. No GPL source is included.

The protocol notes come from two public places. Only the first one is a
license this package is allowed to follow:

- **SDL 3** (zlib license), <https://github.com/libsdl-org/SDL>. The driver
  `src/joystick/hidapi/SDL_hidapi_steam_triton.c` and the packed structs in
  `src/joystick/hidapi/steam/controller_structs.h` and
  `controller_constants.h` describe the 2026 pad (Triton / Ibex): report ids
  `0x42`, `0x43`, `0x45`, and `0x47`, the button word, the stick and trigger
  fields, and the settings write that turns lizard mode off
  (`ID_SET_SETTINGS_VALUES` 0x87, setting 9 `SETTING_LIZARD_MODE`, value
  `LIZARD_MODE_OFF`). SDL repeats that write about every three seconds. This
  package reimplements that behavior. It does not copy SDL's source. SDL's
  copyright notice stays in SDL.

- **EmuPC** (GPL-3.0-or-later), <https://github.com/yabdelsa2862-lab/EmuPC>,
  issue #1 and `app/Madeira/SteamController.swift`. That project showed that
  the same pad can be read on iOS with CoreBluetooth service
  `100F6C32-1735-4313-B402-38567131E5F3`, and a player confirmed a real
  controller on releases 1.4.3 and 1.4.4. Because EmuPC is GPL-3.0, and some
  apps that may use this package are GPL-2.0-only, none of EmuPC's source is
  copied here. It is credited for the protocol research only.

The Bluetooth service UUID `100F6C32-1735-4313-B402-38567131E5F3` is Valve's
custom service for this controller. Input characteristics are `100F6C7A`
(report 0x45), `100F6C7C` (report 0x47), and `100F6C77` (report 0x42). Battery
is `100F6C78` (report 0x43). Settings are written to `100F6C34`.

NX2Apple (<https://github.com/LNPANDY/NX2Apple>, MIT) is the first app linked
to this package. The package does not import it.
