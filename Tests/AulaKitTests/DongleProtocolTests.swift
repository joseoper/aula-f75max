import Foundation
import Testing
@testable import AulaKit

@Suite("2.4G dongle protocol (golden bytes)")
struct DongleProtocolTests {
    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    @Test func checksumIsLowByteOfSumOfBytes0To30() {
        #expect(AulaDongleProtocol.checksum(of: [UInt8](repeating: 0, count: 32)) == 0)
        #expect(AulaDongleProtocol.checksum(of: [0x0F]) == 0x0F)
        #expect(AulaDongleProtocol.checksum(of: [0x20, 0x01]) == 0x21)
        // 0xFF + 0x02 wraps past 255; only the low byte is kept.
        #expect(AulaDongleProtocol.checksum(of: [0xFF, 0x02]) == 0x01)
        // Byte 31 itself is ignored.
        var packet = [UInt8](repeating: 0, count: 32)
        packet[0] = 0x0F
        packet[31] = 0x77
        #expect(AulaDongleProtocol.checksum(of: packet) == 0x0F)
    }

    @Test func applyingChecksumSetsByte31AndValidates() {
        let report = AulaDongleProtocol.applyingChecksum(to: [0x05, 0x10])
        #expect(report.count == 32)
        #expect(report[31] == 0x15)
        #expect(AulaDongleProtocol.hasValidChecksum(report))
        var corrupted = report
        corrupted[3] = 0xFF
        #expect(!AulaDongleProtocol.hasValidChecksum(corrupted))
        #expect(!AulaDongleProtocol.hasValidChecksum([0x05, 0x10]))
    }

    @Test func everyBuilderProduces32ByteChecksummedReport() {
        let reports = [
            AulaDongleProtocol.rgbCommitReport(),
            AulaDongleProtocol.rgbSetReport(LightingSettings()),
            AulaDongleProtocol.batteryQueryReport(),
            AulaDongleProtocol.responseSleepReport(settings: KeyboardSettings()),
        ]
        #expect(reports.allSatisfy { $0.count == 32 && AulaDongleProtocol.hasValidChecksum($0) })
    }

    @Test func rgbCommitGoldenBytes() {
        #expect(hex(AulaDongleProtocol.rgbCommitReport()) == "0F 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 0F")
    }

    @Test func rgbSetGoldenBytes() {
        let settings = LightingSettings(mode: .breathing, color: LEDColor(rgb: 0xFF0080), brightness: 4, speed: 2, direction: .left, multicolor: false)
        #expect(hex(AulaDongleProtocol.rgbSetReport(settings)) == "05 10 00 07 FF 00 80 00 00 00 00 00 04 02 02 00 00 AA 55 00 00 00 00 00 00 00 00 00 00 00 00 A2")
    }

    @Test func rgbSetMulticolorFlagAndDefaults() {
        let colorful = AulaDongleProtocol.rgbSetReport(LightingSettings(mode: .breathing, color: LEDColor(rgb: 0xFF0080), brightness: 4, speed: 2, direction: .left, multicolor: true))
        #expect(colorful[11] == 1)
        #expect(colorful[31] == 0xA3)
        let defaults = AulaDongleProtocol.rgbSetReport(LightingSettings())
        #expect(Array(defaults.prefix(19)) == [0x05, 0x10, 0x00, 0x0A, 0x6E, 0x7B, 0xFF, 0, 0, 0, 0, 0, 4, 3, 0, 0, 0, 0xAA, 0x55])
        #expect(defaults[31] == 0x0D)
    }

    @Test func lightingReportsCommitBeforeSet() {
        let reports = AulaDongleProtocol.lightingReports(LightingSettings())
        #expect(reports.count == 2)
        #expect(reports[0] == AulaDongleProtocol.rgbCommitReport())
        #expect(reports[1] == AulaDongleProtocol.rgbSetReport(LightingSettings()))
    }

    @Test func responseSleepGoldenBytesDefaults() {
        #expect(hex(AulaDongleProtocol.responseSleepReport(settings: KeyboardSettings())) == "07 10 00 00 01 01 01 01 00 02 00 02 00 00 00 00 00 AA 55 00 00 00 00 00 00 00 00 00 00 00 00 1E")
    }

    @Test func gameModeReportGoldenBytes() {
        let settings = KeyboardSettings(responseLevel: 5, sleepTime: .thirtyMinutes, fnSwitch: true)
        let gameMode = AulaDongleProtocol.GameModeSettings(enabled: true, disableAltTab: true, disableAltF4: false, disableWindowsKey: true)
        let report = AulaDongleProtocol.responseSleepReport(settings: settings, gameMode: gameMode)
        #expect(hex(report) == "07 10 00 00 01 01 01 01 01 03 00 05 01 01 00 01 00 AA 55 00 00 00 00 00 00 00 00 00 00 00 00 26")
        // Without game mode, indices 12...15 stay zero.
        let plain = AulaDongleProtocol.responseSleepReport(settings: settings)
        #expect(Array(plain[12...15]) == [0, 0, 0, 0])
    }

