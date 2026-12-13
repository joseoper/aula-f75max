import AulaKit
import Foundation
import IOKit

let usage = """
usage: aulactl <command>

commands:
  endpoints   List every HID interface the AULA keyboard exposes, grouped by link
  status [--json]
              One-shot snapshot: detected link (wired if present, else 2.4G dongle), endpoints,
              HID version, battery (live dongle query, else last reading saved by the app),
              and persisted app lighting/keyboard settings. --json prints one JSON object.
              e.g. `aulactl status` / `aulactl status --json`
  battery [--json]
              Unified battery: live query via the 2.4G receiver if present, else the last
              reading persisted by the app. --json: {"percent":N,"source":"..."}
              e.g. `aulactl battery` / `aulactl battery --json`
  keys        Stream live key and knob events from the keyboard (needs Input Monitoring)
  clock [--12h]
              USB-C: set the keyboard display clock to this Mac's time (--12h sends the hour as 1-12)
  rgb <mode> [#RRGGBB] [brightness 1-5] [speed 1-5]
              USB-C: set a firmware lighting effect (mode 0-19, see Docs/Hardware-Protocol-Notes.md)
              e.g. `aulactl rgb 3 #00FF88 4 2`
  settings [--response 1-5] [--sleep 0-3] [--no-win] [--no-altf4] [--no-alttab] [--fn-switch]
              USB-C: write key response time, sleep time (0 never, 1 1min, 2 5min, 3 30min) and key locks
              e.g. `aulactl settings --response 1 --sleep 0 --no-win`
  upload <image-or-gif> [fit|fill|stretch]
              USB-C: upload a picture or animated GIF to the 128x128 screen
  screen <path> [fit|fill|stretch] [--speed 0.5|1|1.5|2] [--zoom 1...4] [--pan-x -1...1] [--pan-y -1...1]
  gif <path> [...same options...]
              USB-C only: the one-liner for "set this GIF/picture". Encodes with fit mode,
              playback speed and crop zoom/pan, then uploads to the screen.
              e.g. `aulactl screen ~/cat.gif fill --speed 1.5 --zoom 2 --pan-x 0.5`
              e.g. `aulactl gif ~/cat.gif` (alias of screen)
  widget system|analog|digital
              USB-C only: render one 128x128 frame (system CPU/MEM/BAT, analog or digital
              watchface for the current time) and upload it to the screen.
              e.g. `aulactl widget analog`
  profiles list [--json]
              List saved profiles (~/Library/Application Support/AULAStudio/profiles.json).
  profiles apply <name>
              Apply a profile's lighting + keyboard settings over the detected link
              (wired preferred, else dongle). The display part is not applied by the CLI;
              it applies next time the app opens Display.
              e.g. `aulactl profiles apply Gaming`
  profiles create <name>
              Snapshot the app's persisted lighting/settings/display prefs into a new profile.
              e.g. `aulactl profiles create "Movie Night"`
  dongle battery
              2.4G: query the keyboard battery level through the USB receiver (05AC:024F)
  dongle rgb <mode> [#RRGGBB] [brightness 1-5] [speed 1-5]
              2.4G: set a lighting effect through the receiver (validated on hardware 2026-12-12)
  dongle settings [--response 1-5] [--sleep 0-3] [--no-win] [--no-altf4] [--no-alttab] [--fn-switch]
              2.4G: write response/sleep time and key locks (game mode derives from the locks)
              e.g. `aulactl dongle settings --response 1 --no-win --no-alttab`
  raw "<hex>" ["<hex>" ...]
              USB-C research: send packets (zero-padded to 64 bytes), reading a reply after each.
              WARNING: sends arbitrary bytes to the keyboard. Never paste commands from untrusted sources.

flags:
  --trace     print every packet sent and every reply
  --exchange  read a reply after every packet
  --slow      wait 150 ms between packets that don't read a reply
"""

