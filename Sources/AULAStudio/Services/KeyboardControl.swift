import AppKit
import AulaKit
import Foundation
import Observation

/// Everything the app writes to the keyboard: lighting, settings, clock and screen.
///
/// Lighting and settings go over USB-C (`WiredKeyboardDriver`) or the 2.4G receiver
/// (`DongleKeyboardDriver`), whichever link is primary. Clock sync and screen uploads are
/// wired-only: the dongle protocol documents neither, so both stay gated to USB-C instead
/// of inventing packets. Lighting and settings edits coalesce, keeping only the newest
/// values while a write is in flight.
@MainActor
@Observable
final class KeyboardControl {
    enum WriteStatus: Equatable {
        case idle
        case writing
        case done
        case failed(String)
    }

    struct UploadState: Equatable {
        var sent: Int
        var total: Int
        var startedAt: Date

        var fraction: Double { total == 0 ? 0 : Double(sent) / Double(total) }

        var remaining: TimeInterval? {
            guard sent > 2 else { return nil }
            let elapsed = Date().timeIntervalSince(startedAt)
            return elapsed / Double(sent) * Double(total - sent)
        }
    }

    /// Why writing isn't possible right now, or `nil` when a writable link (USB-C or the
    /// 2.4G receiver) is ready. Clock/display availability is tracked separately below.
    private(set) var unavailableReason: String? = String(localized: "Keyboard not connected.", bundle: .module)
    var isAvailable: Bool { unavailableReason == nil }

    /// The link currently carrying writes, as last reported by `connectionChanged`.
    private(set) var connectionKind: ConnectionKind?
    private(set) var isDemoConnection = false

    var isWired: Bool { !isDemoConnection && connectionKind == .wired }
    var isDongle: Bool { !isDemoConnection && connectionKind == .dongle }
    /// Only USB-C can sync the keyboard clock; over the dongle no clock packet is documented.
    var supportsClockSync: Bool { isWired }

    /// Why screen uploads aren't possible right now, or `nil` when they are. Unlike
    /// `unavailableReason`, this stays non-nil over the dongle: display-over-2.4G is
    /// undocumented, so uploads remain wired-only even though lighting/settings work.
    var displayUnavailableReason: String? {
        if isDongle {
            return String(localized: "Screen uploads aren't available over the 2.4G receiver yet. Plug in the USB-C cable to upload to the screen.", bundle: .module)
        }
        return unavailableReason
    }

    /// Last valid percent read from the dongle battery query, or `nil` when not on 2.4G
    /// (or before the first valid reply). Transient nil/timeout polls leave this untouched.
    private(set) var dongleBatteryLevel: Int?

    /// Percent that crossed the low-battery threshold, while the alert is showing.
    /// Cleared when a poll reaches the re-arm level or the dongle link goes away.
    private(set) var lowBatteryPercent: Int?
    var isLowBattery: Bool { lowBatteryPercent != nil }
    var lowBatteryMessage: String? {
        lowBatteryPercent.map { String(localized: "Keyboard battery low (\($0)%). Plug in USB-C to charge.", bundle: .module) }
    }

    /// Feed for `KeyboardStore`: called with each valid dongle percent, and with `nil`
    /// when the dongle link is torn down so the store can drop the live reading.
    var onDongleBatteryLevel: (@MainActor (Int?) -> Void)?
    /// Hook for a `ToastCenter` warning: called once per threshold crossing with the
    /// percent that crossed. The composition root sets this (the store via `AppEnvironment`).
    var onLowBattery: (@MainActor (Int) -> Void)?

    private(set) var lightingStatus: WriteStatus = .idle
    private(set) var settingsStatus: WriteStatus = .idle
    private(set) var clockStatus: WriteStatus = .idle
    private(set) var lastClockSync: Date?
    private(set) var upload: UploadState?
    private(set) var uploadStatus: WriteStatus = .idle

    /// Last settings sent (the firmware can't report them back).
    var settings: KeyboardSettings {
        didSet {
            guard settings != oldValue else { return }
            persist(settings, key: Keys.settings)
            queueSettings()
        }
    }

