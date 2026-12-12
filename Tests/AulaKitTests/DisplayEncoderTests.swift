import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import AulaKit

@Suite("Display delay normalization and playback speed (EP1-4, BUG-2)")
struct DisplayDelayTests {
    @Test func normalizationClampsToHardwareRange() {
        // Below the 30 ms hardware minimum (including 0) → 30 ms.
        #expect(DisplayEncoder.normalizedDelayMilliseconds(0) == 30)
        #expect(DisplayEncoder.normalizedDelayMilliseconds(10) == 30)
        #expect(DisplayEncoder.normalizedDelayMilliseconds(29) == 30)
        #expect(DisplayEncoder.normalizedDelayMilliseconds(-5) == 30)
        // Inside the range → unchanged.
        #expect(DisplayEncoder.normalizedDelayMilliseconds(30) == 30)
        #expect(DisplayEncoder.normalizedDelayMilliseconds(100) == 100)
        #expect(DisplayEncoder.normalizedDelayMilliseconds(500) == 500)
        // Above the hardware maximum → 500 ms.
        #expect(DisplayEncoder.normalizedDelayMilliseconds(501) == 500)
        #expect(DisplayEncoder.normalizedDelayMilliseconds(900) == 500)
    }

    @Test func playbackSpeedFactors() {
        #expect(DisplayEncoder.PlaybackSpeed.allCases.map(\.factor) == [0.5, 1.0, 1.5, 2.0])
        #expect(DisplayEncoder.PlaybackSpeed.allCases.map(\.title) == ["0.5x", "1.0x", "1.5x", "2.0x"])
    }

    @Test func scaledDelaysDivideThenNormalize() {
        #expect(DisplayEncoder.PlaybackSpeed.halfSpeed.scaledDelayMilliseconds(100) == 200)
        #expect(DisplayEncoder.PlaybackSpeed.normalSpeed.scaledDelayMilliseconds(100) == 100)
        #expect(DisplayEncoder.PlaybackSpeed.fastSpeed.scaledDelayMilliseconds(150) == 100)
        #expect(DisplayEncoder.PlaybackSpeed.doubleSpeed.scaledDelayMilliseconds(100) == 50)
        // Rounding before normalization: 101 / 1.5 = 67.33… → 67.
        #expect(DisplayEncoder.PlaybackSpeed.fastSpeed.scaledDelayMilliseconds(101) == 67)
        // Scaled results are still clamped to 30...500.
        #expect(DisplayEncoder.PlaybackSpeed.doubleSpeed.scaledDelayMilliseconds(10) == 30)  // 5 → 30
        #expect(DisplayEncoder.PlaybackSpeed.halfSpeed.scaledDelayMilliseconds(900) == 500)  // 1800 → 500
        #expect(DisplayEncoder.PlaybackSpeed.normalSpeed.scaledDelayMilliseconds(0) == 30)
    }

    @Test func delayByteStillClamps() {
        #expect(DisplayEncoder.delayByte(milliseconds: 100) == 50)
        #expect(DisplayEncoder.delayByte(milliseconds: 10) == 15)
        #expect(DisplayEncoder.delayByte(milliseconds: 900) == 250)
        #expect(DisplayEncoder.delayByte(milliseconds: DisplayEncoder.normalizedDelayMilliseconds(900)) == 250)
    }
}

@Suite("Display frame sampling above 255 frames (EP1-1)")
struct DisplaySamplingTests {
    @Test(arguments: [1, 2, 17, 255, 256, 300, 1000])
    func sampledIndicesAreMonotonicIncludingEndpoints(totalCount: Int) {
        let indices = DisplayEncoder.sampledFrameIndices(totalCount: totalCount)
        #expect(indices.count == min(totalCount, DisplayEncoder.maxFrames))
        #expect(indices.first == 0)
        #expect(indices.last == totalCount - 1)
        #expect(zip(indices, indices.dropFirst()).allSatisfy { $0 < $1 })
    }

