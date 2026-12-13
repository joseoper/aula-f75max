import AulaDesignSystem
import AulaKit
import SwiftUI

struct SettingsView: View {
    @Environment(KeyboardStore.self) private var store

    @AppStorage(PreferenceKey.appearance) private var appearance = AppearancePreference.system.rawValue
    @AppStorage(PreferenceKey.accentFollowsLighting) private var accentFollowsLighting = true
    @AppStorage(PreferenceKey.showMenuBarIcon) private var showMenuBarIcon = true
    @AppStorage(PreferenceKey.demoMode) private var demoMode = false

    var body: some View {
        @Bindable var store = store

        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Text("Settings").font(Typography.largeTitle).foregroundStyle(Palette.textPrimary)

                KeyboardSettingsGroup()

                TimeSettingsGroup()

                group(String(localized: "Appearance", bundle: .module)) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Theme").font(Typography.label).foregroundStyle(Palette.textSecondary)
                        StudioSegmentedControl(
                            AppearancePreference.allCases,
                            selection: Binding(
                                get: { AppearancePreference(rawValue: appearance) ?? .system },
                                set: { appearance = $0.rawValue }
                            )
                        ) { Text($0.title) }
                        .frame(maxWidth: 320)
                    }
                    ToggleRow(String(localized: "Accent follows keyboard lighting", bundle: .module), detail: String(localized: "Tints the app with your current RGB color", bundle: .module), isOn: $accentFollowsLighting)
                }

                group(String(localized: "Keyboard", bundle: .module)) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Legends").font(Typography.label).foregroundStyle(Palette.textSecondary)
                        StudioSegmentedControl(OSLegendMode.allCases, selection: $store.legendMode) { Text($0.title) }
                            .frame(maxWidth: 200)
                        Text("Match the keyboard's Win/Mac switch so modifiers show and map correctly.")
                            .font(Typography.caption)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }

                group(String(localized: "General", bundle: .module)) {
                    ToggleRow(String(localized: "Show menu bar icon", bundle: .module), detail: String(localized: "Quick lighting controls and status", bundle: .module), isOn: $showMenuBarIcon)
                    HStack {
                        VStack(alignment: .leading, spacing: Spacing.xxxs) {
                            Text("Input Monitoring").font(Typography.body).foregroundStyle(Palette.textPrimary)
                            Text(inputAccessDescription).font(Typography.caption).foregroundStyle(Palette.textSecondary)
                        }
                        Spacer()
                        if store.inputAccess != .granted {
                            Button(store.inputAccess == .denied ? "Open Settings" : "Allow") {
                                store.requestInputMonitoring()
                            }
                            .buttonStyle(.studioSecondary)
                            .controlSize(.small)
                        } else {
                            StatusPill(String(localized: "Allowed", bundle: .module), state: .connected)
                        }
                    }
                }

                group(String(localized: "Developer", bundle: .module)) {
                    ToggleRow(String(localized: "Demo keyboard", bundle: .module), detail: String(localized: "Simulates a wired F75 Max with typing, for working without hardware", bundle: .module), isOn: $demoMode)
                        .onChange(of: demoMode) { _, enabled in store.setDemoMode(enabled) }
                    DiagnosticsView()
                }
            }
            .padding(Spacing.xl)
            .pageContainer(.readable)
        }
        .background(Palette.canvas)
    }

    private var inputAccessDescription: String {
        switch store.inputAccess {
        case .granted: String(localized: "Live key preview and Key Tester are on.", bundle: .module)
        case .denied: String(localized: "Turned off in System Settings → Privacy & Security.", bundle: .module)
        case .notDetermined: String(localized: "Needed to mirror key presses on screen.", bundle: .module)
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        SettingsGroup(title, content: content)
    }
}

struct SettingsGroup<Content: View, Accessory: View>: View {
    private let title: String
    private let content: Content
    private let accessory: Accessory

