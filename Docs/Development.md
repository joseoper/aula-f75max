# Development guide: AULA Studio

Developer documentation for AULA Studio — an unofficial, open-source macOS
app (SwiftPM, SwiftUI + IOKit/CoreBluetooth) for the AULA F75 Max keyboard,
controlling lighting, the 128×128 TFT screen, clock, settings, profiles and
battery over USB-C and the 2.4G receiver. For a user-facing overview see
[README.md](../README.md); for byte-level protocol facts see
[Hardware-Protocol-Notes.md](Hardware-Protocol-Notes.md).

## Contents

- [Architecture & targets](#architecture--targets)
- [Building, running, testing](#building-running-testing)
- [Demo mode](#demo-mode)
- [`aulactl` reference](#aulactl-reference)
- [Hardware validation workflow](#hardware-validation-workflow)
- [Connection matrix](#connection-matrix)
- [Persistence map](#persistence-map)
- [Localization workflow](#localization-workflow)
- [Adding a hardware command](#adding-a-hardware-command)
- [Display pipeline](#display-pipeline)
- [Known limitations & open questions](#known-limitations--open-questions)
- [Documentation index](#documentation-index)

## Architecture & targets

| Target | Role |
|---|---|
| `AulaKit` | Hardware + domain layer. **No UI** (no SwiftUI import). HID drivers, protocol packet builders, display encoding, widgets, keymap, RGB models, Bluetooth battery/alerts. Unit-tested. |
| `AulaDesignSystem` | Design tokens (palette, spacing, radius, typography, motion) and reusable SwiftUI components, incl. `ToastCenter`. Knows nothing about keyboards. |
| `AULAStudio` | The macOS app (executable). Composition root, services, navigation, features. |
| `aulactl` | Developer CLI for HID diagnostics and hardware validation (depends only on `AulaKit`). |
| `AulaKitTests` / `AulaDesignSystemTests` | swift-testing suites: **115 + 4 tests**. |

**Dependency rule:** `AULAStudio → AulaKit + AulaDesignSystem`; `AulaKit`
and `AulaDesignSystem` **never import each other** (`aulactl → AulaKit` only).
Declared in [Package.swift](../Package.swift); sources live under `Sources/`.

### `AulaKit` (`Sources/AulaKit/`)

| Directory | Contents |
|---|---|
| `HID/` | `WiredKeyboardDriver` (USB-C: lighting, settings, clock, screen), `DongleKeyboardDriver` (2.4G: lighting, performance settings, battery), `HIDDeviceMonitor`, `HIDEndpoint`, `KeyEventMonitor`, `AulaDeviceIdentifiers`, `IOHIDDevice+Properties` |
| `Bluetooth/` | `BluetoothKeyboardMonitor` (battery + firmware via GATT, read/notify only) and `BatteryAlertMonitor` (low-battery threshold/hysteresis, single-shot with re-arm) |
| `Protocol/` | Pure packet builders: `AulaWiredProtocol` (64-byte USB-C feature reports, ack protocol) and `AulaDongleProtocol` (32-byte 2.4G reports + checksum). Golden-byte tested. |
| `Display/` | `DisplayEncoder` (128×128 RGB565 LE stream, fit modes, `CropTransform`, `PlaybackSpeed`, delay normalisation) |
| `Widgets/` | `SystemWidgetRenderer` (CPU/MEM/BAT/TMP bars) and `WatchfaceRenderer` (analog + digital clock frames) — pure frame generators |
| `Keymap/` | `HIDUsage`, `KeyboardLayout`, `Layouts/F75MaxLayout` (81 keys, knob, display) |
| `RGB/` | `LEDColor`, `LightingSettings`/`LightingMode` (20 firmware effects, 0–19), `LightingPreviewEngine` |
| `Models/` | `KeyboardSettings` (response level, sleep time, Win/Alt+F4/Alt+Tab locks, Fn switch) |

### `AulaDesignSystem` (`Sources/AulaDesignSystem/`)

`Tokens/` (`Palette`, `Tokens`, `Typography`), `Styles/ButtonStyles`, and
`Components/` (`Card`, `Controls`, `ColorControls`, `BatteryGauge`,
`BatteryRing`, `StatCard`, `KnobDial`, `FloatingInspector`, `Toast` incl.
`ToastCenter`).

### `AULAStudio` (`Sources/AULAStudio/`)

| Directory | Contents |
|---|---|
| `App/` | `AULAStudioApp` (`@main`) and `AppEnvironment` — the composition root: builds every service and injects it via the SwiftUI environment. Views never create services themselves. |
| `Services/` | `KeyboardStore` (`@Observable`, `@MainActor` state), `KeyboardControl` (USB-C + 2.4G write routing), `GifLibraryStore`, `ProfileStore`, `DisplayPreferences`, `SystemMetricsSampler`, `DemoSources` |
| `Navigation/` | `AppSection`, `RootView`, `AppRouter`, `CommandPalette` (⌘K) |
| `Components/Keyboard/` | `KeyboardStage`, `LEDLightView`, `DisplayScreenPreview` — the on-screen F75 Max renderer |
| `Features/` | `Dashboard` (battery, Key Tester/inspector), `Lighting`, `Display` (incl. GIF library and widgets panels), `Profiles`, `Settings`, `MenuBar`, `Upcoming` |

Data flow: IOKit callbacks on the main run loop → `KeyboardStore` →
views. Hardware sources are injected, so demo mode and tests swap them out.
**Write routing lives in `KeyboardControl`**: it picks the wired or dongle
driver by the connected link kind; screen upload and clock sync are routed
to USB-C only (see the connection matrix below).

`Upcoming/` holds the `UpcomingFeatureView` placeholders for the Keymap,
Macros and Firmware sections — navigation exists, no engine yet.

## Building, running, testing

Needs macOS 15+ and Swift 6 (Xcode or Command Line Tools). All targets go
through the [Makefile](../Makefile):

| Command | Effect |
|---|---|
| `make run` | Fast dev loop: `swift run AULAStudio` (unbundled, no `.app`) |
| `make open` | Release build packaged as `build/AULA Studio.app`, then launched (ad-hoc signed) |
| `make app` | Same packaged app, without launching |
| `make build` | `swift build -c release` (all targets) |
| `make test` | `swift test` (swift-testing; 115 `AulaKit` + 4 `AulaDesignSystem` tests) |
| `make endpoints` | `aulactl endpoints` — list the keyboard's HID interfaces |
| `make keys` | `aulactl keys` — stream live key/knob events (needs Input Monitoring) |
| `make dmg` | Shareable universal DMG in `dist/` via `Scripts/package.sh` (`SIGN_IDENTITY`/`NOTARY_PROFILE` optional) |
| `make icon` | Regenerate `Support/AppIcon.icns` (`Scripts/make-icon.swift`) |
| `make clean` | Remove `.build`, `build/` and `dist/` |

The Makefile handles Command Line Tools quirks automatically: it builds
against the macOS 26 SDK (the 27 SDK's `@State` macro plugin ships only with
Xcode) and passes the swift-testing plugin path explicitly. Prefer `make`
over bare `swift build`/`swift test` on a CLT-only machine.

The `app` target also copies the SwiftPM resource bundles
(`*_*.bundle`) into the packaged `.app` — that is what carries the compiled
`.strings` localizations into the bundle (see
[Localization](#localization-workflow)).

## Demo mode

No keyboard needed; nothing is written to hardware:

- `AULA_DEMO=1 make run` (environment variable), or
- **Settings → Developer → Demo keyboard** toggle (`demoMode` preference).

`AppEnvironment.live()` checks both and builds `KeyboardStore(demo:)` with
demo sources (`DemoSources`) instead of real HID/Bluetooth transports.

## `aulactl` reference

Developer CLI (`Sources/aulactl/main.swift`, depends on `AulaKit` only).
Run via `make endpoints` / `make keys`, or `.build/debug/aulactl …` after a
build. Global flags: `--trace` (print every packet sent/reply received),
`--exchange` (read a reply after every packet), `--slow` (150 ms between
packets that don't read a reply).

| Command | Link | Effect |
|---|---|---|
| `aulactl endpoints` | — | List every HID interface of the keyboard, grouped by link, with capabilities |
| `aulactl keys` | any | Stream live key/knob events (needs Input Monitoring permission for the terminal) |
| `aulactl clock [--12h]` | USB-C | Set the keyboard display clock to this Mac's time (`--12h` sends hour 1–12) |
| `aulactl rgb <mode> [#RRGGBB] [brightness 1-5] [speed 1-5]` | USB-C | Set a firmware lighting effect (mode 0–19) |
| `aulactl settings [--response 1-5] [--sleep 0-3] [--no-win] [--no-altf4] [--no-alttab] [--fn-switch]` | USB-C | Write response level, sleep time (0 never, 1=1m, 2=5m, 3=30m) and key locks |
| `aulactl upload <image-or-gif> [fit\|fill\|stretch]` | USB-C | Upload a picture/animated GIF to the 128×128 screen |
| `aulactl dongle battery` | 2.4G | Query battery level through the receiver (`05AC:024F`); prints the percent |
| `aulactl dongle rgb <mode> [#RRGGBB] [brightness 1-5] [speed 1-5]` | 2.4G | Set a lighting effect through the receiver |
| `aulactl raw "<hex>" ["<hex>" …]` | USB-C | Research only: send arbitrary 64-byte packets, reading a reply after each. **Never paste commands from untrusted sources.** |

## Hardware validation workflow

Never ship a command on builder tests alone: every new hardware command
must be applied to a real keyboard and the visible/reported effect recorded
in [Hardware-Protocol-Notes.md](Hardware-Protocol-Notes.md) (see
[CONTRIBUTING.md](../CONTRIBUTING.md): packet builder + golden-byte tests,
verified on real hardware before release; no firmware flashing, no vendor
files/code/secrets).

Order of checks for a new/changed command:

1. **Endpoints** — `make endpoints` confirms which link/interface is
   present (`0C45:800A` USB-C, `05AC:024F` 2.4G) and its report sizes.
2. **Read-only query first** — e.g. `aulactl dongle battery` (2.4G) proves
   the transport, checksum and reply parsing before any visible write.
3. **Smallest visible write** — e.g. `aulactl dongle rgb 1 '#FF0000' 5 3`
   (static red): unmistakable on the physical keys, easy to undo.
4. **App route** — `make open`, then re-apply via the app surface
   (Lighting tab, Dashboard battery) to prove the same builder through
   `KeyboardControl` routing, not just the CLI driver.
5. **Log it** — add a dated entry to Hardware-Protocol-Notes.md with the
   exact command, reply/effect observed, and anything still *not* observed.
   Add `--trace` to any `aulactl` command to capture the packets.

Worked example (2026-12-12, 2.4G dongle): `aulactl dongle battery` →
`91%`, and `aulactl dongle rgb 1 '#FF0000' 5 3` → static red on the
keyboard, followed by the same result in the app's Lighting tab and
Dashboard battery after `make open`. Full entry in
[Hardware-Protocol-Notes.md](Hardware-Protocol-Notes.md).

## Connection matrix

| Capability | USB-C | 2.4G dongle | Bluetooth |
|---|---|---|---|
| Lighting | ✅ | ✅ | ❌ no config channel |
| Settings (response/sleep/locks) | ✅ | ✅ (performance report) | ❌ |
| Clock sync | ✅ | ❌ undocumented — USB-C only | ❌ |
| Screen upload | ✅ | ❌ undocumented — USB-C only | ❌ |
| Battery | n/a (live) | ✅ live query + <15% low-battery alerts | ✅ live (GATT notify) |
| Key events / live preview | ✅ | ✅ | ✅ |

Facts: the dongle (`05AC:024F`) uses command page `0xFF59` and data page
`0xFF60` with 32-byte output reports (byte 31 = checksum). Over Bluetooth
the keyboard exposes no configuration channel (verified — the HID
descriptor has no vendor output/feature report), so Bluetooth is
battery + key events only. Screen upload and clock over 2.4G are
undocumented and **not implemented**; the app routes those writes to USB-C.
See [Hardware-Protocol-Notes.md](Hardware-Protocol-Notes.md) for layouts.

Known unconfirmed assumptions in the dongle driver (documented in code,
not yet observed on hardware):

- **35 ms send pacing** between reports, borrowed from the wired driver;
  there is no dongle-specific timing evidence yet.
- The battery reply may arrive on **either `0xFF59` or `0xFF60`**, so the
  transport listens to both pages.
- `GameModeSettings.enabled` is derived as **"any lock on"**
  (`KeyboardControl.gameModeSettings(from:)`) — there is no standalone
  game-mode toggle in `KeyboardSettings`.

## Persistence map

### `UserDefaults` (app)

| Key | Type | Owner / meaning |
|---|---|---|
| `keyboard.settings.v1` | `Data` (JSON) | `KeyboardControl` — last `KeyboardSettings` written |
| `keyboard.autoSyncClock` | `Bool` | `KeyboardControl` — sync clock on USB-C connect (default on) |
| `keyboard.lastClockSync` | `Date` | `KeyboardControl` — last successful clock sync |
| `keyboard.twelveHourClock` | `Bool` | `KeyboardControl` — send hour as 1–12 |
| `display.lastGIFFileName.v1` | `String` | `DisplayPreferences` — library-relative GIF filename |
| `display.fitMode.v1` | `String` | `DisplayPreferences` — `DisplayEncoder.FitMode` raw value |
| `display.playbackSpeed.v1` | `Double` | `DisplayPreferences` — `PlaybackSpeed` factor |
| `display.crop.v1` | `Data` (JSON) | `DisplayPreferences` — encoded `CropTransform` |

`DisplayPreferences` (`Sources/AULAStudio/Services/DisplayPreferences.swift`)
centralises all four `display.*` keys: it reads them with the same
fallbacks the Display screen historically used, and `save()` writes them
back (optionally tagged with an origin `UUID` so views can tell their own
writes apart). Profiles snapshot these same values (see below).

Additional app/store preferences also live in `UserDefaults`: the last
lighting settings (`lighting.v1`), legend mode (`legendMode`), the last
battery reading (`battery.lastReading.v1`) in `KeyboardStore`, and the
simple preference keys in `AppEnvironment.PreferenceKey` (`appearance`,
`accentFollowsLighting`, `showMenuBarIcon`, `demoMode`, `timeFormat`).

### Application Support — `~/Library/Application Support/AULAStudio/`

| Path | Contents |
|---|---|
| `profiles.json` | `ProfileStore` — all keyboard profiles (see below) |
| `GifLibrary/` | `GifLibraryStore` — copied GIFs, PNG thumbnails, and `library.json` metadata (favourite flag, dates, display name) |

**Profiles snapshot lighting + keyboard settings + display** (fit mode,
playback speed, crop, last GIF) in one record, applied in a single click.
The built-ins **Default** and **Gaming** are seeded, renamable and
duplicable, but **non-deletable** (`isBuiltIn`); user profiles support
full create/rename/duplicate/delete. Saved profile names are stored data
and deliberately not localized (see below).

## Localization workflow

- `defaultLocalization: "en"` is set in [Package.swift](../Package.swift).
  Each target with UI/domain strings ships `Resources/Localizable.xcstrings`:
  **AULAStudio 340 keys, AulaKit 70, AulaDesignSystem 14 — every key has
  `en` and `es`**.
- SwiftUI view literals (`Text("…")`, `Label`, etc.) auto-localize from the
  calling target's catalog — no plumbing needed.
- Non-view strings (services, models) use
  `String(localized: "…", bundle: .module)` so they resolve against the
  *owning target's* bundle, not the app's.

**To add a string:** write it as a literal in the view (or
`String(localized:bundle:)` outside views), then add the key to that
target's `Localizable.xcstrings` with both `en` and `es` entries. Keep the
key in the catalog of the target that owns the code — a key missing from a
catalog silently falls back to the literal.

**Deliberately unlocalized** (don't "fix" these):

- `aulactl` CLI output (developer tool).
- `HIDUsage` technical names (errno-style identifiers, not UI copy).
- On-keyboard glyphs rendered for the physical legends (`MAC`/`WIN`/`A`).
- Widget 3×5 labels `CPU`/`MEM`/`BAT`/`TMP` on the 128×128 screen.
- Stored-data names (the built-in *Default*/*Gaming* profiles) — user
  data isn't translated.

`make app` copies the SwiftPM `*.bundle` resource bundles into the
packaged `.app`, so the compiled `en.lproj`/`es.lproj` `.strings` ship
with the release build (also under `make open`).

## Adding a hardware command

Checklist (the repo rule: *no raw byte arrays in feature code*):

1. **Figure out the bytes on hardware you own.** Observe single-setting
   changes, capture the traffic, and write the layout down in
   [Hardware-Protocol-Notes.md](Hardware-Protocol-Notes.md) first
   (facts only — no vendor code; see [CONTRIBUTING.md](../CONTRIBUTING.md)).
2. **Typed builder in `AulaKit/Protocol`** (`AulaWiredProtocol` for
   64-byte USB-C feature reports, `AulaDongleProtocol` for 32-byte 2.4G
   reports): a pure function returning `[UInt8]`, checksum included where
   the link requires it. No I/O, no UI types.
3. **Golden-byte tests** in `Tests/AulaKitTests/` (`WiredProtocolTests` /
   `DongleProtocolTests` pattern): assert the exact expected byte array,
   including ack/exchange steps where the flow has them. `make test` must
   pass.
4. **Driver method + routing**: add the send to `WiredKeyboardDriver` or
   `DongleKeyboardDriver`, then expose it through `KeyboardControl` so
   the app picks the right transport per link (and refuses the write on
   links that don't support it, e.g. screen/clock stay USB-C-only).
5. **Validate on real hardware** following the
   [workflow above](#hardware-validation-workflow) (`aulactl` first —
   add a subcommand if needed — then the app), and log the dated result
   in Hardware-Protocol-Notes.md, including what was *not* observed.
6. **Release hygiene**: nothing vendor-supplied (files, code, firmware,
   images, secrets) gets committed; no firmware flashing, ever. If the
   command touches storage blocks, the factory-reset path in the safety
   rules of Hardware-Protocol-Notes.md applies first.

## Display pipeline

`DisplayEncoder` turns an image/GIF into the firmware stream
(`Sources/AulaKit/Display/DisplayEncoder.swift`):

- **Encoding**: 128×128 pixels, RGB565 little-endian, per frame
  (32 768 bytes). Stream = **256-byte header** followed by frame data in
  4096-byte chunks. Header byte 0 is the frame count; the following bytes
  are per-frame delays in **2 ms units** (seconds × 500 internally),
  followed by the payload.
- **Frame cap**: the firmware accepts at most **255 frames**. Longer
  animations are **downsampled uniformly** (evenly spaced indices,
  first/last included) with **accumulated delays** — skipped frames fold
  their delay into the next kept frame, leftover into the last — so total
  duration is preserved. Every delay is then clamped to **30–500 ms**
  (`normalizedDelayMilliseconds`); the UI notes this normalisation,
  because very fast web GIFs (0–20 ms) play slower than authored.
- **Crop**: `CropTransform` (zoom 1–4×, pan clamped so the source never
  reveals uncovered edges). The Stretch fit mode ignores the crop
  (documented in code); Fit/Fill honour it.
- **Playback speed**: `PlaybackSpeed` factors **0.5× / 1× / 1.5× / 2×**,
  applied by dividing/rounding frame delays before the 30–500 ms clamp.
- **Upload**: chunks go out over USB-C `0xFF68` (4096-byte output
  reports, each acknowledged by an input report) inside the wired
  begin/select/apply handshake. The same verified path carries the
  `SystemWidgetRenderer` and `WatchfaceRenderer` frames built by the
  Widgets panel. Upload progress and the last image/settings are
  persisted (see [Persistence](#persistence-map)).

## Known limitations & open questions

- **System widget temperature is always `nil`** — there is no clean
  public API for CPU temperature on macOS, so `SystemMetricsSampler`
  never fabricates one; the TMP bar simply doesn't render. CPU (Mach
  ticks), memory (`vm_statistics64`) and battery are real.
- **Profiles**: built-ins *Default*/*Gaming* are non-deletable (they can
  be renamed/duplicated/applied). Everything else is full CRUD.
- **Keymap / Macros / Firmware sections are still placeholders**
  (`UpcomingFeatureView`); on-board keymap blocks (`04 11`, `04 27`) have
  unknown layouts, and firmware update stays blocked (no vendor images/DFU).
- **Not notarized**: the distributed app is ad-hoc signed; first launch
  needs System Settings → Privacy & Security → **Open Anyway** (see
  [README.md](../README.md)).
- **Still not observed on hardware** (as of 2026-12-12): response/sleep/
  game-mode reports firing over 2.4G, the <15% low-battery alert actually
  triggering, and any display-over-2.4G or clock-over-2.4G behaviour
  (undocumented, not implemented). Open protocol questions (per-key RGB,
  on-board keymap, BLE FEE0/FEE1, lighting read-back…) live in
  [Hardware-Protocol-Notes.md](Hardware-Protocol-Notes.md#open-questions--phase-4-capture-plan).

## Operating the keyboard through an agent

Any AI coding agent working on this machine can operate the keyboard
end-to-end through `aulactl` — no GUI, launch agents, or resident
processes. [`AGENTS.md`](../AGENTS.md) (repo root) is the canonical
instruction file: intent→command map («pon este GIF» →
`aulactl screen <path>`, «¿qué batería tengo?» → `aulactl battery`,
lighting/settings/profiles/widget commands), link detection
(`aulactl status`), wired-only features (screen, clock), the
persisted-vs-read-back honesty rule, and troubleshooting. New
agent-facing capabilities should be added as typed `aulactl`
commands and registered in `AGENTS.md` in the same change.

## Documentation index

| Doc | What it covers |
|---|---|
| [README.md](../README.md) | User overview, download, features, connection modes, architecture sketch |
| [Hardware-Protocol-Notes.md](Hardware-Protocol-Notes.md) | Verified byte layouts (USB-C, 2.4G, Bluetooth GATT), handshake/acks, validation log, open questions, safety rules |
| [01-UX-Architecture.md](01-UX-Architecture.md) | Phase 1 UX architecture: IA, flows, components, wireframes |
| [02-03-Design-System-and-Visualization.md](02-03-Design-System-and-Visualization.md) | Design system and keyboard visualization phases |
| [Roadmap.md](Roadmap.md) | Phase status and known deviations from the original brief |
| [backlog.md](backlog.md) | Product backlog (Spanish), completed 2026-12-12 |
| [CONTRIBUTING.md](../CONTRIBUTING.md) | PR expectations and legal ground rules (no vendor files/code/secrets, no firmware flashing) |
| [SECURITY.md](../SECURITY.md) | Security policy / private reporting |
| [CHANGELOG.md](../CHANGELOG.md) | Release history |
| [AGENTS.md](../AGENTS.md) | Agent operation instructions (intent→command map, safety rules) |
