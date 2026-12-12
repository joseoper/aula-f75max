import AulaDesignSystem
import AulaKit
import SwiftUI

struct DashboardView: View {
    @Environment(KeyboardStore.self) private var store
    @AppStorage(PreferenceKey.timeFormat) private var timeFormat = TimeFormatPreference.system.rawValue
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var router = router

        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                header

                ForEach(visibleNotices) { notice in
                    Callout(
                        notice.tone,
                        title: notice.title,
                        message: notice.message,
                        actionTitle: notice.actionTitle,
                        action: notice.action,
                        onDismiss: {
                            withAnimation(Motion.animation(Motion.smooth, reduceMotion: reduceMotion)) {
                                _ = router.dismissedNotices.insert(notice.id)
                            }
                        }
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                KeyboardStageCard(selection: $router.selectedKeyIDs)
                    .overlay(alignment: .topTrailing) {
                        if let key = selectedKey {
                            KeyInspector(key: key) { router.selectedKeyIDs = [] }
                                .padding(Spacing.md)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .animation(Motion.animation(Motion.smooth, reduceMotion: reduceMotion), value: selectedKey?.id)

                statGrid

                if router.showsKeyTester {
                    KeyTesterCard()
                        .transition(.opacity)
                }
            }
            .padding(Spacing.xl)
            .pageContainer(.wide)
        }
        .background(Palette.canvas)
    }

    private var selectedKey: KeyDefinition? {
        guard router.selectedKeyIDs.count == 1, let id = router.selectedKeyIDs.first else { return nil }
        return store.keyByID[id]
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(store.primary?.productName ?? store.layout.name)
                    .font(Typography.largeTitle)
                    .foregroundStyle(Palette.textPrimary)
                HStack(spacing: Spacing.xs) {
                    StatusPill(connectionLabel, state: store.isConnected ? .connected : .disconnected)
                    if store.isDemo {
                        StatusPill(String(localized: "Demo", bundle: .module), state: .warning)
                    }
                    Toggle(isOn: Binding(get: { router.showsKeyTester }, set: { router.showsKeyTester = $0 })) {
                        Label("Key Tester", systemImage: "keyboard.badge.eye")
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .help("Show live key events and check the layout against your keyboard")
                }
            }
            Spacer()
            BatteryPanel()
        }
    }

    private var connectionLabel: String {
        guard let primary = store.primary else { return String(localized: "Not connected", bundle: .module) }
        return String(localized: "Connected · \(primary.kind.title)", bundle: .module)
    }

    private struct Notice: Identifiable {
        /// Includes the condition that triggered it, so a changed situation shows again.
        let id: String
        let tone: Callout.Tone
        let title: String
        let message: String
        var actionTitle: String?
        var action: (() -> Void)?
    }

    private var visibleNotices: [Notice] {
        [lowBatteryNotice, capabilityNotice, inputMonitoringNotice]
            .compactMap { $0 }
            .filter { !router.dismissedNotices.contains($0.id) }
    }

    private var lowBatteryNotice: Notice? {
        guard store.isBatteryLevelLive, !store.isPluggedIn, let level = store.batteryLevel, level <= 20 else { return nil }
        let critical = level <= 10
        return Notice(
            id: critical ? "battery.critical" : "battery.low",
            tone: critical ? .danger : .warning,
            title: String(localized: "Battery at \(level)%", bundle: .module),
            message: String(localized: "Plug in the USB-C cable to charge. Turning lighting off or lowering brightness makes the battery last much longer.", bundle: .module)
        )
    }

    private var capabilityNotice: Notice? {
        guard let primary = store.primary else {
            return Notice(
                id: "connection.none",
                tone: .info,
                title: String(localized: "Connect your F75 Max", bundle: .module),
                message: String(localized: "Plug in USB-C, insert the 2.4G receiver, or pair over Bluetooth. AULA Studio picks it up automatically, no restart needed.", bundle: .module)
            )
        }
        if primary.kind == .bluetooth {
            return Notice(
                id: "connection.bluetooth",
                tone: .info,
                title: String(localized: "Connected over Bluetooth", bundle: .module),
                message: String(localized: "Live keys, knob and battery work over Bluetooth. To change lighting, the screen or keyboard settings, plug in the USB-C cable; the keyboard doesn't accept changes over Bluetooth. It keeps them when you switch back.", bundle: .module)
            )
        }
        return nil
    }

    private var inputMonitoringNotice: Notice? {
        guard store.inputAccess != .granted else { return nil }
        let denied = store.inputAccess == .denied
        return Notice(
            id: "inputMonitoring",
            tone: .info,
            title: String(localized: "Enable live key preview", bundle: .module),
            message: String(localized: "Allow Input Monitoring so the on-screen keyboard can mirror your key presses and knob turns. AULA Studio never records or stores what you type.", bundle: .module)
                + (denied ? String(localized: " Turn on AULA Studio (or your terminal, if you launched from one), then come back.", bundle: .module) : ""),
            actionTitle: denied ? String(localized: "Open Settings", bundle: .module) : String(localized: "Allow", bundle: .module),
            action: { [store] in store.requestInputMonitoring() }
        )
    }