    init(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.content = content()
        self.accessory = accessory()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                Text(title).font(Typography.eyebrow).textCase(.uppercase).foregroundStyle(Palette.textTertiary)
                Spacer()
                accessory
            }
            StudioCard(padding: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    content
                }
            }
        }
    }
}

extension SettingsGroup where Accessory == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, content: content) { EmptyView() }
    }
}

/// Key response time, sleep time and key locks. Written to the keyboard as you change them.
struct KeyboardSettingsGroup: View {
    @Environment(KeyboardStore.self) private var store

    var body: some View {
        @Bindable var control = store.control

        SettingsGroup(String(localized: "Keyboard", bundle: .module)) {
            if let reason = control.unavailableReason {
                Callout(.info, title: String(localized: "Connect USB-C to change these", bundle: .module), message: reason)
            } else if case .failed(let message) = control.settingsStatus {
                Callout(.danger, title: String(localized: "Couldn't update the keyboard", bundle: .module), message: message, actionTitle: String(localized: "Retry", bundle: .module)) {
                    control.resendSettings()
                }
            }

            Group {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Key response time").font(Typography.body).foregroundStyle(Palette.textPrimary)
                    StudioSegmentedControl(Array(KeyboardSettings.responseLevels), selection: $control.settings.responseLevel) { level in
                        Text(level == 1 ? String(localized: "1 · Fastest", bundle: .module) : level == 5 ? String(localized: "5 · Stable", bundle: .module) : "\(level)")
                    }
                    Text(KeyboardSettings.latencyDescription(level: control.settings.responseLevel) + String(localized: ". Raise it if keys double-type.", bundle: .module))
                        .font(Typography.caption)
                        .foregroundStyle(Palette.textTertiary)
                }

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Sleep after").font(Typography.body).foregroundStyle(Palette.textPrimary)
                    StudioSegmentedControl(KeyboardSettings.SleepTime.allCases, selection: $control.settings.sleepTime) { Text($0.title) }
                        .frame(maxWidth: 420)
                    Text("How long the keyboard waits before sleeping on battery.")
                        .font(Typography.caption)
                        .foregroundStyle(Palette.textTertiary)
                }

                VStack(alignment: .leading, spacing: Spacing.sm) {
                    ToggleRow(String(localized: "Disable Windows / ⌘ key", bundle: .module), detail: String(localized: "Stops accidental presses while gaming", bundle: .module), isOn: $control.settings.disableWindowsKey)
                    ToggleRow(String(localized: "Disable Alt + F4", bundle: .module), isOn: $control.settings.disableAltF4)
                    ToggleRow(String(localized: "Disable Alt + Tab", bundle: .module), isOn: $control.settings.disableAltTab)
                    ToggleRow(String(localized: "Fn switch", bundle: .module), detail: String(localized: "Swaps the top row between F1–F12 and media keys", bundle: .module), isOn: $control.settings.fnSwitch)
                }
            }
            .disabled(!control.isAvailable)
            .opacity(control.isAvailable ? 1 : 0.5)
        } accessory: {
            if control.isAvailable {
                WriteStatusPill(status: control.settingsStatus, idle: String(localized: "Changes apply instantly", bundle: .module))
            }
        }
    }
}

/// Keyboard clock sync and the app's time format.
struct TimeSettingsGroup: View {
    @Environment(KeyboardStore.self) private var store
    @AppStorage(PreferenceKey.timeFormat) private var timeFormat = TimeFormatPreference.system.rawValue

