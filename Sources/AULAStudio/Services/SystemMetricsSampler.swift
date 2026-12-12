import AulaKit
import Foundation
import IOKit
import IOKit.ps

/// Samples real host metrics for `SystemWidgetRenderer` (app layer only; the
/// renderer in AulaKit stays pure by taking `SystemMetrics` as input).
///
/// Real vs. unavailable:
/// - CPU: real. Delta between successive `host_cpu_load_info` tick samples;
///   the very first sample (no previous ticks yet) falls back to the 1-minute
///   load average over the active CPU count.
/// - Memory: real, from `host_statistics64` / `HOST_VM_INFO64`
///   (active + inactive + speculative + wired + compressor pages, against
///   `ProcessInfo.physicalMemory`).
/// - Battery: the caller-supplied keyboard percent (e.g.
///   `KeyboardStore.displayedBatteryLevel`) wins when present; otherwise this
///   Mac's own internal battery via IOKit power sources. When neither exists
///   (desktop Mac on AC) the value is 100 — mains-powered, no battery to drain.
/// - Temperature: always `nil`. There is no clean public API for CPU
///   temperature on macOS, so we never fabricate one.
///
/// Demo mode (`isDemo: true`, matching `DemoSources` / `AppEnvironment`)
/// returns fixed synthetic values instead; the panel labels them as demo.
enum SystemMetricsSampler {
    /// - Parameters:
    ///   - keyboardBatteryPercent: percent from `KeyboardStore` when known
    ///     (`nil` on USB-C, where the keyboard does not report a live level).
    ///   - isDemo: synthetic values for UI previews without hardware.
    static func current(keyboardBatteryPercent: Double? = nil, isDemo: Bool = false) -> SystemMetrics {
        if isDemo {
            return SystemMetrics(
                cpuPercent: 34,
                memoryUsedPercent: 58,
                batteryPercent: keyboardBatteryPercent ?? 82,
                temperatureCelsius: 47
            )
        }
        return SystemMetrics(
            cpuPercent: cpuPercent(),
            memoryUsedPercent: memoryUsedPercent(),
            batteryPercent: keyboardBatteryPercent ?? macBatteryPercent() ?? 100,
            temperatureCelsius: nil
        )
    }

    // MARK: - CPU

    private final class TickStore: @unchecked Sendable {
        private let lock = NSLock()
        private var ticks: [UInt32]?

        func takeAndReplace(with newTicks: [UInt32]) -> [UInt32]? {
            lock.lock()
            defer { lock.unlock() }
            let previous = ticks
            ticks = newTicks
            return previous
        }
    }

    private static let ticks = TickStore()

    private static func cpuPercent() -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_info(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else {
            return loadAveragePercent()
        }
        // Signed ticks wrap on overflow; normalize to unsigned for deltas.
        let rawTicks = withUnsafeBytes(of: &info) { buffer -> [integer_t] in
            Array(buffer.bindMemory(to: integer_t.self))
        }
        let currentTicks = rawTicks.map { UInt32(bitPattern: $0) }

        let previous = ticks.takeAndReplace(with: currentTicks)

        guard let previous else { return loadAveragePercent() }
        let totalDelta = zip(currentTicks, previous).reduce(UInt64(0)) { $0 + UInt64($1.0 &- $1.1) }
        guard totalDelta > 0, currentTicks.indices.contains(Int(CPU_STATE_IDLE)) else { return loadAveragePercent() }
        let idleDelta = UInt64(currentTicks[Int(CPU_STATE_IDLE)] &- previous[Int(CPU_STATE_IDLE)])
        return clamp(100 * (1 - Double(idleDelta) / Double(totalDelta)))
    }

    /// 1-minute load average as a percent of capacity; used to seed the first
    /// CPU sample before a tick delta exists.
    private static func loadAveragePercent() -> Double {
        var load = [Double](repeating: 0, count: 1)
        guard getloadavg(&load, 1) == 1 else { return 0 }
        let cpus = max(1, ProcessInfo.processInfo.activeProcessorCount)
        return clamp(load[0] / Double(cpus) * 100)
    }

    // MARK: - Memory

    private static func memoryUsedPercent() -> Double {
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS, pageSize > 0 else { return 0 }

        var vmStats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vmStats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else {
            return 0
        }
        let usedPages = UInt64(vmStats.active_count) + UInt64(vmStats.inactive_count)
            + UInt64(vmStats.speculative_count) + UInt64(vmStats.wire_count)
            + UInt64(vmStats.compressor_page_count)
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        guard totalBytes > 0 else { return 0 }
        return clamp(Double(usedPages) * Double(pageSize) / totalBytes * 100)
    }

    // MARK: - Battery (this Mac)

    /// Percent of this Mac's internal battery, or `nil` when there is none.
    private static func macBatteryPercent() -> Double? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue()
        else { return nil }
        for index in 0..<CFArrayGetCount(sources) {
            guard let pointer = CFArrayGetValueAtIndex(sources, index) else { continue }
            let source = Unmanaged<CFTypeRef>.fromOpaque(pointer).takeUnretainedValue()
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as NSDictionary?,
                  (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let current = (description[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue,
                  let maximum = (description[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue,
                  maximum > 0
            else { continue }
            return clamp(current / maximum * 100)
        }
        return nil
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 100)
    }
}
