import AulaDesignSystem
import AulaKit
import SwiftUI

/// Shows whether lighting edits reach the keyboard.
struct LightingSyncBanner: View {
    @Environment(KeyboardStore.self) private var store

    var body: some View {
        let control = store.control
        if let reason = control.unavailableReason {
            Callout(.info, title: String(localized: "Preview only", bundle: .module), message: reason)
        } else if case .failed(let message) = control.lightingStatus {
            Callout(
                .danger,
                title: String(localized: "Couldn't update the keyboard", bundle: .module),
                message: message,
                actionTitle: String(localized: "Retry", bundle: .module),
                action: { control.applyLighting(store.lighting) }
            )
        } else {
            HStack(spacing: Spacing.sm) {
                WriteStatusPill(status: control.lightingStatus, idle: String(localized: "Connected to keyboard", bundle: .module))
                Text("Changes apply to your keyboard over USB-C and stay when you switch to Bluetooth.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
                Spacer()
                Button("Send again") { control.applyLighting(store.lighting) }
                    .buttonStyle(.plain)
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
    }
}

/// Status of the most recent write to the keyboard.
struct WriteStatusPill: View {
    let status: KeyboardControl.WriteStatus
    var idle = "Ready"

    var body: some View {
        switch status {
        case .idle: StatusPill(Bundle.module.localizedString(forKey: idle, value: idle, table: nil), state: .connected)
        case .writing: StatusPill(String(localized: "Applying to keyboard…", bundle: .module), state: .warning)
        case .done: StatusPill(String(localized: "Keyboard confirmed", bundle: .module), state: .connected)
        case .failed: StatusPill(String(localized: "Not applied", bundle: .module), state: .disconnected)
        }
    }
}
