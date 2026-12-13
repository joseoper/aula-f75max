import AulaDesignSystem
import AulaKit
import SwiftUI

/// The dashboard's battery readout: ring, percentage, charging state, estimated time left,
/// and how fresh the reading is.
struct BatteryPanel: View {
    @Environment(KeyboardStore.self) private var store

    /// Manufacturer figures for the 4000 mAh battery: about 30 h with lighting on, 80 h with it off.
    private static let hoursWithLighting = 30.0
    private static let hoursWithoutLighting = 80.0

    var body: some View {
        let level = store.displayedBatteryLevel

        TimelineView(.everyMinute) { _ in
            HStack(spacing: Spacing.md) {
                BatteryRing(
                    level: level,
                    isPluggedIn: store.isPluggedIn,
                    isStale: level != nil && !store.isBatteryLevelLive
                )
                .frame(width: 76, height: 76)

                VStack(alignment: .leading, spacing: Spacing.xxxs) {
                    Text("Battery")
                        .font(Typography.label)
                        .foregroundStyle(Palette.textSecondary)
                    Text(title(level: level))
                        .font(Typography.title)
                        .foregroundStyle(Palette.textPrimary)
                        .contentTransition(.numericText())
                    Text(status(level: level))
                        .font(Typography.caption)
                        .foregroundStyle(statusColor(level: level))
                    if let detail = detail {
                        Text(detail)
                            .font(Typography.caption)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
                .frame(minWidth: 180, alignment: .leading)
            }
            .padding(.vertical, Spacing.sm)
            .padding(.leading, Spacing.sm)
            .padding(.trailing, Spacing.lg)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.xl, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func title(level: Int?) -> String {
        if let level { return "\(level)%" }
        switch store.primary?.kind {
        case .bluetooth, .dongle: return String(localized: "Reading…", bundle: .module)
        case .wired: return String(localized: "Plugged in", bundle: .module)
        default: return String(localized: "Unknown", bundle: .module)
        }
    }

    private func status(level: Int?) -> String {
        switch store.primary?.kind {
        case .wired:
            return String(localized: "Charging over USB-C", bundle: .module)
        case .bluetooth:
            guard let level, store.isBatteryLevelLive else { return String(localized: "Takes up to 5 seconds", bundle: .module) }
            return hoursLeftDescription(level: level)
        case .dongle:
            guard let level, store.isBatteryLevelLive else { return String(localized: "Reading battery over 2.4G…", bundle: .module) }
            return hoursLeftDescription(level: level)
        case nil:
            return level == nil ? String(localized: "Connect over Bluetooth to read it", bundle: .module) : String(localized: "Keyboard not connected", bundle: .module)
        }
    }

    private func hoursLeftDescription(level: Int) -> String {
        let base = store.lighting.mode == .off ? Self.hoursWithoutLighting : Self.hoursWithLighting
        let hours = Double(level) / 100 * base
        let lightingNote = store.lighting.mode == .off ? String(localized: "lighting off", bundle: .module) : String(localized: "lighting on", bundle: .module)
        return hours >= 1
            ? String(localized: "About \(Int(hours.rounded())) h left, \(lightingNote)", bundle: .module)
            : String(localized: "Less than an hour left", bundle: .module)
    }

    private func statusColor(level: Int?) -> Color {
        if store.isPluggedIn { return Palette.success }
        guard let level, store.isBatteryLevelLive else { return Palette.textSecondary }
        return level <= 20 ? Palette.warning : Palette.textSecondary
    }

    /// Where the number came from, when it isn't live.
    private var detail: String? {
        if store.isBatteryLevelLive {
            return store.primary?.kind == .dongle
                ? String(localized: "Live over 2.4G", bundle: .module)
                : String(localized: "Live over Bluetooth", bundle: .module)
        }
        guard let reading = store.lastBatteryReading else {
            return store.isPluggedIn ? String(localized: "The keyboard reports battery over Bluetooth only", bundle: .module) : nil
        }
        let age = reading.date.formatted(.relative(presentation: .named))
        return store.primary?.kind == .dongle
            ? String(localized: "Last 2.4G reading, \(age)", bundle: .module)
            : String(localized: "Last Bluetooth reading, \(age)", bundle: .module)
    }
}
