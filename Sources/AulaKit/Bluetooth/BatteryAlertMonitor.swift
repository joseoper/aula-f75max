import Foundation

/// Low-battery alert logic (EP2-2 core). No UI, no transport: the caller injects a
/// poll closure (Bluetooth GATT read/notify, dongle query, ...) and a callback.
///
/// Alert rule, with hysteresis so a battery hovering at the threshold alerts once,
/// not on every poll:
/// - Fires `onLowBattery` exactly once when a valid percent drops **below**
///   `threshold` (default 15) while armed.
/// - Disarms until the percent reaches at least `threshold + hysteresisMargin`
///   (default margin 5, so 20% at the default threshold), which re-arms it.
/// - `nil` polls and out-of-range values (>100) are ignored and change no state.
/// - `reset()` re-arms explicitly (e.g. after the user replaces/charges the battery).
///
/// An actor, so a polling loop and manual `pollOnce()` calls cannot race the state.
public actor BatteryAlertMonitor {
    /// Returns the current battery percent 0...100, or nil when unavailable.
    public typealias Poll = @Sendable () async -> Int?
    /// Called once per threshold crossing, with the percent that crossed.
    public typealias OnLowBattery = @Sendable (_ percent: Int) -> Void

    public let threshold: Int
    public let hysteresisMargin: Int

    private let poll: Poll
    private let onLowBattery: OnLowBattery
    private var armed = true
    private var pollingTask: Task<Void, Never>?

    public init(
        threshold: Int = 15,
        hysteresisMargin: Int = 5,
        poll: @escaping Poll,
        onLowBattery: @escaping OnLowBattery
    ) {
        self.threshold = threshold.clamped(to: 0...100)
        self.hysteresisMargin = max(0, hysteresisMargin)
        self.poll = poll
        self.onLowBattery = onLowBattery
    }

    /// Whether the next below-threshold poll will fire the callback.
    public var isArmed: Bool { armed }

    /// Re-arms the alert so the next below-threshold poll fires again.
    public func reset() { armed = true }

    /// Applies one battery reading. Returns true iff the callback fired.
    /// Invalid readings (nil, <0, >100) are ignored and leave the state unchanged.
    @discardableResult
    public func handle(_ percent: Int?) -> Bool {
        guard let percent, (0...100).contains(percent) else { return false }
        if percent < threshold {
            guard armed else { return false }
            armed = false
            onLowBattery(percent)
            return true
        }
        if percent >= threshold + hysteresisMargin { armed = true }
        return false
    }

    /// Polls once and applies the reading. Returns the raw poll result.
    @discardableResult
    public func pollOnce() async -> Int? {
        let percent = await poll()
        handle(percent)
        return percent
    }

    /// Starts a background loop polling at `interval` (default 60 s). Restarting
    /// replaces any running loop. Call `stop()` to end it; the task retains the
    /// monitor until stopped, so owners should stop on teardown.
    public func start(interval: Duration = .seconds(60)) {
        pollingTask?.cancel()
        pollingTask = Task { [self] in
            while !Task.isCancelled {
                _ = await pollOnce()
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stop() {
        pollingTask?.cancel()
        pollingTask = nil
    }
}
