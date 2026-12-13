# Changelog

All notable changes to AULA Studio are documented here.
Format based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
versioning follows the app's own releases.

## [Unreleased]

### Added

- **Display engine (EP1):** GIF downsampling for animations over 255 frames with
  accumulated frame delays (EP1-1); GIF library with thumbnails and favourites
  persisted in Application Support (EP1-2); manual pan & zoom crop editor
  (EP1-3); playback speed control 0.5×–2× with 30–500 ms delay normalization
  (EP1-4, BUG-2); last GIF / fit / speed / crop restored across launches (BUG-3).
- **2.4G dongle (EP2):** typed 32-byte packet builders with checksum and
  golden-byte tests, `DongleKeyboardDriver` with injectable transport, now
  routed from the app for lighting, settings and battery (screen upload and
  clock sync remain USB-C-only). Low-battery alerts below 15% (persistent
  menu-bar warning + toast, re-arming at 20%). Validated on real hardware
  2026-12-12: lighting applies over 2.4G and the battery query replies.
- **UI (EP3):** full Spanish localization via `.xcstrings` catalogs
  (AULAStudio, AulaKit, AulaDesignSystem; English source retained); real
  Profiles section with persistent JSON snapshots (lighting, keyboard
  settings and display fit/speed/crop/GIF) and Default/Gaming built-ins.
- **Widgets (EP4):** system metrics widget and analog/digital watchfaces
  rendered at 128×128 (pure, testable generators) with a Display panel that
  samples real CPU/memory/battery on this Mac and sends frames through the
  existing upload path.

### Fixed

- **BUG-1:** display upload now guarantees exactly one time-bounded,
  cancellation-proof `displayUploadFinish` cleanup attempt after an error or
  cancellation mid-transfer, so the keyboard does not hang in receive mode.

### Notes

- Backlog status per item lives in `Docs/backlog.md` — the full backlog is
  now complete, including the 2.4G dongle validated on hardware.
