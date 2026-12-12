import CoreGraphics
import Foundation

/// Injected system metrics for `SystemWidgetRenderer`.
///
/// Values are supplied by the caller (a sampler lives outside the renderer), so the
/// renderer stays pure and unit-testable. Percents are clamped to `0...100` at render
/// time; the stored values are left untouched.
public struct SystemMetrics: Hashable, Sendable {
    public var cpuPercent: Double
    public var memoryUsedPercent: Double
    public var batteryPercent: Double
    public var temperatureCelsius: Double?

    public init(
        cpuPercent: Double,
        memoryUsedPercent: Double,
        batteryPercent: Double,
        temperatureCelsius: Double? = nil
    ) {
        self.cpuPercent = cpuPercent
        self.memoryUsedPercent = memoryUsedPercent
        self.batteryPercent = batteryPercent
        self.temperatureCelsius = temperatureCelsius
    }

    /// Alternate spelling for callers that sample free memory instead of used memory.
    public init(
        cpuPercent: Double,
        memoryFreePercent: Double,
        batteryPercent: Double,
        temperatureCelsius: Double? = nil
    ) {
        self.init(
            cpuPercent: cpuPercent,
            memoryUsedPercent: 100 - memoryFreePercent,
            batteryPercent: batteryPercent,
            temperatureCelsius: temperatureCelsius
        )
    }

    /// Fraction of used memory left free, clamped to `0...100`.
    public var memoryFreePercent: Double {
        100 - clampedMemoryUsedPercent
    }

    public var clampedCpuPercent: Double { Self.clampPercent(cpuPercent) }
    public var clampedMemoryUsedPercent: Double { Self.clampPercent(memoryUsedPercent) }
    public var clampedBatteryPercent: Double { Self.clampPercent(batteryPercent) }

    /// Temperature scaled onto the same `0...100` bar range as the percents, if present.
    public var clampedTemperaturePercent: Double? {
        temperatureCelsius.map(Self.clampPercent)
    }

    static func clampPercent(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 100)
    }
}

/// Draws a 128×128 system-metrics frame (CPU / memory / battery / temperature bars)
/// with CoreGraphics only. Pure and deterministic for a given input: no clock, no
/// font, no host sampling.
public enum SystemWidgetRenderer {
    public static let delayMilliseconds = 100

    public static func frame(
        metrics: SystemMetrics,
        accent: LEDColor = LEDColor(rgb: 0x6E7BFF),
        foreground: LEDColor = .white,
        background: LEDColor = .black
    ) -> DisplayEncoder.Frame {
        let width = DisplayEncoder.width
        let height = DisplayEncoder.height
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = render(into: context, metrics: metrics, accent: accent, foreground: foreground, background: background) else {
            preconditionFailure("SystemWidgetRenderer could not create a \(width)×\(height) context")
        }
        return DisplayEncoder.Frame(image: image, delayMilliseconds: delayMilliseconds)
    }

    // MARK: - Drawing

    private static func render(
        into context: CGContext,
        metrics: SystemMetrics,
        accent: LEDColor,
        foreground: LEDColor,
        background: LEDColor
    ) -> CGImage? {
        let trackColor = foreground.scaled(by: 0.25)
        context.setFillColor(cgColor(background))
        context.fill(CGRect(x: 0, y: 0, width: DisplayEncoder.width, height: DisplayEncoder.height))

        var rows: [(label: String, percent: Double)] = [
            ("CPU", metrics.clampedCpuPercent),
            ("MEM", metrics.clampedMemoryUsedPercent),
            ("BAT", metrics.clampedBatteryPercent),
        ]
        if let temperature = metrics.clampedTemperaturePercent {
            rows.append(("TMP", temperature))
        }

        // Rows are laid out top-to-bottom; CoreGraphics' origin is bottom-left.
        let rowHeight: CGFloat = 24
        let topMargin: CGFloat = 18
        for (index, row) in rows.enumerated() {
            let rowTop = CGFloat(DisplayEncoder.height) - topMargin - CGFloat(index) * rowHeight
            let barY = rowTop - 9
            drawText(row.label, in: context, x: 8, y: barY, scale: 2, color: cgColor(foreground))
            let barRect = CGRect(x: 36, y: barY, width: 60, height: 8)
            context.setFillColor(cgColor(trackColor))
            context.fill(barRect)
            let fillWidth = barRect.width * CGFloat(row.percent / 100)
            if fillWidth > 0 {
                context.setFillColor(cgColor(accent))
                context.fill(CGRect(x: barRect.minX, y: barRect.minY, width: fillWidth, height: barRect.height))
            }
            drawText(percentText(row.percent), in: context, x: 100, y: barY, scale: 2, color: cgColor(foreground))
        }
        return context.makeImage()
    }

    private static func percentText(_ percent: Double) -> String {
        "\(Int(percent.rounded()))%"
    }

    private static func cgColor(_ color: LEDColor) -> CGColor {
        let c = color.components
        return CGColor(srgbRed: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: 1)
    }

    // MARK: - 3×5 block text

    /// Draws text as scaled 3×5 blocks. Unknown characters render as spaces.
    private static func drawText(
        _ text: String,
        in context: CGContext,
        x: CGFloat,
        y: CGFloat,
        scale: CGFloat,
        color: CGColor
    ) {
        context.setFillColor(color)
        var cursorX = x
        for character in text {
            if let glyph = Self.glyphs[character] {
                for (row, line) in glyph.enumerated() {
                    // Glyph rows are stored top-first; flip so text sits on `y`.
                    let cellY = y + CGFloat(glyph.count - 1 - row) * scale
                    for (column, lit) in line.enumerated() where lit == "1" {
                        context.fill(CGRect(x: cursorX + CGFloat(column) * scale, y: cellY, width: scale, height: scale))
                    }
                }
            }
            cursorX += 4 * scale
        }
    }

    private static let glyphs: [Character: [String]] = [
        "0": ["111", "101", "101", "101", "111"],
        "1": ["010", "110", "010", "010", "111"],
        "2": ["111", "001", "111", "100", "111"],
        "3": ["111", "001", "111", "001", "111"],
        "4": ["101", "101", "111", "001", "001"],
        "5": ["111", "100", "111", "001", "111"],
        "6": ["111", "100", "111", "101", "111"],
        "7": ["111", "001", "001", "010", "010"],
        "8": ["111", "101", "111", "101", "111"],
        "9": ["111", "101", "111", "001", "111"],
        "%": ["101", "001", "010", "100", "101"],
        "A": ["010", "101", "111", "101", "101"],
        "B": ["110", "101", "110", "101", "110"],
        "C": ["011", "100", "100", "100", "011"],
        "E": ["111", "100", "110", "100", "111"],
        "M": ["101", "111", "111", "101", "101"],
        "P": ["110", "101", "110", "100", "100"],
        "T": ["111", "010", "010", "010", "010"],
        "U": ["101", "101", "101", "101", "111"],
    ]
}
