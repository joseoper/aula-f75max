import Foundation
import IOKit.hid

/// Transport seam for `DongleKeyboardDriver`, so tests drive it with a fake and
/// never touch hardware. Implementations send 32-byte output reports to the
/// receiver and surface input reports (e.g. the battery reply).
///
/// Errors are thrown as `KeyboardDriverError`, matching the wired driver.
public protocol DongleTransport: Sendable {
    /// Sends one 32-byte output report. Throws `KeyboardDriverError` on failure.
    func sendOutputReport(_ report: [UInt8]) async throws
    /// Waits up to `timeout` for the next input report, or returns nil on timeout.
    func receiveInputReport(timeout: Duration) async -> [UInt8]?
    /// Drops input reports buffered so far (used before a battery query, so a
    /// stale reply from an earlier query is never mistaken for the new one).
    func discardPendingInputReports() async
    /// Closes any open device handles. Safe to call repeatedly.
    func close() async
}

/// Talks to the F75 Max through its 2.4G receiver (05AC:024F).
///
/// **Not verified on hardware in this project yet** — byte layouts come from
/// `Docs/Hardware-Protocol-Notes.md` (community reverse-engineering). Golden-byte
/// tests pin the packets; a hardware capture against `aulactl` is still required
/// before release, per `CONTRIBUTING.md`.
///
/// An actor, mirroring `WiredKeyboardDriver`: commands never interleave, and the
/// transport's synchronous HID calls run off the main thread. The 2.4G notes give
/// no pacing, so the wired driver's 35 ms pause is reused as a configurable
/// default (`sendInterval`) — treat it as unconfirmed for this link.
public actor DongleKeyboardDriver {
    private let transport: any DongleTransport
    private let sendInterval: Duration

    /// Creates a driver backed by real IOHID devices (pages 0xFF59/0xFF60).
    public init(sendInterval: Duration = .milliseconds(35)) {
        self.transport = IOHIDDongleTransport()
        self.sendInterval = sendInterval
    }

    /// Creates a driver on an injected transport (tests use a fake).
    public init(transport: any DongleTransport, sendInterval: Duration = .milliseconds(35)) {
        self.transport = transport
        self.sendInterval = sendInterval
    }

    /// Whether a 2.4G receiver (data or command page) is present right now.
    /// Needs no open and no permission. Reflects the real IOHID devices.
    public static var isAvailable: Bool {
        IOHIDDongleTransport.isPresent
    }

    /// Sends the RGB commit report followed by the RGB set report (commit first,
    /// per the protocol notes).
    public func applyLighting(_ settings: LightingSettings) async throws {
        try await send(AulaDongleProtocol.lightingReports(settings))
    }

    /// Sends the single response/sleep report, optionally with game-mode flags.
    public func applyPerformance(_ settings: KeyboardSettings, gameMode: AulaDongleProtocol.GameModeSettings? = nil) async throws {
        try await send([AulaDongleProtocol.responseSleepReport(settings: settings, gameMode: gameMode)])
    }

    /// Queries the battery over the receiver. Sends the battery query report,
    /// discarding any input buffered before it, then waits up to `timeout` for
    /// the `20 01 ?? percent` reply.
    ///
    /// - Returns: the percent 0...100, or nil if no valid reply arrived in time.
    /// - Throws: `KeyboardDriverError` when the report cannot be sent at all.
    public func batteryLevel(timeout: Duration = .seconds(2)) async throws -> Int? {
        await transport.discardPendingInputReports()
        try await send([AulaDongleProtocol.batteryQueryReport()], closeOnError: true)
        guard let reply = await transport.receiveInputReport(timeout: timeout) else { return nil }
        return AulaDongleProtocol.batteryPercent(fromInputReport: reply)
    }

    public func close() async {
        await transport.close()
    }

    // MARK: - Sending

    private func send(_ reports: [[UInt8]], closeOnError: Bool = true) async throws {
        do {
            for report in reports {
                try Task.checkCancellation()
                if sendInterval > .zero { try await Task.sleep(for: sendInterval) }
                try await transport.sendOutputReport(report)
            }
        } catch {
            // The receiver may have been unplugged. Reopen on the next command.
            if closeOnError { await transport.close() }
            throw error
        }
    }
}

// MARK: - IOHID transport

/// Real transport over the receiver's HID interfaces: 32-byte output reports go to
/// the data page (0xFF60); input reports (battery reply) are collected from whichever
/// of the data/command pages (0xFF60/0xFF59) delivers them, since the notes do not
/// say which interface replies arrive on. Lighting and battery were validated
/// on hardware 2026-12-12 (see the validation log in
/// Docs/Hardware-Protocol-Notes.md); response/sleep/game-mode reports share
/// this transport but have not yet been observed firing.
private final class IOHIDDongleTransport: DongleTransport, @unchecked Sendable {
    /// One open interface plus the buffer its input callback writes into.
    private final class Channel: @unchecked Sendable {
        let device: IOHIDDevice
        let buffer: UnsafeMutablePointer<UInt8>
        init(device: IOHIDDevice) {
            self.device = device
            buffer = .allocate(capacity: 512)
        }
    }

