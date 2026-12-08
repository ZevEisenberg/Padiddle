import CoreGraphics
import SwiftUI
import Testing
import UIKit

@testable import PadiddleCore

@Suite
struct BitmapContextClientTests {
  /// Growing the bitmap keeps the drawing, at the same size, in the center of the new bitmap.
  @Test
  func growingKeepsTheDrawingCentered() async {
    let client = BitmapContextClient()
    #expect(await client.ensureSideLength(10, screenScale: 1))

    await client.contextOperation { context in
      context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
      context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
    }

    #expect(await client.ensureSideLength(20, screenScale: 1))
    #expect(await client.contextSideLength == 20)

    // The old 10×10 drawing now spans pixels 5 through 14 on both axes.
    #expect(await client.alpha(x: 4, y: 4) == 0)
    #expect(await client.alpha(x: 5, y: 5) == 255)
    #expect(await client.alpha(x: 14, y: 14) == 255)
    #expect(await client.alpha(x: 15, y: 15) == 0)
    #expect(await client.alpha(x: 5, y: 14) == 255)
    #expect(await client.alpha(x: 14, y: 5) == 255)
  }

  @Test
  func smallerSideLengthIsIgnored() async {
    let client = BitmapContextClient()
    #expect(await client.ensureSideLength(20, screenScale: 1))
    #expect(await client.ensureSideLength(10, screenScale: 1))
    #expect(await client.contextSideLength == 20)
    #expect(await client.contextOperation { $0.width } == 20)
  }

  /// A later scale is ignored, so the old pixels aren't drawn at the wrong physical size.
  @Test
  func firstScaleSticks() async {
    let client = BitmapContextClient()
    #expect(await client.ensureSideLength(10, screenScale: 2))
    #expect(await client.ensureSideLength(20, screenScale: 3))
    #expect(await client.screenScale == 2)
    #expect(await client.contextOperation { $0.width } == 40)
  }

  /// The exported image has the same orientation as the drawing on screen. In portrait, a mark in
  /// the drawing's top-left corner must land in the PNG's top-left corner, not its bottom-left.
  @Test
  func portraitExportIsNotFlipped() async throws {
    let pixels = try await exportWithTopLeftMark(interfaceOrientation: .portrait)
    #expect(pixels.isRed(x: 1, y: 1))
    #expect(pixels.isWhite(x: 8, y: 1))
    #expect(pixels.isWhite(x: 1, y: 8))
    #expect(pixels.isWhite(x: 8, y: 8))
  }

  /// The canvas is counter-rotated to stay fixed to the hardware, so the export is rotated the same
  /// way to match what's on screen.
  @Test(arguments: [
    // Counter-rotated 90° clockwise: top left moves to top right.
    (UIInterfaceOrientation.landscapeLeft, 8, 1),
    // Counter-rotated 90° counterclockwise: top left moves to bottom left.
    (UIInterfaceOrientation.landscapeRight, 1, 8),
    (UIInterfaceOrientation.portraitUpsideDown, 8, 8),
  ])
  func exportMatchesCounterRotation(
    interfaceOrientation: UIInterfaceOrientation,
    redX: Int,
    redY: Int
  ) async throws {
    let pixels = try await exportWithTopLeftMark(interfaceOrientation: interfaceOrientation)
    #expect(pixels.width == 10)
    for (x, y) in [(1, 1), (8, 1), (1, 8), (8, 8)] {
      if x == redX, y == redY {
        #expect(pixels.isRed(x: x, y: y), "(\(x), \(y))")
      } else {
        #expect(pixels.isWhite(x: x, y: y), "(\(x), \(y))")
      }
    }
  }

  /// Exports a 10×10 drawing with the top-left quarter filled red.
  private func exportWithTopLeftMark(
    interfaceOrientation: UIInterfaceOrientation
  ) async throws -> RGBAPixels {
    let client = BitmapContextClient()
    #expect(await client.ensureSideLength(10, screenScale: 1))

    // Drawing coordinates are top-left origin, y-down (the context applies its own flip).
    await client.contextOperation { context in
      context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
      context.fill(CGRect(x: 0, y: 0, width: 5, height: 5))
    }

    let data = try await client.renderedImageData(
      rep: .data,
      colorScheme: .light,
      interfaceOrientation: interfaceOrientation,
      overrideSideLength: nil
    )
    return try #require(RGBAPixels(pngData: data))
  }
}

/// A decoded image's pixels, row 0 at the top.
private struct RGBAPixels {
  let width: Int
  let bytes: [UInt8]

  init?(pngData: Data) {
    guard let cgImage = UIImage(data: pngData)?.cgImage else {
      return nil
    }
    let width = cgImage.width
    let height = cgImage.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let drew = bytes.withUnsafeMutableBytes { buffer -> Bool in
      guard let context = CGContext(
        data: buffer.baseAddress,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ) else {
        return false
      }
      context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drew else {
      return nil
    }
    self.width = width
    self.bytes = bytes
  }

  func rgb(x: Int, y: Int) -> [UInt8] {
    let offset = (y * width + x) * 4
    return Array(bytes[offset..<offset + 3])
  }

  /// Roughly red. The export goes through a color space conversion, so pure red comes back as
  /// something like `[255, 38, 0]`.
  func isRed(x: Int, y: Int) -> Bool {
    let rgb = rgb(x: x, y: y)
    return rgb[0] > 200 && rgb[1] < 100 && rgb[2] < 100
  }

  func isWhite(x: Int, y: Int) -> Bool {
    rgb(x: x, y: y) == [255, 255, 255]
  }
}

extension BitmapContextClient {
  /// The alpha of the pixel at raw pixel coordinates, with the origin at the top left of the
  /// backing store.
  func alpha(x: Int, y: Int) -> UInt8 {
    contextOperation { context in
      let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
      // Premultiplied-first, big-endian: alpha is the first byte of each pixel.
      return bytes[y * context.bytesPerRow + x * 4]
    }
  }
}