    /// Builds an in-memory GIF of `frameCount` solid-gray frames, gray level
    /// ramping 0 → 255 across the animation, each with `delaySeconds` delay.
    /// Same construction pattern as WiredProtocolTests.
    private func makeGIF(frameCount: Int, delaySeconds: Double) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let gifData = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(
            gifData, "com.compuserve.gif" as CFString, frameCount, nil
        ))
        let frameProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delaySeconds
            ]
        ]
        for index in 0..<frameCount {
            let gray = frameCount > 1 ? CGFloat(index) / CGFloat(frameCount - 1) : 0
            context.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), frameProperties as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(destination))
        return gifData as Data
    }

    /// Center pixel (gray level) of an encoder-fitted frame.
    private func centerGray(_ image: CGImage) throws -> UInt8 {
        var pixels = [UInt8](repeating: 0, count: 128 * 128 * 4)
        let context = try #require(pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 128 * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        })
        context.draw(image, in: CGRect(x: 0, y: 0, width: 128, height: 128))
        return pixels[(64 * 128 + 64) * 4]
    }

    @Test func over255FramesEmitsExactly255IncludingFirstAndLast() throws {
        let gif = try makeGIF(frameCount: 300, delaySeconds: 0.05)
        let frames = try DisplayEncoder.frames(from: gif, fit: .fit)
        #expect(frames.count == DisplayEncoder.maxFrames)
        // First emitted frame is source frame 0 (black), last is source frame 299 (white).
        #expect(try centerGray(frames[0].image) < 16)
        #expect(try centerGray(frames[frames.count - 1].image) > 240)
    }

    @Test func accumulatedDelaysPreserveTotalDuration() throws {
        // 300 frames × 50 ms = 15 000 ms must survive sampling into 255
        // frames (per-frame values are 50 or 100 ms). Tolerance covers
        // per-source-frame rounding only.
        let gif = try makeGIF(frameCount: 300, delaySeconds: 0.05)
        let frames = try DisplayEncoder.frames(from: gif, fit: .fit)
        let total = frames.reduce(0) { $0 + $1.delayMilliseconds }
        #expect(abs(total - 15_000) <= 255)
        #expect(frames.allSatisfy { DisplayEncoder.delayRange.contains($0.delayMilliseconds) })
    }

    @Test func accumulatedDelaysSaturateAtHardwareMaximum() throws {
        // 300 frames × 400 ms: sampled gaps of 2 frames accumulate 800 ms,
        // which must saturate at the 500 ms hardware maximum per frame
        // instead of leaking a >500 ms delay into the stream.
        // Expected sum: 210 × 400 + 45 × 500 = 106 500 ms.
        let gif = try makeGIF(frameCount: 300, delaySeconds: 0.4)
        let frames = try DisplayEncoder.frames(from: gif, fit: .fit)
        #expect(frames.count == DisplayEncoder.maxFrames)
        #expect(frames.allSatisfy { DisplayEncoder.delayRange.contains($0.delayMilliseconds) })
        #expect(frames.contains { $0.delayMilliseconds == 500 })
        let total = frames.reduce(0) { $0 + $1.delayMilliseconds }
        #expect(abs(total - 106_500) <= 300)
    }

    @Test func zeroDelayFramesNeverEmitZeroDelay() throws {
        let gif = try makeGIF(frameCount: 4, delaySeconds: 0)
        let frames = try DisplayEncoder.frames(from: gif, fit: .fit)
        #expect(frames.count == 4)
        #expect(frames.allSatisfy { DisplayEncoder.delayRange.contains($0.delayMilliseconds) })
    }

    @Test func playbackSpeedScalesDecodedDelays() throws {
        let gif = try makeGIF(frameCount: 4, delaySeconds: 0.1)
        let normal = try DisplayEncoder.frames(from: gif, fit: .fit, playbackSpeed: .normalSpeed)
        let double = try DisplayEncoder.frames(from: gif, fit: .fit, playbackSpeed: .doubleSpeed)
        let half = try DisplayEncoder.frames(from: gif, fit: .fit, playbackSpeed: .halfSpeed)
        #expect(normal.map(\.delayMilliseconds) == [100, 100, 100, 100])
        #expect(double.map(\.delayMilliseconds) == [50, 50, 50, 50])
        #expect(half.map(\.delayMilliseconds) == [200, 200, 200, 200])
        // Omitting the speed keeps the historical default.
        let defaulted = try DisplayEncoder.frames(from: gif, fit: .fit)
        #expect(defaulted.map(\.delayMilliseconds) == [100, 100, 100, 100])
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() { lock.lock(); value += 1; lock.unlock() }
    var current: Int { lock.lock(); defer { lock.unlock() }; return value }
}

@Suite("Display upload cleanup (BUG-1)")
struct UploadCleanupTests {
    @Test func noAttemptBeforeUploadStartsOrAfterFinish() async {
        let counter = LockedCounter()
        await WiredKeyboardDriver.bestEffortUploadFinish(uploadStarted: false, finishAttempted: false) { counter.increment() }
        await WiredKeyboardDriver.bestEffortUploadFinish(uploadStarted: true, finishAttempted: true) { counter.increment() }
        #expect(counter.current == 0)
    }

    @Test func attemptRunsExactlyOnceDespiteCallerCancellation() async {
        let counter = LockedCounter()
        let task = Task {
            await WiredKeyboardDriver.bestEffortUploadFinish(uploadStarted: true, finishAttempted: false) { counter.increment() }
        }
        task.cancel()
        await task.value
        #expect(counter.current == 1)
    }

    @Test func attemptIsTimeBounded() async {
        let counter = LockedCounter()
        let started = ContinuousClock.now
        await WiredKeyboardDriver.bestEffortUploadFinish(uploadStarted: true, finishAttempted: false, timeout: .milliseconds(100)) {
            counter.increment()
            try? await Task.sleep(for: .seconds(5))
        }
        #expect(counter.current == 1)
        #expect(ContinuousClock.now - started < .seconds(2))
    }
}