    @Test func batteryQueryGoldenBytes() {
        #expect(hex(AulaDongleProtocol.batteryQueryReport()) == "20 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 21")
    }

    @Test func batteryReplyParser() {
        #expect(AulaDongleProtocol.batteryPercent(fromInputReport: [0x20, 0x01, 0x00, 42]) == 42)
        #expect(AulaDongleProtocol.batteryPercent(fromInputReport: [0x20, 0x01, 0x00, 0]) == 0)
        #expect(AulaDongleProtocol.batteryPercent(fromInputReport: [0x20, 0x01, 0x00, 100]) == 100)
        // Byte 2 is unspecified in the notes (??) and must be ignored.
        #expect(AulaDongleProtocol.batteryPercent(fromInputReport: [0x20, 0x01, 0xFF, 42]) == 42)
        // Full-length reports parse the same way.
        var full = [UInt8](repeating: 0, count: 32)
        full[0] = 0x20; full[1] = 0x01; full[3] = 77
        #expect(AulaDongleProtocol.batteryPercent(fromInputReport: full) == 77)
    }

    @Test func batteryReplyParserRejectsInvalidReplies() {
        #expect(AulaDongleProtocol.batteryPercent(fromInputReport: []) == nil)
        #expect(AulaDongleProtocol.batteryPercent(fromInputReport: [0x20, 0x01, 0x00]) == nil)
        #expect(AulaDongleProtocol.batteryPercent(fromInputReport: [0x20, 0x02, 0x00, 42]) == nil)
        #expect(AulaDongleProtocol.batteryPercent(fromInputReport: [0x21, 0x01, 0x00, 42]) == nil)
        #expect(AulaDongleProtocol.batteryPercent(fromInputReport: [0x20, 0x01, 0x00, 101]) == nil)
    }
}

/// In-memory `DongleTransport`: records sent reports, replays scripted input replies.
private final class FakeDongleTransport: DongleTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var sentStorage: [[UInt8]] = []
    private var replies: [[UInt8]]
    private var sendError: KeyboardDriverError?
    private var closedStorage = false
    /// Reply enqueued when a battery query is sent (simulates a reply arriving after the query).
    private let replyAfterQuery: [UInt8]?

    init(replies: [[UInt8]] = [], replyAfterQuery: [UInt8]? = nil, sendError: KeyboardDriverError? = nil) {
        self.replies = replies
        self.replyAfterQuery = replyAfterQuery
        self.sendError = sendError
    }

    var sentReports: [[UInt8]] { lock.lock(); defer { lock.unlock() }; return sentStorage }
    var isClosed: Bool { lock.lock(); defer { lock.unlock() }; return closedStorage }

    func sendOutputReport(_ report: [UInt8]) async throws {
        if let sendError { throw sendError }
        lock.withLock {
            sentStorage.append(report)
            closedStorage = false
            if report == AulaDongleProtocol.batteryQueryReport(), let replyAfterQuery {
                replies.append(replyAfterQuery)
            }
        }
    }

    func receiveInputReport(timeout: Duration) async -> [UInt8]? {
        lock.withLock { replies.isEmpty ? nil : replies.removeFirst() }
    }

    func discardPendingInputReports() async {
        lock.withLock { replies.removeAll() }
    }

    func close() async {
        lock.withLock { closedStorage = true }
    }
}

@Suite("2.4G dongle driver (fake transport)")
struct DongleDriverTests {
    @Test func applyLightingSendsCommitBeforeSet() async throws {
        let transport = FakeDongleTransport()
        let driver = DongleKeyboardDriver(transport: transport, sendInterval: .zero)
        let settings = LightingSettings(mode: .breathing, color: LEDColor(rgb: 0xFF0080), brightness: 4, speed: 2, direction: .left)
        try await driver.applyLighting(settings)
        #expect(transport.sentReports == [AulaDongleProtocol.rgbCommitReport(), AulaDongleProtocol.rgbSetReport(settings)])
    }

    @Test func applyPerformanceSendsSingleReport() async throws {
        let transport = FakeDongleTransport()
        let driver = DongleKeyboardDriver(transport: transport, sendInterval: .zero)
        let settings = KeyboardSettings(responseLevel: 5, sleepTime: .thirtyMinutes, fnSwitch: true)
        let gameMode = AulaDongleProtocol.GameModeSettings(enabled: true, disableAltTab: true, disableWindowsKey: true)
        try await driver.applyPerformance(settings, gameMode: gameMode)
        #expect(transport.sentReports == [AulaDongleProtocol.responseSleepReport(settings: settings, gameMode: gameMode)])
    }