    // MARK: Stats

    private var statGrid: some View {
        let lighting = store.lighting
        let primary = store.primary
        let unknown = "—"

        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: Spacing.md)], spacing: Spacing.md) {
            StatCard(
                String(localized: "Keyboard", bundle: .module),
                value: primary?.productName ?? String(localized: "Not connected", bundle: .module),
                detail: primary.map { $0.endpoints.count == 1 ? String(localized: "\($0.endpoints.count) HID interface", bundle: .module) : String(localized: "\($0.endpoints.count) HID interfaces", bundle: .module) },
                symbol: "keyboard"
            )
            StatCard(
                String(localized: "Connection", bundle: .module),
                value: primary?.kind.title ?? String(localized: "None", bundle: .module),
                detail: primary.map { $0.hasConfigurationChannel ? String(localized: "Configuration available", bundle: .module) : ($0.kind == .bluetooth ? String(localized: "Keys, knob and battery", bundle: .module) : String(localized: "Keystrokes only", bundle: .module)) },
                symbol: primary?.kind.symbolName ?? "cable.connector.slash",
                tint: primary == nil ? Palette.danger : Palette.success
            )
            StatCard(
                String(localized: "Keyboard Clock", bundle: .module),
                value: store.control.lastClockSync.map { TimeFormatPreference(rawValue: timeFormat)?.string(from: $0) ?? "" } ?? String(localized: "Not synced", bundle: .module),
                detail: store.control.lastClockSync.map { Calendar.current.isDateInToday($0) ? String(localized: "Synced today", bundle: .module) : String(localized: "Synced \($0.formatted(date: .abbreviated, time: .omitted))", bundle: .module) } ?? String(localized: "Syncs when you plug in USB-C", bundle: .module),
                symbol: "clock"
            )
            StatCard(
                String(localized: "Lighting", bundle: .module),
                value: lighting.mode.title,
                detail: lighting.multicolor ? String(localized: "Multicolor", bundle: .module) : lighting.color.hexString,
                symbol: lighting.mode.symbolName,
                tint: Color(rgb: lighting.color)
            )
            StatCard(String(localized: "Brightness", bundle: .module), value: "\(lighting.brightness * 20)%", detail: String(localized: "Level \(lighting.brightness) of 5", bundle: .module), symbol: "sun.max")
            StatCard(
                String(localized: "Polling Rate", bundle: .module),
                value: primary?.kind.ratedPollingRate ?? unknown,
                detail: primary?.kind == .bluetooth ? String(localized: "Set by the Bluetooth link", bundle: .module) : String(localized: "Manufacturer rating", bundle: .module),
                symbol: "waveform.path"
            )
            StatCard(
                String(localized: "Firmware", bundle: .module),
                value: firmwareValue ?? unknown,
                detail: firmwareDetail,
                symbol: "cpu"
            )
            StatCard(
                String(localized: "Sleep Timer", bundle: .module),
                value: store.control.settings.sleepTime.title,
                detail: String(localized: "Change in Settings → Keyboard", bundle: .module),
                symbol: "moon.zzz"
            )
            StatCard(
                String(localized: "Key Response", bundle: .module),
                value: String(localized: "Level \(store.control.settings.responseLevel)", bundle: .module),
                detail: KeyboardSettings.latencyDescription(level: store.control.settings.responseLevel).components(separatedBy: " · ").first,
                symbol: "timer"
            )
        }
    }

    /// Bluetooth reports "2024.07.26 SVN0138": show the build as the value and the date as the detail.
    private var firmwareValue: String? {
        if let revision = store.bluetoothInfo?.softwareRevision {
            return revision.split(separator: " ").last.map(String.init) ?? revision
        }
        return store.primary?.hidVersion.map { "v\($0)" }
    }

    private var firmwareDetail: String {
        if let revision = store.bluetoothInfo?.softwareRevision, let date = revision.split(separator: " ").first, revision.contains(" ") {
            return String(localized: "Built \(date)", bundle: .module)
        }
        return String(localized: "Reported HID device version", bundle: .module)
    }

}

/// The large surface that hosts the keyboard.
struct KeyboardStageCard: View {
    @Binding var selection: Set<String>

    var body: some View {
        KeyboardStage(selection: $selection)
            .padding(Spacing.xxl)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: Radius.xxl, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [Palette.surfaceRaised, Palette.surfaceSunken],
                            center: .top,
                            startRadius: 0,
                            endRadius: 900
                        )
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: Radius.xxl, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1)
            }
    }
}