    /// Shows the keyboard clock as 1–12 instead of 0–23 (the firmware has no AM/PM).
    var keyboardTwelveHour: Bool {
        didSet {
            guard keyboardTwelveHour != oldValue else { return }
            UserDefaults.standard.set(keyboardTwelveHour, forKey: Keys.keyboardTwelveHour)
            Task { await syncClock() }
        }
    }

    var autoSyncClock: Bool {
        didSet {
            UserDefaults.standard.set(autoSyncClock, forKey: Keys.autoSyncClock)
            updateClockTimer()
            if autoSyncClock, !oldValue { Task { await syncClock() } }
        }
    }

    private let driver = WiredKeyboardDriver()
    private let dongleDriver = DongleKeyboardDriver()
    /// Created lazily on the first dongle connection (its poll closure needs `self`).
    private var batteryMonitor: BatteryAlertMonitor?
    private var pendingLighting: LightingSettings?
    private var lightingWorker: Task<Void, Never>?
    private var settingsWorker: Task<Void, Never>?
    private var settingsDirty = false
    private var clockTimer: Task<Void, Never>?
    private var clockObservers: [NSObjectProtocol] = []

    /// Roughly how long the begin and select handshakes take before the time packet goes out.
    private static let clockSendLatency: TimeInterval = 0.2

    /// Low-battery alert rule shared with `BatteryAlertMonitor`: alert once below 15%,
    /// clear/re-arm at 20%.
    static let batteryAlertThreshold = 15
    static let batteryAlertHysteresis = 5
    static let batteryPollInterval: Duration = .seconds(60)

    private enum Keys {
        static let settings = "keyboard.settings.v1"
        static let autoSyncClock = "keyboard.autoSyncClock"
        static let lastClockSync = "keyboard.lastClockSync"
        static let keyboardTwelveHour = "keyboard.twelveHourClock"
    }

    init() {
        settings = UserDefaults.standard.data(forKey: Keys.settings)
            .flatMap { try? JSONDecoder().decode(KeyboardSettings.self, from: $0) } ?? KeyboardSettings()
        autoSyncClock = UserDefaults.standard.object(forKey: Keys.autoSyncClock) as? Bool ?? true
        keyboardTwelveHour = UserDefaults.standard.bool(forKey: Keys.keyboardTwelveHour)
        lastClockSync = UserDefaults.standard.object(forKey: Keys.lastClockSync) as? Date
        observeClockChanges()
    }

