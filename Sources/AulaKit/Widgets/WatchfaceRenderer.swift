import CoreGraphics
import Foundation

/// Draws 128×128 watchface frames (analog hands / digital HH:MM blocks) with
/// CoreGraphics only. Pure and deterministic for a given date: the caller injects
/// the `Date` and `Calendar`, the renderer never reads the clock itself.
public enum WatchfaceRenderer {
    public static let delayMilliseconds = 100

    public enum Style: CaseIterable, Sendable {
        case analog
        case digital
    }

    public static func frame(
        date: Date,
        style: Style,
        calendar: Calendar = .current,
        accent: LEDColor = LEDColor(rgb: 0x6E7BFF),
        foreground: LEDColor = .white,
        background: LEDColor = .black
    ) -> DisplayEncoder.Frame {
        switch style {
        case .analog:
            return analogFrame(date: date, calendar: calendar, accent: accent, foreground: foreground, background: background)
        case .digital:
            return digitalFrame(date: date, calendar: calendar, accent: accent, foreground: foreground, background: background)
        }
    }

    /// Analog face: tick marks plus hour, minute, and second hands.
    public static func analogFrame(
        date: Date,
        calendar: Calendar = .current,
        accent: LEDColor = LEDColor(rgb: 0x6E7BFF),
        foreground: LEDColor = .white,
        background: LEDColor = .black
    ) -> DisplayEncoder.Frame {
        makeFrame { context in
            context.setFillColor(cgColor(background))
            context.fill(CGRect(x: 0, y: 0, width: DisplayEncoder.width, height: DisplayEncoder.height))

            let center = CGPoint(x: 64, y: 64)
            let radius: CGFloat = 58

            context.setStrokeColor(cgColor(foreground))
            context.setLineWidth(2)
            context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))

            context.setLineWidth(2)
            for tick in 0..<12 {
                let angle = CGFloat(tick) * .pi / 6
                let inner = radius - (tick % 3 == 0 ? 10 : 6)
                let start = point(center: center, angle: angle, length: inner)
                let end = point(center: center, angle: angle, length: radius - 2)
                strokeLine(in: context, from: start, to: end)
            }

            let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
            let hour = Double(parts.hour ?? 0)
            let minute = Double(parts.minute ?? 0)
            let second = Double(parts.second ?? 0)
            let hourAngle = (hour.truncatingRemainder(dividingBy: 12) + minute / 60) / 12 * 2 * .pi
            let minuteAngle = (minute + second / 60) / 60 * 2 * .pi
            let secondAngle = second / 60 * 2 * .pi

            context.setStrokeColor(cgColor(foreground))
            context.setLineWidth(5)
            strokeLine(in: context, from: center, to: point(center: center, angle: CGFloat(hourAngle), length: 30))
            context.setLineWidth(3)
            strokeLine(in: context, from: center, to: point(center: center, angle: CGFloat(minuteAngle), length: 44))
            context.setStrokeColor(cgColor(accent))
            context.setLineWidth(1.5)
            strokeLine(in: context, from: center, to: point(center: center, angle: CGFloat(secondAngle), length: 50))

            context.setFillColor(cgColor(accent))
            context.fillEllipse(in: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6))
        }
    }

    /// Digital face: large HH:MM blocks (24-hour, taken from the injected calendar).
    public static func digitalFrame(
        date: Date,
        calendar: Calendar = .current,
        accent: LEDColor = LEDColor(rgb: 0x6E7BFF),
        foreground: LEDColor = .white,
        background: LEDColor = .black
    ) -> DisplayEncoder.Frame {
        makeFrame { context in
            context.setFillColor(cgColor(background))
            context.fill(CGRect(x: 0, y: 0, width: DisplayEncoder.width, height: DisplayEncoder.height))
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            // Five 3-wide glyphs at scale 6 with 4-wide advance: 5 * 4 * 6 - 6 = 114 wide.
            drawText(String(format: "%02d", parts.hour ?? 0), in: context, x: 7, y: 49, scale: 6, color: cgColor(foreground))
            drawText(":", in: context, x: 55, y: 49, scale: 6, color: cgColor(accent))
            drawText(String(format: "%02d", parts.minute ?? 0), in: context, x: 79, y: 49, scale: 6, color: cgColor(foreground))
        }
    }

    // MARK: - Helpers

    private static func makeFrame(_ draw: (CGContext) -> Void) -> DisplayEncoder.Frame {
        let width = DisplayEncoder.width
        let height = DisplayEncoder.height
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { preconditionFailure("WatchfaceRenderer could not create a \(width)×\(height) context") }
        draw(context)
        guard let image = context.makeImage() else { preconditionFailure("WatchfaceRenderer could not rasterize its frame") }
        return DisplayEncoder.Frame(image: image, delayMilliseconds: delayMilliseconds)
    }

    /// Point clockwise from 12 o'clock by `angle` radians.
    private static func point(center: CGPoint, angle: CGFloat, length: CGFloat) -> CGPoint {
        CGPoint(x: center.x + sin(angle) * length, y: center.y + cos(angle) * length)
    }

    private static func strokeLine(in context: CGContext, from start: CGPoint, to end: CGPoint) {
        context.move(to: start)
        context.addLine(to: end)
        context.strokePath()
    }

    private static func cgColor(_ color: LEDColor) -> CGColor {
        let c = color.components
        return CGColor(srgbRed: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: 1)
    }

    private static func drawText(_ text: String, in context: CGContext, x: CGFloat, y: CGFloat, scale: CGFloat, color: CGColor) {
        context.setFillColor(color)
        var cursorX = x
        for character in text {
            if let glyph = Self.glyphs[character] {
                for (row, line) in glyph.enumerated() {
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
        ":": ["000", "010", "000", "010", "000"],
    ]
}