func printEndpoints(exitIfNone: Bool = true) {
    let endpoints = HIDDeviceMonitor.snapshot()
    let keyboards = ConnectedKeyboard.group(endpoints)
    guard !keyboards.isEmpty else {
        print("No AULA F75 Max found (looked for USB 0C45:800A and 05AC:024F over USB/BLE).")
        if exitIfNone { exit(1) }
        return
    }
    for keyboard in keyboards {
        print("\(keyboard.productName) via \(keyboard.kind.title)"
            + (keyboard.hidVersion.map { "  (HID version \($0))" } ?? ""))
        print("  configuration channel: \(keyboard.hasConfigurationChannel ? "yes" : "no")")
        let caps = DeviceCapabilities.all.filter { keyboard.capabilities.contains($0.0) }.map(\.1)
        print("  capabilities: \(caps.joined(separator: ", "))")
        for e in keyboard.endpoints {
            let line = String(
                format: "  %04X:%04X  page 0x%04X usage 0x%02X  in %4d  out %4d  feature %4d  %@",
                e.vendorID, e.productID, e.usagePage, e.usage,
                e.maxInputReportSize, e.maxOutputReportSize, e.maxFeatureReportSize,
                e.role.rawValue
            )
            print(line)
        }
    }
}

@MainActor
func streamKeys() {
    var access = InputMonitoringAccess.current
    if access == .notDetermined { access = InputMonitoringAccess.request() }
    guard access == .granted else {
        print("Input Monitoring permission is required for the app running aulactl (e.g. Terminal).")
        print("System Settings → Privacy & Security → Input Monitoring")
        exit(2)
    }
    let monitor = KeyEventMonitor()
    let layout = KeyboardLayout.f75Max
    monitor.onEvent = { event in
        let keys = layout.keys(for: event.usage).map(\.id)
        let position = keys.isEmpty ? "(not in layout)" : keys.joined(separator: ",")
        print("\(event.isDown ? "↓" : "↑") \(event.usage)  \(event.usage.name.padding(toLength: 18, withPad: " ", startingAt: 0)) \(position)")
    }
    guard monitor.start() == .granted else {
        print("Could not open the keyboard for listening.")
        exit(2)
    }
    print("Listening. Press keys on the AULA keyboard, Ctrl-C to stop.")
    withExtendedLifetime(monitor) { RunLoop.main.run() }
}

let arguments = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("--") }
let flags = Set(CommandLine.arguments.dropFirst().filter { $0.hasPrefix("--") })

@Sendable func printPacket(sent: Bool, bytes: [UInt8]) {
    // Trim trailing zeros for readability.
    let used = max((bytes.lastIndex { $0 != 0 } ?? -1) + 1, 2)
    let hex = bytes.prefix(used).map { String(format: "%02X", $0) }.joined(separator: " ")
    print((sent ? "→ " : "← ") + hex)
}

func runDriver(_ label: String, _ body: @escaping @Sendable (WiredKeyboardDriver) async throws -> Void) async {
    let trace: (@Sendable (Bool, [UInt8]) -> Void)? = flags.contains("--trace") ? printPacket : nil
    let driver = WiredKeyboardDriver(
        sendInterval: flags.contains("--slow") ? .milliseconds(150) : .milliseconds(40),
        alwaysExchange: flags.contains("--exchange"),
        trace: trace
    )
    do {
        try await body(driver)
        print("✓ \(label)")
        exit(0)
    } catch {
        print("✗ \(label): \(error.localizedDescription)")
        exit(1)
    }
}

/// "04 18" → [0x04, 0x18]
func parseHex(_ text: String) -> [UInt8]? {
    let tokens = text.split(whereSeparator: { $0 == " " || $0 == ":" })
    let bytes = tokens.compactMap { UInt8($0, radix: 16) }
    return bytes.count == tokens.count ? bytes : nil
}

func runDongle(_ label: String, _ body: @escaping @Sendable (DongleKeyboardDriver) async throws -> String?) async {
    let driver = DongleKeyboardDriver()
    do {
        let result = try await body(driver)
        await driver.close()
        print(result.map { "✓ \(label): \($0)" } ?? "✓ \(label) (no reply)")
        exit(0)
    } catch {
        await driver.close()
        print("✗ \(label): \(error.localizedDescription)")
        exit(1)
    }
}

// MARK: - Link detection, persisted app state, shared helpers

func connectedKeyboards() -> [ConnectedKeyboard] {
    ConnectedKeyboard.group(HIDDeviceMonitor.snapshot())
}

/// Primary writable link: wired (0C45) wins, then the 2.4G dongle (05AC:024F).
func primaryLink(_ keyboards: [ConnectedKeyboard]) -> ConnectionKind? {
    if keyboards.contains(where: { $0.kind == .wired }) { return .wired }
    if keyboards.contains(where: { $0.kind == .dongle }) { return .dongle }
    if keyboards.contains(where: { $0.kind == .bluetooth }) { return .bluetooth }
    return nil
}