    static var isPresent: Bool {
        findDevice(usagePage: AulaDeviceIdentifiers.UsagePage.dongleRaw) != nil
            || findDevice(usagePage: AulaDeviceIdentifiers.UsagePage.dongleCommand) != nil
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "aula.dongle.input")
    private let cancelled = DispatchSemaphore(value: 0)
    private var dataChannel: Channel?
    private var commandChannel: Channel?
    private var pending: [[UInt8]] = []

    func sendOutputReport(_ report: [UInt8]) async throws {
        try ensureOpen()
        let channel = lock.withLock { dataChannel }
        guard let channel else { throw KeyboardDriverError.notConnected }
        let status = report.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(channel.device, kIOHIDReportTypeOutput, 0, $0.baseAddress!, $0.count)
        }
        guard status == kIOReturnSuccess else {
            throw KeyboardDriverError.reportFailed(operation: "SET_REPORT (output)", status: status)
        }
    }

    func receiveInputReport(timeout: Duration) async -> [UInt8]? {
        do { try ensureOpen() } catch { return nil }
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let next = popPending() { return next }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return popPending()
    }

    func discardPendingInputReports() async {
        lock.withLock { pending.removeAll() }
    }

    func close() async {
        let channels = lock.withLock { () -> [Channel] in
            let channels = [dataChannel, commandChannel].compactMap { $0 }
            dataChannel = nil
            commandChannel = nil
            pending.removeAll()
            return channels
        }
        shutdown(channels)
    }

    /// Synchronous shutdown: cancel, wait out input callbacks, then close and free
    /// buffers. Kept out of async context because NSLock/semaphore waits are
    /// unavailable there on recent SDKs.
    private func shutdown(_ channels: [Channel]) {
        guard !channels.isEmpty else { return }
        for channel in channels { IOHIDDeviceCancel(channel.device) }
        // No callback may still be running when the buffers are freed.
        _ = cancelled.wait(timeout: .now() + 1)
        for channel in channels {
            IOHIDDeviceClose(channel.device, IOOptionBits(kIOHIDOptionsTypeNone))
            channel.buffer.deallocate()
        }
    }

    private func ensureOpen() throws {
        lock.lock(); let alreadyOpen = dataChannel != nil; lock.unlock()
        if alreadyOpen { return }
        typealias Page = AulaDeviceIdentifiers.UsagePage
        guard let dataDevice = Self.findDevice(usagePage: Page.dongleRaw) else {
            throw KeyboardDriverError.notConnected
        }
        let dataChannel = try openChannel(dataDevice)
        lock.lock(); self.dataChannel = dataChannel; lock.unlock()
        if let commandDevice = Self.findDevice(usagePage: Page.dongleCommand) {
            do {
                let commandChannel = try openChannel(commandDevice)
                lock.lock(); self.commandChannel = commandChannel; lock.unlock()
            } catch {
                awaitCloseSyncFor(dataChannel)
                throw error
            }
        }
    }

    private func awaitCloseSyncFor(_ channel: Channel) {
        lock.lock(); dataChannel = nil; lock.unlock()
        IOHIDDeviceCancel(channel.device)
        _ = cancelled.wait(timeout: .now() + 1)
        IOHIDDeviceClose(channel.device, IOOptionBits(kIOHIDOptionsTypeNone))
        channel.buffer.deallocate()
    }

    private func openChannel(_ device: IOHIDDevice) throws -> Channel {
        let status = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard status == kIOReturnSuccess else { throw KeyboardDriverError.openFailed(status) }
        let channel = Channel(device: device)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, channel.buffer, 512, { context, result, _, _, _, report, length in
            guard let context, result == kIOReturnSuccess, length > 0 else { return }
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            Unmanaged<IOHIDDongleTransport>.fromOpaque(context).takeUnretainedValue().appendPending(bytes)
        }, context)
        IOHIDDeviceSetDispatchQueue(device, queue)
        IOHIDDeviceSetCancelHandler(device) { [cancelled] in cancelled.signal() }
        lock.lock(); pending.removeAll(); lock.unlock()
        IOHIDDeviceActivate(device)
        return channel
    }

    private func appendPending(_ bytes: [UInt8]) {
        lock.lock(); pending.append(bytes); lock.unlock()
    }

    private func popPending() -> [UInt8]? {
        lock.lock(); defer { lock.unlock() }
        return pending.isEmpty ? nil : pending.removeFirst()
    }

    private static func findDevice(usagePage: Int) -> IOHIDDevice? {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: AulaDeviceIdentifiers.wirelessVendorID,
            kIOHIDProductIDKey: AulaDeviceIdentifiers.wirelessProductID,
            kIOHIDPrimaryUsagePageKey: usagePage,
        ] as NSDictionary)
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return nil }
        return devices.first
    }
}
