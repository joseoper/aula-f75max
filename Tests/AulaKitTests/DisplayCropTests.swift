import CoreGraphics
import Foundation
import Testing
@testable import AulaKit

@Suite("Display crop transform (EP1-3): pure rect math")
struct DisplayCropTests {
    private func rect(_ crop: DisplayEncoder.CropTransform, imageWidth: Int, imageHeight: Int, fit: DisplayEncoder.FitMode) -> CGRect {
        crop.drawRect(imageWidth: imageWidth, imageHeight: imageHeight, fit: fit)
    }

    @Test func componentsClampToDocumentedRanges() {
        let crop = DisplayEncoder.CropTransform(zoom: 99, panX: -5, panY: 5)
        #expect(crop.zoom == 4)
        #expect(crop.panX == -1)
        #expect(crop.panY == 1)
        #expect(DisplayEncoder.CropTransform(zoom: 0.2, panX: 0.5, panY: -0.5).zoom == 1)
        #expect(DisplayEncoder.CropTransform.identity.isIdentity)
        #expect(!DisplayEncoder.CropTransform(zoom: 2).isIdentity)
        #expect(!DisplayEncoder.CropTransform(panX: 0.1).isIdentity)
    }

    @Test func identityMatchesHistoricalFitRects() {
        // Square source, fit: whole screen.
        #expect(rect(.identity, imageWidth: 128, imageHeight: 128, fit: .fit) == CGRect(x: 0, y: 0, width: 128, height: 128))
        // Wide source, fit: letterboxed 128x64 centred.
        #expect(rect(.identity, imageWidth: 256, imageHeight: 128, fit: .fit) == CGRect(x: 0, y: 32, width: 128, height: 64))
        // Wide source, fill: covers, cropped left/right.
        #expect(rect(.identity, imageWidth: 256, imageHeight: 128, fit: .fill) == CGRect(x: -64, y: 0, width: 256, height: 128))
        // Degenerate source: full screen (unchanged historical behaviour).
        #expect(rect(.identity, imageWidth: 0, imageHeight: 0, fit: .fill) == CGRect(x: 0, y: 0, width: 128, height: 128))
    }

    @Test func stretchIgnoresCrop() {
        let wild = DisplayEncoder.CropTransform(zoom: 4, panX: 1, panY: -1)
        #expect(rect(wild, imageWidth: 256, imageHeight: 128, fit: .stretch) == CGRect(x: 0, y: 0, width: 128, height: 128))
        #expect(rect(wild, imageWidth: 256, imageHeight: 128, fit: .stretch)
            == rect(.identity, imageWidth: 256, imageHeight: 128, fit: .stretch))
    }

    @Test func zoomScalesAboutCentre() {
        // Square fit 128x128 at 2x, centred: 256x256 at (-64,-64).
        #expect(rect(DisplayEncoder.CropTransform(zoom: 2), imageWidth: 128, imageHeight: 128, fit: .fit)
            == CGRect(x: -64, y: -64, width: 256, height: 256))
        #expect(rect(DisplayEncoder.CropTransform(zoom: 4), imageWidth: 128, imageHeight: 128, fit: .fit)
            == CGRect(x: -192, y: -192, width: 512, height: 512))
    }

    @Test func panSlidesToEdgesButNotPastThem() {
        // 2x square: travel = (256-128)/2 = 64 per axis.
        let right = rect(DisplayEncoder.CropTransform(zoom: 2, panX: 1), imageWidth: 128, imageHeight: 128, fit: .fit)
        #expect(right == CGRect(x: 0, y: -64, width: 256, height: 256))
        let left = rect(DisplayEncoder.CropTransform(zoom: 2, panX: -1), imageWidth: 128, imageHeight: 128, fit: .fit)
        #expect(left == CGRect(x: -128, y: -64, width: 256, height: 256))
        let centred = rect(DisplayEncoder.CropTransform(zoom: 2), imageWidth: 128, imageHeight: 128, fit: .fit)
        #expect(right.midX + left.midX == 2 * centred.midX)
        #expect(right.midX > centred.midX && centred.midX > left.midX)
    }

    @Test func letterboxedAxisDoesNotPanAt1x() {
        // Wide .fit at 1x: 128x64, no overflow on either axis -> pan is a no-op.
        #expect(rect(DisplayEncoder.CropTransform(zoom: 1, panX: 1, panY: -1), imageWidth: 256, imageHeight: 128, fit: .fit)
            == rect(.identity, imageWidth: 256, imageHeight: 128, fit: .fit))
        // At 2x the wide axis overflows (256 wide) but height still fits (128).
        let zoomed = rect(DisplayEncoder.CropTransform(zoom: 2, panY: 1), imageWidth: 256, imageHeight: 128, fit: .fit)
        #expect(zoomed == CGRect(x: -64, y: 0, width: 256, height: 128))
    }

    @Test func fillPansAt1xAcrossOverflow() {
        // Wide .fill at 1x: 256x128, travelX = 64.
        #expect(rect(DisplayEncoder.CropTransform(panX: 1), imageWidth: 256, imageHeight: 128, fit: .fill)
            == CGRect(x: 0, y: 0, width: 256, height: 128))
        #expect(rect(DisplayEncoder.CropTransform(panX: -1), imageWidth: 256, imageHeight: 128, fit: .fill)
            == CGRect(x: -128, y: 0, width: 256, height: 128))
    }

    @Test func outOfRangeAssignedValuesAreClampedWhenDrawing() {
        var crop = DisplayEncoder.CropTransform.identity
        crop.zoom = 99
        crop.panX = 99
        #expect(crop.clamped.zoom == 4)
        #expect(crop.drawRect(imageWidth: 128, imageHeight: 128, fit: .fit)
            == DisplayEncoder.CropTransform(zoom: 4, panX: 1).drawRect(imageWidth: 128, imageHeight: 128, fit: .fit))
    }

    @Test func codableRoundTrip() throws {
        let crop = DisplayEncoder.CropTransform(zoom: 2.5, panX: -0.25, panY: 0.75)
        #expect(try JSONDecoder().decode(DisplayEncoder.CropTransform.self, from: JSONEncoder().encode(crop)) == crop)
    }
}