func linkName(_ kind: ConnectionKind) -> String {
    switch kind {
    case .wired: return "wired"
    case .dongle: return "dongle"
    case .bluetooth: return "bluetooth"
    }
}

func requireWired(feature: String) -> [ConnectedKeyboard] {
    let keyboards = connectedKeyboards()
    guard keyboards.contains(where: { $0.kind == .wired }) || WiredKeyboardDriver.isAvailable else {
        if keyboards.contains(where: { $0.kind == .dongle }) {
            print("✗ \(feature) is wired-only: no USB-C keyboard found (only the 2.4G receiver is present; display over dongle is undocumented). Plug in the USB-C cable.")
        } else {
            print("✗ \(feature) is wired-only: no AULA keyboard found. Plug in the USB-C cable (or attach the 2.4G receiver for battery/lighting/settings).")
        }
        exit(1)
    }
    return keyboards
}

func optionValue(_ name: String) -> String? {
    guard let index = CommandLine.arguments.firstIndex(of: name), index + 1 < CommandLine.arguments.count else { return nil }
    return CommandLine.arguments[index + 1]
}

func keyboardSettingsFromFlags() -> KeyboardSettings {
    KeyboardSettings(
        responseLevel: optionValue("--response").flatMap(Int.init) ?? 2,
        sleepTime: optionValue("--sleep").flatMap { Int($0) }.flatMap(KeyboardSettings.SleepTime.init) ?? .fiveMinutes,
        disableWindowsKey: flags.contains("--no-win"),
        disableAltF4: flags.contains("--no-altf4"),
        disableAltTab: flags.contains("--no-alttab"),
        fnSwitch: flags.contains("--fn-switch")
    )
}

/// Mirrors KeyboardControl.gameModeSettings(from:): locks copied, enabled = any lock on.
func gameModeSettings(from settings: KeyboardSettings) -> AulaDongleProtocol.GameModeSettings {
    AulaDongleProtocol.GameModeSettings(
        enabled: settings.disableWindowsKey || settings.disableAltF4 || settings.disableAltTab,
        disableAltTab: settings.disableAltTab,
        disableAltF4: settings.disableAltF4,
        disableWindowsKey: settings.disableWindowsKey
    )
}

let appSuiteNames = ["app.aulastudio.AULAStudio", "AULAStudio"]

func appSuites() -> [UserDefaults] {
    appSuiteNames.compactMap { UserDefaults(suiteName: $0) }
}

func persistedData(_ key: String) -> Data? {
    for suite in appSuites() {
        if let data = suite.data(forKey: key) { return data }
    }
    return nil
}

func persistedLighting() -> LightingSettings? {
    persistedData("lighting.v1").flatMap { try? JSONDecoder().decode(LightingSettings.self, from: $0) }
}

func persistedKeyboardSettings() -> KeyboardSettings? {
    persistedData("keyboard.settings.v1").flatMap { try? JSONDecoder().decode(KeyboardSettings.self, from: $0) }
}

func persistedLastClockSync() -> Date? {
    for suite in appSuites() {
        if let date = suite.object(forKey: "keyboard.lastClockSync") as? Date { return date }
    }
    return nil
}

struct PersistedBatteryReading: Codable {
    let level: Int
    let date: Date
}

func persistedBatteryReading() -> PersistedBatteryReading? {
    guard let data = persistedData("battery.lastReading.v1"),
          let reading = try? JSONDecoder().decode(PersistedBatteryReading.self, from: data),
          (0...100).contains(reading.level) else { return nil }
    return reading
}

func liveDongleBattery() async -> Int? {
    guard DongleKeyboardDriver.isAvailable else { return nil }
    let driver = DongleKeyboardDriver()
    let result = try? await driver.batteryLevel()
    await driver.close()
    return result ?? nil
}

struct BatteryInfo { var percent: Int; var source: String; var date: Date? }

func resolveBattery() async -> BatteryInfo? {
    if let live = await liveDongleBattery() { return BatteryInfo(percent: live, source: "dongle-live", date: nil) }
    if let saved = persistedBatteryReading() { return BatteryInfo(percent: saved.level, source: "app-last-reading", date: saved.date) }
    return nil
}

func printJSON(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
          let text = String(data: data, encoding: .utf8) else {
        print("✗ could not encode JSON"); exit(1)
    }
    print(text)
}