    @Test func batteryLevelSendsQueryDiscardsStaleAndParsesReply() async throws {
        // A stale 99% reply buffered before the query must not be returned.
        let transport = FakeDongleTransport(replies: [[0x20, 0x01, 0x00, 99]], replyAfterQuery: [0x20, 0x01, 0x00, 42])
        let driver = DongleKeyboardDriver(transport: transport, sendInterval: .zero)
        let percent = try await driver.batteryLevel(timeout: .milliseconds(50))
        #expect(percent == 42)
        #expect(transport.sentReports == [AulaDongleProtocol.batteryQueryReport()])
    }

    @Test func batteryLevelReturnsNilOnTimeout() async throws {
        let transport = FakeDongleTransport()
        let driver = DongleKeyboardDriver(transport: transport, sendInterval: .zero)
        let percent = try await driver.batteryLevel(timeout: .milliseconds(10))
        #expect(percent == nil)
        #expect(transport.sentReports == [AulaDongleProtocol.batteryQueryReport()])
    }

    @Test func sendFailurePropagatesAndClosesTransport() async {
        let transport = FakeDongleTransport(sendError: .notConnected)
        let driver = DongleKeyboardDriver(transport: transport, sendInterval: .zero)
        do {
            try await driver.applyLighting(LightingSettings())
            Issue.record("expected send to throw")
        } catch let error as KeyboardDriverError {
            #expect(error == .notConnected)
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
        #expect(transport.isClosed)
        #expect(transport.sentReports.isEmpty)
    }
}

/// Scripted poll values plus recorded alerts, both lock-guarded for @Sendable closures.
private final class BatteryScript: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int?]
    private var alertsStorage: [Int] = []

    init(_ values: [Int?]) { self.values = values }

    func next() -> Int? {
        lock.lock(); defer { lock.unlock() }
        return values.isEmpty ? nil : values.removeFirst()
    }

    func recordAlert(_ percent: Int) {
        lock.lock(); alertsStorage.append(percent); lock.unlock()
    }

    var alerts: [Int] { lock.lock(); defer { lock.unlock() }; return alertsStorage }
}

@Suite("BatteryAlertMonitor (EP2-2 core)")
struct BatteryAlertMonitorTests {
    private func makeMonitor(_ values: [Int?], threshold: Int = 15, margin: Int = 5) -> (BatteryAlertMonitor, BatteryScript) {
        let script = BatteryScript(values)
        let monitor = BatteryAlertMonitor(threshold: threshold, hysteresisMargin: margin, poll: { script.next() }, onLowBattery: { script.recordAlert($0) })
        return (monitor, script)
    }

    @Test func firesOnceBelowThresholdAndRearmsAboveThresholdPlusMargin() async {
        // 50 ok, 15 not below, 14 fires, 10 held off, 19 still below re-arm (20), 14 held off, 20 re-arms, 14 fires again.
        let (monitor, script) = makeMonitor([50, 15, 14, 10, 19, 14, 20, 14])
        for _ in 0..<8 { _ = await monitor.pollOnce() }
        #expect(script.alerts == [14, 14])
    }

    @Test func defaultsAreThreshold15Margin5() async {
        let script = BatteryScript([])
        let monitor = BatteryAlertMonitor(poll: { script.next() }, onLowBattery: { _ in })
        #expect(await monitor.threshold == 15)
        #expect(await monitor.hysteresisMargin == 5)
        #expect(await monitor.isArmed)
    }

    @Test func invalidReadingsAreIgnoredAndDoNotDisarmOrRearm() async {
        let (monitor, script) = makeMonitor([nil, 101, 14, nil, 10])
        for _ in 0..<5 { _ = await monitor.pollOnce() }
        // Only the first valid below-threshold reading fires.
        #expect(script.alerts == [14])
        #expect(await monitor.isArmed == false)
    }

    @Test func resetRearms() async {
        let (monitor, script) = makeMonitor([10, 10, 10])
        _ = await monitor.pollOnce()
        _ = await monitor.pollOnce()
        await monitor.reset()
        _ = await monitor.pollOnce()
        #expect(script.alerts == [10, 10])
    }

    @Test func handleReturnsWhetherItFired() async {
        let (monitor, script) = makeMonitor([])
        #expect(await monitor.handle(20) == false)
        #expect(await monitor.handle(14) == true)
        #expect(await monitor.handle(14) == false)
        #expect(await monitor.handle(nil) == false)
        #expect(await monitor.handle(101) == false)
        #expect(script.alerts == [14])
    }
}
