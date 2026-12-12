import AulaDesignSystem
import AulaKit
import SwiftUI

/// EP4 previews: system-metrics widget and analog/digital watchfaces.
///
/// Previews are static snapshots (CPU/memory sampled on refresh, watchfaces
/// drawn for the snapshot date). Sending regenerates a fresh frame and hands
/// it to the caller, which uploads through the same path as GIFs
/// (`KeyboardControl.uploadScreen`, i.e. `DisplayEncoder.stream(for:)`) — so
/// progress, gating and toasts all come from `DisplayView` unchanged.
struct WidgetsPanel: View {
    /// Keyboard battery percent from `KeyboardStore.displayedBatteryLevel`
    /// (`nil` on USB-C, where the store has no live level).
    let batteryPercent: Double?
    let isDemo: Bool
    /// Mirrors `KeyboardControl.isAvailable` / `isUploading`; the reason is
    /// shown under the cards when uploading is impossible.
    let isAvailable: Bool
    let isUploading: Bool
    let unavailableReason: String?
    let accent: LEDColor
    /// Uploads frames to the keyboard. Error handling (toast + upload status
    /// callout) lives in the caller, exactly as for GIF uploads.
    let onSend: ([DisplayEncoder.Frame], String) async -> Void

    @State private var metrics: SystemMetrics?
    @State private var snapshotDate = Date()
    @State private var widgetFrame: DisplayEncoder.Frame?
    @State private var analogFrame: DisplayEncoder.Frame?
    @State private var digitalFrame: DisplayEncoder.Frame?

    init(
        batteryPercent: Double? = nil,
        isDemo: Bool = false,
        isAvailable: Bool,
        isUploading: Bool,
        unavailableReason: String? = nil,
        accent: LEDColor = LEDColor(rgb: 0x6E7BFF),
        onSend: @escaping ([DisplayEncoder.Frame], String) async -> Void
    ) {
        self.batteryPercent = batteryPercent
        self.isDemo = isDemo
        self.isAvailable = isAvailable
        self.isUploading = isUploading
        self.unavailableReason = unavailableReason
        self.accent = accent
        self.onSend = onSend
    }

    private static let autoRefreshInterval: Duration = .seconds(30)

    var body: some View {
        StudioCard(padding: Spacing.lg) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SectionHeader(String(localized: "System Widget & Watchfaces", bundle: .module), subtitle: String(localized: "Single 128 × 128 frames drawn from live system metrics and the current time", bundle: .module)) {
                    Button("Refresh") { refresh() }
                        .buttonStyle(.studioSecondary)
                        .controlSize(.small)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: Spacing.md)], spacing: Spacing.md) {
                    if let widgetFrame, let metrics {
                        previewCard(
                            title: String(localized: "System widget", bundle: .module),
                            detail: metricsDetail(metrics),
                            frame: widgetFrame,
                            sendLabel: String(localized: "System widget", bundle: .module),
                            freshFrame: { SystemWidgetRenderer.frame(metrics: sampleMetrics(), accent: accent) }
                        )
                    }
                    if let analogFrame {
                        previewCard(
                            title: String(localized: "Analog watch", bundle: .module),
                            detail: timeDetail(snapshotDate),
                            frame: analogFrame,
                            sendLabel: String(localized: "Analog watch", bundle: .module),
                            freshFrame: { WatchfaceRenderer.analogFrame(date: Date(), accent: accent) }
                        )
                    }
                    if let digitalFrame {
                        previewCard(
                            title: String(localized: "Digital watch", bundle: .module),
                            detail: timeDetail(snapshotDate),
                            frame: digitalFrame,
                            sendLabel: String(localized: "Digital watch", bundle: .module),
                            freshFrame: { WatchfaceRenderer.digitalFrame(date: Date(), accent: accent) }
                        )
                    }
                }

                if isDemo {
                    Text("Demo values — no keyboard is connected.")
                        .font(Typography.caption)
                        .foregroundStyle(Palette.textTertiary)
                } else if !isAvailable, let unavailableReason {
                    Text(unavailableReason)
                        .font(Typography.caption)
                        .foregroundStyle(Palette.textTertiary)
                }
            }
        }
        .task {
            refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.autoRefreshInterval)
                guard !Task.isCancelled else { break }
                refresh()
            }
        }
        .onChange(of: batteryPercent) { refresh() }
    }

    // MARK: - Cards

    private func previewCard(
        title: String,
        detail: String,
        frame: DisplayEncoder.Frame,
        sendLabel: String,
        freshFrame: @escaping () -> DisplayEncoder.Frame
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ZStack {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(Color.black)
                Image(decorative: frame.image, scale: 1)
                    .resizable()
                    .interpolation(.none)
                    .frame(width: 128, height: 128)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 144)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .accessibilityLabel(String(localized: "\(title) preview", bundle: .module))

            Text(title)
                .font(Typography.label)
                .foregroundStyle(Palette.textPrimary)
            Text(detail)
                .font(Typography.caption)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)

            Button {
                Task { await onSend([freshFrame()], sendLabel) }
            } label: {
                Label("Send to Keyboard", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
            }
            .buttonStyle(.studioPrimary)
            .disabled(!isAvailable || isUploading)
            .accessibilityLabel(String(localized: "Send \(title) to keyboard", bundle: .module))
        }
        .padding(Spacing.sm)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Palette.stroke, lineWidth: 1)
        }
    }

    // MARK: - Sampling / rendering

    private func sampleMetrics() -> SystemMetrics {
        SystemMetricsSampler.current(keyboardBatteryPercent: batteryPercent, isDemo: isDemo)
    }

    private func refresh() {
        let sampled = sampleMetrics()
        let now = Date()
        metrics = sampled
        snapshotDate = now
        widgetFrame = SystemWidgetRenderer.frame(metrics: sampled, accent: accent)
        analogFrame = WatchfaceRenderer.analogFrame(date: now, accent: accent)
        digitalFrame = WatchfaceRenderer.digitalFrame(date: now, accent: accent)
    }

    private func metricsDetail(_ metrics: SystemMetrics) -> String {
        var parts = [
            "CPU \(Int(metrics.clampedCpuPercent.rounded()))%",
            "MEM \(Int(metrics.clampedMemoryUsedPercent.rounded()))%",
            "BAT \(Int(metrics.clampedBatteryPercent.rounded()))%",
        ]
        if let temperature = metrics.clampedTemperaturePercent {
            parts.append("TMP \(Int(temperature.rounded()))°")
        }
        return parts.joined(separator: " · ")
    }

    private func timeDetail(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