func codableObject<T: Encodable>(_ value: T) -> [String: Any]? {
    guard let data = try? JSONEncoder().encode(value),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return object
}

func iso8601(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

// Single-shot host sampler for `widget system` (mirrors SystemMetricsSampler:
// load-average CPU fallback for a first sample, host_statistics64 memory).
func cliCPUPercent() -> Double {
    var load = [Double](repeating: 0, count: 1)
    guard getloadavg(&load, 1) == 1 else { return 0 }
    let cpus = max(1, ProcessInfo.processInfo.activeProcessorCount)
    return min(max(load[0] / Double(cpus) * 100, 0), 100)
}

func cliMemoryUsedPercent() -> Double {
    var pageSize: vm_size_t = 0
    guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS, pageSize > 0 else { return 0 }
    var vmStats = vm_statistics64_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &vmStats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    guard kr == KERN_SUCCESS else { return 0 }
    let usedPages = UInt64(vmStats.active_count) + UInt64(vmStats.inactive_count)
        + UInt64(vmStats.speculative_count) + UInt64(vmStats.wire_count) + UInt64(vmStats.compressor_page_count)
    let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
    guard totalBytes > 0 else { return 0 }
    return min(max(Double(usedPages) * Double(pageSize) / totalBytes * 100, 0), 100)
}

// MARK: - Profiles (local mirror of the app's KeyboardProfile; same JSON keys)
// Dates use Foundation's default JSON coding (seconds since the 2001 reference
// date, as a Double) — exactly how ProfileStore encodes profiles.json.

struct CLIProfileDisplay: Codable {
    var fitModeRaw: String
    var playbackSpeedFactor: Double
    var cropZoom: Double
    var cropPanX: Double
    var cropPanY: Double
    var lastGIFFileName: String?
}

struct CLIKeyboardProfile: Codable {
    var id: UUID
    var name: String
    var isBuiltIn: Bool
    var createdAt: Date
    var updatedAt: Date
    var lighting: LightingSettings
    var keyboardSettings: KeyboardSettings
    var display: CLIProfileDisplay?
}

func profilesFileURL() -> URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("AULAStudio", isDirectory: true).appendingPathComponent("profiles.json")
}

func loadProfiles() -> [CLIKeyboardProfile] {
    let url = profilesFileURL()
    guard FileManager.default.fileExists(atPath: url.path) else { return [] }
    do {
        let data = try Data(contentsOf: url)
        if data.isEmpty { return [] }
        return try JSONDecoder().decode([CLIKeyboardProfile].self, from: data)
    } catch {
        print("✗ could not read \(url.path): \(error.localizedDescription) (refusing to overwrite it)")
        exit(1)
    }
}

func saveProfiles(_ profiles: [CLIKeyboardProfile]) {
    let url = profilesFileURL()
    do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(profiles).write(to: url, options: .atomic)
    } catch {
        print("✗ could not save \(url.path): \(error.localizedDescription)")
        exit(1)
    }
}

func uniqueProfileName(_ base: String, excluding excludedID: UUID? = nil, in profiles: [CLIKeyboardProfile]) -> String {
    let taken = Set(profiles.filter { $0.id != excludedID }.map(\.name))
    guard taken.contains(base) else { return base }
    var counter = 2
    while taken.contains("\(base) \(counter)") { counter += 1 }
    return "\(base) \(counter)"
}

func persistedDisplaySnapshot() -> CLIProfileDisplay? {
    var fitRaw: String?
    var speedFactor: Double?
    var crop: DisplayEncoder.CropTransform?
    var lastGIF: String?
    for suite in appSuites() {
        if fitRaw == nil { fitRaw = suite.string(forKey: "display.fitMode.v1") }
        if speedFactor == nil, let value = suite.object(forKey: "display.playbackSpeed.v1") as? NSNumber { speedFactor = value.doubleValue }
        if crop == nil, let data = suite.data(forKey: "display.crop.v1") { crop = try? JSONDecoder().decode(DisplayEncoder.CropTransform.self, from: data) }
        if lastGIF == nil { lastGIF = suite.string(forKey: "display.lastGIFFileName.v1") }
    }
    guard fitRaw != nil || speedFactor != nil || crop != nil || lastGIF != nil else { return nil }
    let resolvedCrop = (crop ?? .identity).clamped
    return CLIProfileDisplay(
        fitModeRaw: fitRaw ?? DisplayEncoder.FitMode.fill.rawValue,
        playbackSpeedFactor: speedFactor ?? DisplayEncoder.PlaybackSpeed.normalSpeed.factor,
        cropZoom: resolvedCrop.zoom,
        cropPanX: resolvedCrop.panX,
        cropPanY: resolvedCrop.panY,
        lastGIFFileName: lastGIF
    )
}