    var body: some View {
        @Bindable var control = store.control
        let format = TimeFormatPreference(rawValue: timeFormat) ?? .system

        SettingsGroup(String(localized: "Time", bundle: .module)) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: Spacing.xxxs) {
                    Text("Keyboard clock").font(Typography.body).foregroundStyle(Palette.textPrimary)
                    Text(lastSyncDescription(format: format))
                        .font(Typography.caption)
                        .foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                Button {
                    Task { await control.syncClock() }
                } label: {
                    if control.clockStatus == .writing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label("Sync Now", systemImage: "clock.arrow.2.circlepath")
                    }
                }
                .buttonStyle(.studioSecondary)
                .disabled(!control.supportsClockSync || control.clockStatus == .writing)
            }
            if case .failed(let message) = control.clockStatus {
                Callout(.danger, title: String(localized: "Clock sync failed", bundle: .module), message: message)
            }

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Keyboard clock format").font(Typography.body).foregroundStyle(Palette.textPrimary)
                StudioSegmentedControl([false, true], selection: $control.keyboardTwelveHour) { Text($0 ? "12-hour" : "24-hour") }
                    .frame(maxWidth: 240)
                    .disabled(!control.isAvailable)
                Text(control.keyboardTwelveHour
                     ? "Shows 10:14 instead of 22:14. The firmware has no AM/PM and counts past 12, so AULA Studio fixes it on every hour while the cable is connected. On Bluetooth or unplugged, it can show 13:00 until the next sync."
                     : "The keyboard's built-in clock style.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ToggleRow(String(localized: "Sync automatically", bundle: .module), detail: String(localized: "Syncs when you plug in the cable, after your Mac wakes, when the time zone changes, and on every hour while connected", bundle: .module), isOn: $control.autoSyncClock)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Time format in the app").font(Typography.body).foregroundStyle(Palette.textPrimary)
                StudioSegmentedControl(TimeFormatPreference.allCases, selection: Binding(
                    get: { format },
                    set: { timeFormat = $0.rawValue }
                )) { Text($0.title) }
                .frame(maxWidth: 360)
                Text("How times appear inside AULA Studio.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
    }

    private func lastSyncDescription(format: TimeFormatPreference) -> String {
        if let reason = store.control.unavailableReason, store.control.lastClockSync == nil {
            return reason
        }
        guard let last = store.control.lastClockSync else { return String(localized: "Not synced yet", bundle: .module) }
        let day = Calendar.current.isDateInToday(last) ? String(localized: "today", bundle: .module) : last.formatted(date: .abbreviated, time: .omitted)
        return String(localized: "Last synced \(day) at \(format.string(from: last))", bundle: .module)
    }
}

/// Every HID interface found for the keyboard. It's the first thing to check
/// when a feature is unavailable.
struct DiagnosticsView: View {
    @Environment(KeyboardStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("HID interfaces").font(Typography.body).foregroundStyle(Palette.textPrimary)
            if store.keyboards.isEmpty {
                Text("No AULA interfaces found.").font(Typography.caption).foregroundStyle(Palette.textTertiary)
            }
            ForEach(store.keyboards) { keyboard in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack {
                        Label(keyboard.kind.title, systemImage: keyboard.kind.symbolName).font(Typography.label)
                        Spacer()
                        Text(capabilitySummary(keyboard)).font(Typography.caption).foregroundStyle(Palette.textSecondary)
                    }
                    ForEach(keyboard.endpoints) { endpoint in
                        HStack(spacing: Spacing.sm) {
                            Text(String(format: "%04X:%04X", endpoint.vendorID, endpoint.productID))
                            Text(String(format: String(localized: "page 0x%04X/0x%02X", bundle: .module), endpoint.usagePage, endpoint.usage))
                            Text(String(localized: "in \(endpoint.maxInputReportSize) · out \(endpoint.maxOutputReportSize) · feat \(endpoint.maxFeatureReportSize)", bundle: .module))
                            Spacer()
                            Text(endpoint.role.title)
                                .foregroundStyle(endpoint.role.isConfigurationChannel ? Palette.success : Palette.textSecondary)
                        }
                        .font(Typography.mono)
                        .foregroundStyle(Palette.textSecondary)
                        .textSelection(.enabled)
                    }
                }
                .padding(Spacing.sm)
                .background(Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
        }
    }

    private func capabilitySummary(_ keyboard: ConnectedKeyboard) -> String {
        DeviceCapabilities.all.filter { keyboard.capabilities.contains($0.0) }.map(\.1).joined(separator: " · ")
    }
}
