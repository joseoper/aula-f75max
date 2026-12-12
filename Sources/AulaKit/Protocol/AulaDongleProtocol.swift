import Foundation

/// Packet builders for the 2.4G receiver command channel (32-byte output reports).
///
/// Pure functions with no I/O, so every command is covered by golden-byte tests — the same
/// rule `CONTRIBUTING.md` sets for the wired channel. Layouts are the FACTS recorded in
/// `Docs/Hardware-Protocol-Notes.md` ("2.4G reports"), which come from community
/// reverse-engineering (VitalyArt/Aula-F75-Max-Driver, MIT) and are **not yet verified on
/// hardware in this project**. No vendor code is reused; only IDs and byte layouts.
///
/// Every report is 32 bytes, zero-padded, with a checksum in byte 31:
/// the low 8 bits of the sum of bytes 0...30 (computed with byte 31 treated as 0).
/// The receiver's data page is `0xFF60` (see `AulaDeviceIdentifiers.UsagePage.dongleRaw`);
/// the command page is `0xFF59` (`dongleCommand`).
public enum AulaDongleProtocol {
    public static let packetLength = 32

    /// Trailing marker bytes the firmware expects on the RGB and performance reports,
    /// at indices 17 and 18 (mirrors the documented `AA 55` tail on both layouts).
    private static let markerHigh: UInt8 = 0xAA
    private static let markerLow: UInt8 = 0x55

    // MARK: Checksum

    /// Low 8 bits of the sum of bytes 0...30. Inputs shorter than 31 bytes are zero-padded;
    /// anything at index 31 or beyond is ignored (byte 31 is the checksum itself).
    public static func checksum(of bytes: [UInt8]) -> UInt8 {
        var sum = 0
        for index in 0..<packetLength - 1 {
            sum &+= Int(bytes[safe: index] ?? 0)
        }
        return UInt8(sum & 0xFF)
    }

    /// Returns `packet` padded/truncated to 32 bytes with byte 31 set to its checksum.
    public static func applyingChecksum(to packet: [UInt8]) -> [UInt8] {
        var report = Array((packet + [UInt8](repeating: 0, count: packetLength)).prefix(packetLength))
        report[packetLength - 1] = 0
        report[packetLength - 1] = checksum(of: report)
        return report
    }

    /// Whether a full 32-byte report carries a correct checksum in byte 31.
    public static func hasValidChecksum(_ report: [UInt8]) -> Bool {
        report.count == packetLength && report[packetLength - 1] == checksum(of: report)
    }

    private static func report(_ fields: [Int: UInt8]) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: packetLength)
        for (index, value) in fields where bytes.indices.contains(index) { bytes[index] = value }
        return applyingChecksum(to: bytes)
    }

    // MARK: RGB

    /// RGB commit report: `[0] = 0x0F`, checksum. The notes say it is sent first,
    /// before every RGB set report.
    public static func rgbCommitReport() -> [UInt8] {
        report([0: 0x0F])
    }

    /// RGB set report: `05 10 00 mode R G B ...; [11]=colorful [12]=brightness(1-5)
    /// [13]=speed(1-5) [14]=direction(0-3) [17]=AA [18]=55`, checksum.
    /// `colorful` is `LightingSettings.multicolor`. Fields are written as given;
    /// brightness/speed are defensively clamped to the documented 1...5 range.
    public static func rgbSetReport(_ settings: LightingSettings) -> [UInt8] {
        report([
            0: 0x05, 1: 0x10, 2: 0x00,
            3: UInt8(settings.mode.rawValue),
            4: settings.color.red, 5: settings.color.green, 6: settings.color.blue,
            11: settings.multicolor ? 1 : 0,
            12: UInt8(settings.brightness.clamped(to: LightingSettings.levelRange)),
            13: UInt8(settings.speed.clamped(to: LightingSettings.levelRange)),
            14: UInt8(settings.direction.rawValue),
            17: markerHigh, 18: markerLow,
        ])
    }

    /// The full lighting sequence: commit first, then set (per the notes).
    public static func lightingReports(_ settings: LightingSettings) -> [[UInt8]] {
        [rgbCommitReport(), rgbSetReport(settings)]
    }

    // MARK: Response / sleep / game mode

    /// Game-mode key locks carried by the response report (indices 12...15).
    /// Field order is exactly as documented: `[12]=game [13]=disableAltTab
    /// [14]=disableAltF4 [15]=disableWin` — note AltTab precedes AltF4 here,
    /// unlike the wired settings payload.
    public struct GameModeSettings: Equatable, Sendable {
        public var enabled: Bool
        public var disableAltTab: Bool
        public var disableAltF4: Bool
        public var disableWindowsKey: Bool

        public init(enabled: Bool = true, disableAltTab: Bool = false, disableAltF4: Bool = false, disableWindowsKey: Bool = false) {
            self.enabled = enabled
            self.disableAltTab = disableAltTab
            self.disableAltF4 = disableAltF4
            self.disableWindowsKey = disableWindowsKey
        }
    }

    /// Response/sleep report: `07 10 00 00 01 01 01 01 fn sleep _ level ...
    /// [17]=AA [18]=55`, checksum. Index 10 is the notes' `_` placeholder and is
    /// written as 0. `sleep` uses `KeyboardSettings.SleepTime` raw values
    /// (0=never, 1=1m, 2=5m, 3=30m); `level` is the response level clamped to 1...5.
    /// When `gameMode` is given, indices 12...15 carry its flags (1/0 each);
    /// otherwise they stay 0.
    public static func responseSleepReport(settings: KeyboardSettings, gameMode: GameModeSettings? = nil) -> [UInt8] {
        var fields: [Int: UInt8] = [
            0: 0x07, 1: 0x10, 2: 0x00, 3: 0x00, 4: 0x01, 5: 0x01, 6: 0x01, 7: 0x01,
            8: settings.fnSwitch ? 1 : 0,
            9: UInt8(settings.sleepTime.rawValue),
            10: 0,
            11: UInt8(settings.responseLevel.clamped(to: KeyboardSettings.responseLevels)),
            17: markerHigh, 18: markerLow,
        ]
        if let gameMode {
            fields[12] = gameMode.enabled ? 1 : 0
            fields[13] = gameMode.disableAltTab ? 1 : 0
            fields[14] = gameMode.disableAltF4 ? 1 : 0
            fields[15] = gameMode.disableWindowsKey ? 1 : 0
        }
        return report(fields)
    }

    // MARK: Battery

    /// Battery query: `20 01 ...` with checksum. Hex dump in the notes confirms
    /// byte 31 is `0x21` (0x20 + 0x01).
    public static func batteryQueryReport() -> [UInt8] {
        report([0: 0x20, 1: 0x01])
    }

    /// Parses a battery input reply `20 01 ?? percent` into a percentage 0...100.
    /// Byte 2 is `??` in the notes (unspecified), so it is ignored. Returns nil for
    /// short reports, a wrong header, or a percent above 100. Reply checksum, if
    /// any, is not documented in the notes and is therefore not checked.
    public static func batteryPercent(fromInputReport report: [UInt8]) -> Int? {
        guard report.count >= 4, report[0] == 0x20, report[1] == 0x01 else { return nil }
        let percent = Int(report[3])
        return percent <= 100 ? percent : nil
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