switch arguments.first {
case "endpoints": printEndpoints()
case "status":
    let keyboards = connectedKeyboards()
    let link = primaryLink(keyboards)
    let battery = await resolveBattery()
    let lighting = persistedLighting()
    let kbSettings = persistedKeyboardSettings()
    let lastSync = persistedLastClockSync()
    if flags.contains("--json") {
        var object: [String: Any] = [:]
        object["link"] = link.map(linkName) ?? NSNull()
        if let battery {
            var b: [String: Any] = ["percent": battery.percent, "source": battery.source]
            if let date = battery.date { b["date"] = iso8601(date) }
            object["battery"] = b
        } else { object["battery"] = NSNull() }
        object["lighting"] = lighting.flatMap { codableObject($0) } ?? NSNull()
        object["keyboardSettings"] = kbSettings.flatMap { codableObject($0) } ?? NSNull()
        object["lastClockSync"] = lastSync.map { iso8601($0) as Any } ?? NSNull()
        var endpoints: [[String: Any]] = []
        for kb in keyboards {
            for e in kb.endpoints {
                endpoints.append([
                    "link": linkName(kb.kind),
                    "vid": String(format: "%04X", e.vendorID),
                    "pid": String(format: "%04X", e.productID),
                    "usagePage": e.usagePage, "usage": e.usage,
                    "role": e.role.rawValue,
                    "hidVersion": kb.hidVersion ?? NSNull(),
                ])
            }
        }
        object["endpoints"] = endpoints
        printJSON(object)
    } else {
        print("Link: \(link.map { "\(linkName($0)) (\($0.title))" } ?? "none detected")")
        printEndpoints(exitIfNone: false)
        if let battery {
            let when = battery.date.map { " (\(iso8601($0)))" } ?? ""
            print("Battery: \(battery.percent)% [source: \(battery.source)]\(when)")
        } else {
            print("Battery: unknown (no live dongle reading and no persisted app reading)")
        }
        if let lighting {
            print("Lighting (persisted app state, not read back): \(lighting.mode.title) \(lighting.color.hexString) brightness \(lighting.brightness) speed \(lighting.speed) direction \(lighting.direction.rawValue) multicolor \(lighting.multicolor)")
        } else {
            print("Lighting: unknown (no device read-back protocol; no persisted app state found)")
        }
        if let kbSettings {
            print("Keyboard settings (persisted app state, not read back): response \(kbSettings.responseLevel), sleep \(kbSettings.sleepTime.title), winLock \(kbSettings.disableWindowsKey), altF4Lock \(kbSettings.disableAltF4), altTabLock \(kbSettings.disableAltTab), fnSwitch \(kbSettings.fnSwitch)")
        } else {
            print("Keyboard settings: unknown (no device read-back protocol; no persisted app state found)")
        }
        print("Last clock sync: \(lastSync.map(iso8601) ?? "unknown")")
    }
case "battery":
    if let battery = await resolveBattery() {
        if flags.contains("--json") {
            var b: [String: Any] = ["percent": battery.percent, "source": battery.source]
            if let date = battery.date { b["date"] = iso8601(date) }
            printJSON(b)
        } else {
            let when = battery.date.map { " (last reading \(iso8601($0)))" } ?? ""
            print("✓ Battery: \(battery.percent)% [source: \(battery.source)]\(when)")
        }
    } else if flags.contains("--json") {
        printJSON(["percent": NSNull(), "source": NSNull(), "error": "no live dongle reading and no persisted app reading"])
        exit(1)
    } else {
        print("✗ Battery: unknown — attach the 2.4G receiver for a live reading (or open the app once so it persists a reading).")
        exit(1)
    }
case "dongle" where arguments.count >= 2 && arguments[1] == "battery":
    await runDongle("Battery via 2.4G") { driver in
        try await driver.batteryLevel().map { "\($0)%" }
    }
case "dongle" where arguments.count >= 3 && arguments[1] == "rgb":
    guard let raw = Int(arguments[2]), let mode = LightingMode(rawValue: raw) else {
        print("rgb mode must be 0-19, got: \(arguments[2])")
        exit(2)
    }
    let colorArg = arguments.dropFirst(3).first { $0.hasPrefix("#") }
    let levels = arguments.dropFirst(3).filter { !$0.hasPrefix("#") }.compactMap { Int($0) }
    let settings = LightingSettings(
        mode: mode,
        color: colorArg.flatMap(LEDColor.init(hex:)) ?? LEDColor(rgb: 0xFF0000),
        brightness: levels.first ?? 5,
        speed: levels.dropFirst().first ?? 3
    )
    await runDongle("Lighting mode \(raw) via 2.4G") { driver in
        try await driver.applyLighting(settings)
        return nil
    }
case "dongle" where arguments.count >= 2 && arguments[1] == "settings":
    let settings = keyboardSettingsFromFlags()
    let gameMode = gameModeSettings(from: settings)
    print("Link: dongle (2.4G receiver)")
    await runDongle("Settings via 2.4G: response \(settings.responseLevel), sleep \(settings.sleepTime.title), gameMode \(gameMode.enabled)") { driver in
        try await driver.applyPerformance(settings, gameMode: gameMode)
        return nil
    }
case "keys": streamKeys()
case "clock":
    let twelveHour = flags.contains("--12h")
    await runDriver("Clock synced to \(Date().formatted(date: .omitted, time: .standard))\(twelveHour ? " (12-hour)" : "")") {
        try await $0.syncClock(twelveHour: twelveHour)
    }
case "rgb":
    guard arguments.count >= 2, let raw = Int(arguments[1]), let mode = LightingMode(rawValue: raw) else {
        print(usage); exit(64)
    }
    var settings = LightingSettings(mode: mode)
    if arguments.count >= 3, let color = LEDColor(hex: arguments[2]) { settings.color = color }
    if arguments.count >= 4, let level = Int(arguments[3]) { settings.brightness = level }
    if arguments.count >= 5, let level = Int(arguments[4]) { settings.speed = level }
    let applied = settings
    await runDriver("Lighting: \(mode.title) \(applied.color.hexString) brightness \(applied.brightness) speed \(applied.speed)") {
        try await $0.applyLighting(applied)
    }
case "settings":
    let settings = keyboardSettingsFromFlags()
    await runDriver("Settings: response \(settings.responseLevel), sleep \(settings.sleepTime.title)") {
        try await $0.applySettings(settings)
    }
case "upload":
    guard arguments.count >= 2 else { print(usage); exit(64) }
    let url = URL(fileURLWithPath: arguments[1])
    let fit = arguments.count >= 3 ? DisplayEncoder.FitMode(rawValue: arguments[2]) ?? .fit : .fit
    do {
        let frames = try DisplayEncoder.frames(from: Data(contentsOf: url), fit: fit)
        let stream = DisplayEncoder.stream(for: frames)
        let chunks = stream.count / DisplayEncoder.chunkLength
        print("\(frames.count) frame(s), \(chunks) chunk(s)")
        await runDriver("Uploaded \(url.lastPathComponent)") { driver in
            let acknowledged = try await driver.uploadDisplay(stream) { progress in
                if progress.sentChunks % 20 == 0 || progress.sentChunks == progress.totalChunks {
                    print("  \(progress.sentChunks)/\(progress.totalChunks)")
                }
            }
            print("  keyboard acknowledged \(acknowledged)/\(chunks) chunks")
        }
    } catch {
        print("✗ \(error.localizedDescription)")
        exit(1)
    }
case "screen", "gif":
    // Parse raw argv so option values aren't mistaken for the fit positional.
    let rest = Array(CommandLine.arguments.dropFirst(2))
    var positionals: [String] = []
    var opts: [String: String] = [:]
    var i = 0
    while i < rest.count {
        let token = rest[i]
        if token.hasPrefix("--") {
            if i + 1 < rest.count { opts[token] = rest[i + 1]; i += 2 } else { opts[token] = ""; i += 1 }
        } else { positionals.append(token); i += 1 }
    }
    guard let path = positionals.first else { print(usage); exit(2) }
    let fitRaw = positionals.count >= 2 ? positionals[1] : "fit"
    guard let fit = DisplayEncoder.FitMode(rawValue: fitRaw) else {
        print("✗ fit must be fit|fill|stretch, got: \(fitRaw)"); exit(2)
    }
    var speed = DisplayEncoder.PlaybackSpeed.normalSpeed
    if let speedArg = opts["--speed"] {
        guard let value = Double(speedArg), let parsed = DisplayEncoder.PlaybackSpeed(rawValue: value) else {
            print("✗ --speed must be one of 0.5|1|1.5|2, got: \(speedArg)"); exit(2)
        }
        speed = parsed
    }
    func validatedDouble(_ name: String, _ range: ClosedRange<Double>) -> Double? {
        guard let raw = opts[name] else { return nil }
        guard let value = Double(raw), range.contains(value) else {
            print("✗ \(name) must be in \(range.lowerBound)...\(range.upperBound), got: \(raw)"); exit(2)
        }
        return value
    }
    let crop = DisplayEncoder.CropTransform(
        zoom: validatedDouble("--zoom", 1...4) ?? 1,
        panX: validatedDouble("--pan-x", -1...1) ?? 0,
        panY: validatedDouble("--pan-y", -1...1) ?? 0
    )
    _ = requireWired(feature: "Screen upload")
    print("Link: wired (USB-C)")
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    do {
        let data = try Data(contentsOf: url)
        let frames = try DisplayEncoder.frames(from: data, fit: fit, playbackSpeed: speed, crop: crop)
        guard !frames.isEmpty else { print("✗ no frames decoded from \(path)"); exit(1) }
        let stream = DisplayEncoder.stream(for: frames)
        let chunks = stream.count / DisplayEncoder.chunkLength
        print("\(frames.count) frame(s), \(chunks) chunk(s), fit \(fit.rawValue), speed \(speed.factor)x, zoom \(crop.zoom) pan (\(crop.panX),\(crop.panY))")
        await runDriver("Uploaded \(url.lastPathComponent) via wired") { driver in
            let acknowledged = try await driver.uploadDisplay(stream) { progress in
                if progress.sentChunks % 20 == 0 || progress.sentChunks == progress.totalChunks {
                    print("  \(progress.sentChunks)/\(progress.totalChunks)")
                }
            }
            print("  keyboard acknowledged \(acknowledged)/\(chunks) chunks")
        }
    } catch {
        print("✗ \(error.localizedDescription)"); exit(1)
    }
case "widget":
    guard arguments.count >= 2, ["system", "analog", "digital"].contains(arguments[1]) else {
        print("✗ usage: aulactl widget system|analog|digital"); exit(2)
    }
    _ = requireWired(feature: "Widget upload")
    print("Link: wired (USB-C)")
    let widgetKind = arguments[1]
    let frame: DisplayEncoder.Frame
    switch widgetKind {
    case "analog":
        frame = WatchfaceRenderer.frame(date: Date(), style: .analog)
    case "digital":
        frame = WatchfaceRenderer.frame(date: Date(), style: .digital)
    default:
        let batteryInfo = await resolveBattery()
        let batteryPercent = Double(batteryInfo?.percent ?? 0)
        if batteryInfo == nil {
            print("  note: keyboard battery unknown (no live/persisted reading) — BAT bar shows 0%")
        }
        let metrics = SystemMetrics(cpuPercent: cliCPUPercent(), memoryUsedPercent: cliMemoryUsedPercent(), batteryPercent: batteryPercent, temperatureCelsius: nil)
        print("  CPU \(String(format: "%.0f", metrics.cpuPercent))%  MEM \(String(format: "%.0f", metrics.memoryUsedPercent))%  BAT \(String(format: "%.0f", metrics.batteryPercent))%\(batteryInfo.map { " [\($0.source)]" } ?? "")")
        frame = SystemWidgetRenderer.frame(metrics: metrics)
    }
    let stream = DisplayEncoder.stream(for: [frame])
    let chunks = stream.count / DisplayEncoder.chunkLength
    print("1 frame(s), \(chunks) chunk(s)")
    await runDriver("Uploaded \(widgetKind) widget via wired") { driver in
        let acknowledged = try await driver.uploadDisplay(stream) { progress in
            print("  \(progress.sentChunks)/\(progress.totalChunks)")
        }
        print("  keyboard acknowledged \(acknowledged)/\(chunks) chunks")
    }
case "raw":
    // Each argument is one 64-byte packet in hex, zero-padded. Every packet reads a reply.
    let packets = arguments.dropFirst().map(parseHex)
    guard !packets.isEmpty, packets.allSatisfy({ $0 != nil }) else { print(usage); exit(64) }
    let steps = packets.map { AulaWiredProtocol.Step($0!, .exchange) }
    await runDriver("Sent \(steps.count) packet(s)") { try await $0.send(steps) }
case "profiles":
    guard arguments.count >= 2 else { print(usage); exit(64) }
    switch arguments[1] {
    case "list":
        let profiles = loadProfiles()
        if flags.contains("--json") {
            let array: [[String: Any]] = profiles.map { p in
                var o: [String: Any] = [
                    "id": p.id.uuidString, "name": p.name, "isBuiltIn": p.isBuiltIn,
                    "createdAt": iso8601(p.createdAt), "updatedAt": iso8601(p.updatedAt),
                ]
                o["lighting"] = codableObject(p.lighting) ?? NSNull()
                o["keyboardSettings"] = codableObject(p.keyboardSettings) ?? NSNull()
                if let d = p.display, let dObj = codableObject(d) { o["display"] = dObj }
                return o
            }
            printJSON(["profiles": array])
        } else if profiles.isEmpty {
            print("No profiles found in \(profilesFileURL().path) — create one with: aulactl profiles create <name>")
        } else {
            for p in profiles {
                print("• \(p.name)\(p.isBuiltIn ? " (built-in)" : "")")
            }
        }
    case "create":
        let rawName = arguments.dropFirst(2).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawName.isEmpty else { print("✗ usage: aulactl profiles create <name>"); exit(2) }
        var profiles = loadProfiles()
        var warnings: [String] = []
        let lighting: LightingSettings
        if let saved = persistedLighting() { lighting = saved } else {
            lighting = LightingSettings()
            warnings.append("lighting not readable from app defaults — using factory defaults (mode \(lighting.mode.title))")
        }
        let kbSettings: KeyboardSettings
        if let saved = persistedKeyboardSettings() { kbSettings = saved } else {
            kbSettings = KeyboardSettings()
            warnings.append("keyboard settings not readable from app defaults — using factory defaults")
        }
        let display = persistedDisplaySnapshot()
        if display == nil { warnings.append("display preferences not readable from app defaults — no display snapshot stored") }
        let name = uniqueProfileName(rawName, in: profiles)
        if name != rawName { warnings.append("name '\(rawName)' already exists — created as '\(name)'") }
        let now = Date()
        profiles.append(CLIKeyboardProfile(id: UUID(), name: name, isBuiltIn: false, createdAt: now, updatedAt: now, lighting: lighting, keyboardSettings: kbSettings, display: display))
        saveProfiles(profiles)
        for w in warnings { print("⚠ \(w)") }
        print("✓ Created profile '\(name)' in \(profilesFileURL().path)")
    case "apply":
        let name = arguments.dropFirst(2).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { print("✗ usage: aulactl profiles apply <name>"); exit(2) }
        let profiles = loadProfiles()
        guard let profile = profiles.first(where: { $0.name == name }) else {
            let available = profiles.isEmpty ? "(none)" : profiles.map(\.name).joined(separator: ", ")
            print("✗ no profile named '\(name)'. Available profiles: \(available)")
            exit(1)
        }
        let keyboards = connectedKeyboards()
        guard let link = primaryLink(keyboards), link == .wired || link == .dongle else {
            print("✗ no writable link detected (wired or 2.4G dongle required to apply a profile)")
            exit(1)
        }
        print("Link: \(linkName(link)) (\(link.title))")
        if profile.display != nil {
            print("Note: profile '\(profile.name)' has a display part — it applies next time the app opens Display (the CLI does not apply display snapshots).")
        }
        if link == .wired {
            let lighting = profile.lighting
            let settings = profile.keyboardSettings
            await runDriver("Applied profile '\(profile.name)' via wired: \(lighting.mode.title) \(lighting.color.hexString), response \(settings.responseLevel)") { driver in
                try await driver.applyLighting(lighting)
                try await driver.applySettings(settings)
            }
        } else {
            let lighting = profile.lighting
            let settings = profile.keyboardSettings
            let gameMode = gameModeSettings(from: settings)
            await runDongle("Applied profile '\(profile.name)' via 2.4G: \(lighting.mode.title) \(lighting.color.hexString), response \(settings.responseLevel)") { driver in
                try await driver.applyLighting(lighting)
                try await driver.applyPerformance(settings, gameMode: gameMode)
                return nil
            }
        }
    default:
        print("✗ usage: aulactl profiles list|apply <name>|create <name>")
        exit(2)
    }
default: print(usage)
}
