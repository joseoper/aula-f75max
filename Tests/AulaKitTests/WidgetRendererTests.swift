import CoreGraphics
import Foundation
import Testing
@testable import AulaKit

@Suite("SystemWidgetRenderer")
struct SystemWidgetRendererTests {
    private var metrics: SystemMetrics {
        SystemMetrics(cpuPercent: 42, memoryUsedPercent: 63, batteryPercent: 81, temperatureCelsius: 57)
    }

    @Test func frameIs128SquareWith100msDelay() {
        let frame = SystemWidgetRenderer.frame(metrics: metrics)
        #expect(frame.image.width == 128)
        #expect(frame.image.height == 128)
        #expect(frame.delayMilliseconds == 100)
    }

    @Test func frameIsNotBlank() {
        #expect(Self.hasNonBlackPixel(SystemWidgetRenderer.frame(metrics: metrics)))
    }

    @Test func renderingIsDeterministic() {
        let first = SystemWidgetRenderer.frame(metrics: metrics)
        let second = SystemWidgetRenderer.frame(metrics: metrics)
        #expect(Self.pixelBytes(first.image) == Self.pixelBytes(second.image))
    }

    @Test func differentMetricsRenderDifferently() {
        let other = SystemMetrics(cpuPercent: 5, memoryUsedPercent: 10, batteryPercent: 15, temperatureCelsius: 57)
        #expect(Self.pixelBytes(SystemWidgetRenderer.frame(metrics: metrics).image)
            != Self.pixelBytes(SystemWidgetRenderer.frame(metrics: other).image))
    }

    @Test func percentsAreClamped() {
        #expect(SystemMetrics(cpuPercent: -25, memoryUsedPercent: 250, batteryPercent: 101)
            .clampedCpuPercent == 0)
        #expect(SystemMetrics(cpuPercent: -25, memoryUsedPercent: 250, batteryPercent: 101)
            .clampedMemoryUsedPercent == 100)
        #expect(SystemMetrics(cpuPercent: -25, memoryUsedPercent: 250, batteryPercent: 101)
            .clampedBatteryPercent == 100)
        let clamped = SystemWidgetRenderer.frame(
            metrics: SystemMetrics(cpuPercent: -25, memoryUsedPercent: 250, batteryPercent: 101, temperatureCelsius: 57))
        let bounds = SystemWidgetRenderer.frame(
            metrics: SystemMetrics(cpuPercent: 0, memoryUsedPercent: 100, batteryPercent: 100, temperatureCelsius: 57))
        #expect(Self.pixelBytes(clamped.image) == Self.pixelBytes(bounds.image))
    }

    @Test func nilTemperatureSkipsTemperatureRow() {
        let withoutTemp = SystemWidgetRenderer.frame(
            metrics: SystemMetrics(cpuPercent: 42, memoryUsedPercent: 63, batteryPercent: 81, temperatureCelsius: nil))
        let withoutTempAgain = SystemWidgetRenderer.frame(
            metrics: SystemMetrics(cpuPercent: 42, memoryUsedPercent: 63, batteryPercent: 81))
        #expect(withoutTemp.image.width == 128)
        #expect(withoutTemp.delayMilliseconds == 100)
        #expect(Self.hasNonBlackPixel(withoutTemp))
        #expect(Self.pixelBytes(withoutTemp.image) == Self.pixelBytes(withoutTempAgain.image))
        #expect(Self.pixelBytes(withoutTemp.image) != Self.pixelBytes(SystemWidgetRenderer.frame(metrics: metrics).image))
    }

    @Test func memoryFreePercentIsComplementOfClampedUsed() {
        #expect(SystemMetrics(cpuPercent: 0, memoryUsedPercent: 25, batteryPercent: 0).memoryFreePercent == 75)
        #expect(SystemMetrics(cpuPercent: 0, memoryFreePercent: 30, batteryPercent: 0).memoryUsedPercent == 70)
    }

    static func pixelBytes(_ image: CGImage) -> [UInt8] {
        guard let provider = image.dataProvider, let data = provider.data else { return [] }
        return [UInt8](data as Data)
    }

    static func hasNonBlackPixel(_ frame: DisplayEncoder.Frame) -> Bool {
        let bytes = pixelBytes(frame.image)
        // Premultiplied RGBA: a non-black pixel has a lit color channel. Alpha is
        // 255 everywhere on the filled canvas, so ignore every fourth byte.
        return bytes.enumerated().contains { index, byte in
            index % 4 != 3 && byte > 0
        }
    }
}