    /// Re-syncs after sleep and when the Mac's clock or time zone changes.
    private func observeClockChanges() {
        let resync: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.autoSyncClock, self.isWired else { return }
                // Give USB a moment to come back after wake.
                try? await Task.sleep(for: .seconds(2))
                await self.syncClock()
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        clockObservers = [
            workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: resync),
            NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main, using: resync),
            NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main, using: resync),
        ]
    }

    /// Time until just after the next full hour, so the sync lands on the new hour.
    static func secondsUntilNextHour(from now: Date = Date(), calendar: Calendar = .current) -> TimeInterval {
        let nextHour = calendar.nextDate(after: now, matching: DateComponents(minute: 0, second: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
        return max(1, nextHour.timeIntervalSince(now) + 0.5)
    }

    private func updateClockTimer() {
        clockTimer?.cancel()
        clockTimer = nil
        // Wired-only: the dongle link has no documented clock packet, so no timer there.
        guard isWired, autoSyncClock else { return }
        // Re-sync on every hour: this corrects drift, and in 12-hour mode it turns the
        // firmware's 13:00 into 1:00 right away.
        clockTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.secondsUntilNextHour()))
                guard !Task.isCancelled, let self else { return }
                await self.syncClock()
            }
        }
    }

    // MARK: Connection

    func connectionChanged(to kind: ConnectionKind?, isDemo: Bool) {
        let wasDongle = isDongle
        let wasWired = isWired
        connectionKind = kind
        isDemoConnection = isDemo
        switch kind {
        case _ where isDemo:
            unavailableReason = String(localized: "Demo keyboard: changes stay on screen.", bundle: .module)
        case .wired:
            unavailableReason = nil
        case .bluetooth:
            unavailableReason = String(localized: "The F75 Max doesn't accept settings over Bluetooth (AULA's own driver says the same). Plug in the USB-C cable. The keyboard keeps everything when you switch back.", bundle: .module)
        case .dongle:
            // Lighting, performance settings and battery work over the 2.4G receiver;
            // clock sync and screen uploads stay wired-only (see the gates below).
            unavailableReason = nil
        case nil:
            unavailableReason = String(localized: "Keyboard not connected.", bundle: .module)
        }

        if isDongle, !wasDongle {
            startDongleBatteryPolling()
        } else if !isDongle, wasDongle {
            stopDongleBatteryPolling()
        }

        // Clock sync is wired-only, so it keys off becoming wired (not merely available:
        // a dongle -> USB-C switch keeps availability but must still sync and re-arm).
        if isWired, !wasWired, autoSyncClock {
            Task { await syncClock() }
        }
        updateClockTimer()
        if !isAvailable {
            lightingStatus = .idle
            settingsStatus = .idle
            clockStatus = .idle
            if upload != nil {
                upload = nil
                uploadStatus = .failed(String(localized: "Keyboard disconnected during upload.", bundle: .module))
            }
        }
    }

    // MARK: Dongle battery (EP2-2)

    /// Polls the dongle battery every `batteryPollInterval` while on 2.4G. Valid polls
    /// feed the store's battery display through `onDongleBatteryLevel`; nil/timeout polls
    /// are ignored by both the monitor and the display path (no false alerts, no flicker).
    private func startDongleBatteryPolling() {
        let monitor = batteryMonitor ?? makeBatteryMonitor()
        batteryMonitor = monitor
        Task { await monitor.start(interval: Self.batteryPollInterval) }
    }

    private func makeBatteryMonitor() -> BatteryAlertMonitor {
        let dongleDriver = self.dongleDriver
        return BatteryAlertMonitor(
            threshold: Self.batteryAlertThreshold,
            hysteresisMargin: Self.batteryAlertHysteresis,
            poll: { [weak self] in
                let level: Int?
                do {
                    level = try await dongleDriver.batteryLevel()
                } catch {
                    level = nil
                }
                if let level {
                    await MainActor.run { [weak self] in self?.recordDongleBatteryReading(level) }
                }
                return level
            },
            onLowBattery: { [weak self] percent in
                Task { @MainActor [weak self] in self?.handleLowBattery(percent) }
            }
        )
    }

    /// Stops polling, re-arms the monitor for the next dongle session, closes the dongle
    /// transport and clears all low-battery state.
    private func stopDongleBatteryPolling() {
        lowBatteryPercent = nil
        dongleBatteryLevel = nil
        onDongleBatteryLevel?(nil)
        guard let batteryMonitor else { return }
        let dongleDriver = self.dongleDriver
        Task {
            await batteryMonitor.stop()
            await batteryMonitor.reset()
            await dongleDriver.close()
        }
    }

    private func recordDongleBatteryReading(_ level: Int) {
        guard isDongle else { return }
        dongleBatteryLevel = level
        onDongleBatteryLevel?(level)
        // Mirror the monitor's re-arm point so the warning clears once charged enough.
        if level >= Self.batteryAlertThreshold + Self.batteryAlertHysteresis {
            lowBatteryPercent = nil
        }
    }

    private func handleLowBattery(_ percent: Int) {
        guard isDongle else { return }
        lowBatteryPercent = percent
        onLowBattery?(percent)
    }

    /// Game-mode key locks for `AulaDongleProtocol.GameModeSettings`, derived only from
    /// documented `KeyboardSettings` fields. There is no standalone "game mode" toggle in
    /// the model, so it counts as enabled when any key lock is on.
    static func gameModeSettings(from settings: KeyboardSettings) -> AulaDongleProtocol.GameModeSettings {
        AulaDongleProtocol.GameModeSettings(
            enabled: settings.disableWindowsKey || settings.disableAltF4 || settings.disableAltTab,
            disableAltTab: settings.disableAltTab,
            disableAltF4: settings.disableAltF4,
            disableWindowsKey: settings.disableWindowsKey
        )
    }

    // MARK: Lighting

    /// Queues `lighting` for the keyboard. Only the newest request is sent.
    func applyLighting(_ lighting: LightingSettings) {
        guard isAvailable else { return }
        pendingLighting = lighting
        guard lightingWorker == nil else { return }
        lightingWorker = Task { [weak self] in
            // Let a burst of edits (a slider drag) settle into one write.
            try? await Task.sleep(for: .milliseconds(60))
            await self?.drainLighting()
        }
    }

    private func drainLighting() async {
        while let next = pendingLighting, isAvailable {
            pendingLighting = nil
            lightingStatus = .writing
            do {
                if isDongle {
                    try await dongleDriver.applyLighting(next)
                } else {
                    try await driver.applyLighting(next)
                }
                lightingStatus = .done
            } catch {
                lightingStatus = .failed(error.localizedDescription)
            }
        }
        lightingWorker = nil
    }

    // MARK: Settings

    func resendSettings() {
        queueSettings()
    }

    private func queueSettings() {
        guard isAvailable else { return }
        settingsDirty = true
        guard settingsWorker == nil else { return }
        settingsWorker = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            await self?.drainSettings()
        }
    }

    private func drainSettings() async {
        while settingsDirty, isAvailable {
            settingsDirty = false
            settingsStatus = .writing
            do {
                if isDongle {
                    try await dongleDriver.applyPerformance(settings, gameMode: Self.gameModeSettings(from: settings))
                } else {
                    try await driver.applySettings(settings)
                }
                settingsStatus = .done
            } catch {
                settingsStatus = .failed(error.localizedDescription)
            }
        }
        settingsWorker = nil
    }

    // MARK: Clock

    func syncClock() async {
        // Wired-only: no clock packet is documented for the dongle (or Bluetooth/demo),
        // so this is a silent no-op rather than a failing write on those links.
        guard isWired else { return }
        clockStatus = .writing
        do {
            let now = Date()
            // The firmware takes whole seconds. Aim for the moment the time packet arrives, rounded.
            let target = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate + Self.clockSendLatency).rounded())
            try await driver.syncClock(date: target, twelveHour: keyboardTwelveHour)
            lastClockSync = now
            UserDefaults.standard.set(now, forKey: Keys.lastClockSync)
            clockStatus = .done
        } catch {
            clockStatus = .failed(error.localizedDescription)
        }
    }

    // MARK: Screen

    var isUploading: Bool { upload != nil }

    func clearUploadStatus() {
        if !isUploading { uploadStatus = .idle }
    }

    /// Uploads fitted frames to the screen. Returns whether the keyboard confirmed every chunk.
    @discardableResult
    func uploadScreen(_ frames: [DisplayEncoder.Frame]) async -> Bool {
        guard isAvailable, !isUploading else { return false }
        // Dongle is "available" for lighting/settings, but screen upload over 2.4G is
        // undocumented, so it refuses here with its own reason instead of sending.
        guard displayUnavailableReason == nil else {
            uploadStatus = .failed(displayUnavailableReason ?? String(localized: "Screen uploads aren't available over the 2.4G receiver yet. Plug in the USB-C cable to upload to the screen.", bundle: .module))
            return false
        }
        upload = UploadState(sent: 0, total: 0, startedAt: Date())
        let stream = await Task.detached(priority: .userInitiated) { DisplayEncoder.stream(for: frames) }.value
        let total = stream.count / DisplayEncoder.chunkLength
        upload = UploadState(sent: 0, total: total, startedAt: Date())
        uploadStatus = .writing
        defer { upload = nil }
        do {
            let acknowledged = try await driver.uploadDisplay(stream) { progress in
                Task { @MainActor [weak self] in
                    self?.upload?.sent = progress.sentChunks
                }
            }
            if acknowledged == total {
                uploadStatus = .done
                return true
            }
            uploadStatus = .failed(String(localized: "The keyboard confirmed \(acknowledged) of \(total) parts. Try uploading again.", bundle: .module))
            return false
        } catch {
            uploadStatus = .failed(error.localizedDescription)
            return false
        }
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
