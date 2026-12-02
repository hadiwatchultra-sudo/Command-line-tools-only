# Vendored: GodotSteam 4.22 GDExtension

Steamworks for the official Godot editor — not a custom GodotSteam editor
build. Sits behind the FlockbayRooms `MultiplayerPeer` seam, and
it is the only GDExtension the addon ships: when the game is a Steam
app the peer is `SteamMultiplayerPeer` (`create_host` sets unique id 1).

- Upstream: https://codeberg.org/godotsteam/godotsteam (GitHub archived 2026-08-22)
- Release tag: `v4.22-gde` — "Godot 4.4+ - Steamworks 1.65 - GodotSteam GDExtension 4.22 Stable" (2026-08-22)
- Source archive: `godotsteam-4.22-gdextension-plugin-4.4.zip` from
  https://codeberg.org/godotsteam/godotsteam/releases/download/v4.22-gde/godotsteam-4.22-gdextension-plugin-4.4.zip
- sha256 of that archive:
  `9095440e9ddc253946083a9ef59fd030d51ffdf495ee6ec552f52451f6e288c2`
  (downloaded and hashed 2026-08-31; the archive itself is not committed)
- License: MIT (`license.md`, Copyright (c) 2015-Current | GP Garcia, Chris
  Ridenour, and Contributors)
- `libsteam_api` / `steam_api64.dll` / `libsteam_api.dylib` are Valve's
  Steamworks redistributable, shipped by GodotSteam in that zip. Not our code.

## What was kept, what was trimmed

Kept from the archive's `addons/godotsteam/`, relocated under
`addons/flockbay_rooms/godotsteam/` so Play copies one addon root. Library
paths in `godotsteam.gdextension` were rewritten to be relative to this
file (upstream used `res://addons/godotsteam/…`).

- macOS universal debug/release dylibs + `libsteam_api.dylib`
- Windows x86_64 debug/release dlls + `steam_api64.dll`
- Linux x86_64 debug/release sos + `libsteam_api.so`
- `license.md`

Trimmed: Android, Linux 32-bit, Linux arm64, Windows 32-bit, non-universal
macOS dylibs, and the editor updater plugin (`godotsteam_plugin.gd`,
`plugin.cfg`, `editor/`). The updater is a second plugin and phones home;
this ticket is one addon, one seam. Flockbay ships Mac and Windows; Linux
natives stay because GodotSteam 4.22 ships them and a missing Linux `.so`
would be a silent load failure there.

## App ID 480

Spacewar is the engineering check only. Never write `steam_appid.txt` into
this folder or into a shipping export (Valve forbids shipping that file).
The harness may pass `--flockbay-steam-app-id=480` on the command line.

## Mac binaries re-signed by Flockbay

The macOS `.dylib` / `.framework` files here carry Flockbay's Developer ID
Application signature (team RD6JZZRJE5, hardened runtime, timestamped) over
the upstream bytes. Apple notarization refuses unsigned nested Mach-O inside
the app, and these travel to Mac installs in `stage-addons/flockbay_rooms-vendor-<ver>.zip`,
built from this directory by the rooms vendor-zip script.
The code is unchanged; only the signature blob was added. Windows and Linux
files are untouched.