@Suite("WatchfaceRenderer")
struct WatchfaceRendererTests {
    private func date(hour: Int, minute: Int, second: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: hour, minute: minute, second: second))!
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    @Test func analogFrameIs128SquareWith100msDelay() {
        let frame = WatchfaceRenderer.analogFrame(date: date(hour: 10, minute: 9, second: 30), calendar: calendar)
        #expect(frame.image.width == 128)
        #expect(frame.image.height == 128)
        #expect(frame.delayMilliseconds == 100)
    }

    @Test func digitalFrameIs128SquareWith100msDelay() {
        let frame = WatchfaceRenderer.digitalFrame(date: date(hour: 10, minute: 9), calendar: calendar)
        #expect(frame.image.width == 128)
        #expect(frame.image.height == 128)
        #expect(frame.delayMilliseconds == 100)
    }

    @Test func watchfacesAreNotBlank() {
        #expect(SystemWidgetRendererTests.hasNonBlackPixel(
            WatchfaceRenderer.analogFrame(date: date(hour: 10, minute: 9, second: 30), calendar: calendar)))
        #expect(SystemWidgetRendererTests.hasNonBlackPixel(
            WatchfaceRenderer.digitalFrame(date: date(hour: 10, minute: 9), calendar: calendar)))
    }

    @Test func analogRenderingIsDeterministic() {
        let at = date(hour: 6, minute: 30, second: 15)
        #expect(SystemWidgetRendererTests.pixelBytes(WatchfaceRenderer.analogFrame(date: at, calendar: calendar).image)
            == SystemWidgetRendererTests.pixelBytes(WatchfaceRenderer.analogFrame(date: at, calendar: calendar).image))
    }

    @Test func digitalRenderingIsDeterministic() {
        let at = date(hour: 6, minute: 30)
        #expect(SystemWidgetRendererTests.pixelBytes(WatchfaceRenderer.digitalFrame(date: at, calendar: calendar).image)
            == SystemWidgetRendererTests.pixelBytes(WatchfaceRenderer.digitalFrame(date: at, calendar: calendar).image))
    }

    @Test func analogHandsDependOnTime() {
        let morning = WatchfaceRenderer.analogFrame(date: date(hour: 6, minute: 0), calendar: calendar)
        let evening = WatchfaceRenderer.analogFrame(date: date(hour: 18, minute: 0), calendar: calendar)
        let quarter = WatchfaceRenderer.analogFrame(date: date(hour: 6, minute: 15), calendar: calendar)
        #expect(SystemWidgetRendererTests.pixelBytes(morning.image) != SystemWidgetRendererTests.pixelBytes(quarter.image))
        // 06:00 and 18:00 share an analog dial position, so only differ from other times.
        _ = evening
    }

    @Test func digitalBlocksDependOnTime() {
        let first = WatchfaceRenderer.digitalFrame(date: date(hour: 9, minute: 5), calendar: calendar)
        let second = WatchfaceRenderer.digitalFrame(date: date(hour: 10, minute: 5), calendar: calendar)
        #expect(SystemWidgetRendererTests.pixelBytes(first.image) != SystemWidgetRendererTests.pixelBytes(second.image))
    }

    @Test func styleDispatchMatchesDirectFrames() {
        let at = date(hour: 23, minute: 59, second: 58)
        let analog = WatchfaceRenderer.frame(date: at, style: .analog, calendar: calendar)
        let directAnalog = WatchfaceRenderer.analogFrame(date: at, calendar: calendar)
        let digital = WatchfaceRenderer.frame(date: at, style: .digital, calendar: calendar)
        let directDigital = WatchfaceRenderer.digitalFrame(date: at, calendar: calendar)
        #expect(SystemWidgetRendererTests.pixelBytes(analog.image) == SystemWidgetRendererTests.pixelBytes(directAnalog.image))
        #expect(SystemWidgetRendererTests.pixelBytes(digital.image) == SystemWidgetRendererTests.pixelBytes(directDigital.image))
        #expect(SystemWidgetRendererTests.pixelBytes(analog.image) != SystemWidgetRendererTests.pixelBytes(digital.image))
    }
}
