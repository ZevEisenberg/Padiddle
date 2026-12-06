#if DEBUG
import CoreGraphics
import UIKit

/// A static calibration image for checking the canvas's position, rotation and scale in screen
/// recordings, without having to spin a new drawing every run.
///
/// Turn it on with the `-DebugTestPattern YES` launch argument. It's drawn once, on the first
/// screen report, in place of whatever is in the bitmap.
///
/// What to read off a frame:
/// - **Rotation and orientation:** cells are numbered 1–64 row by row from the top left (1 top left,
///   8 top right, 57 bottom left, 64 bottom right), and the arrow in the middle points to the top.
///   The red diagonals run corner to corner, so their angle on screen gives the rotation mid-animation.
/// - **Squish:** the black rings are circles, and each cell is square. Any difference between the
///   horizontal and vertical diameter of a ring, or between a cell's width and height, is squish.
/// - **Position and scale:** the center crosshair marks the middle of the bitmap, and its ticks are
///   every 1/32 of the side. Each ring's radius is a whole number of cells.
enum TestPattern {
  static let gridCount = 8

  static var isEnabled: Bool {
    UserDefaults.standard.bool(forKey: "DebugTestPattern")
  }

  /// Draws the pattern over the whole square, in the bitmap's point coordinates (origin top left,
  /// y down).
  static func draw(in context: CGContext, sideLength: CGFloat) {
    let side = sideLength
    let cell = side / CGFloat(gridCount)
    let center = CGPoint(x: side / 2, y: side / 2)

    context.saveGState()
    defer { context.restoreGState() }

    context.setLineCap(.butt)
    context.clear(CGRect(x: 0, y: 0, width: side, height: side))

    // Cells: each a distinct hue, with a checkerboard of brightness so neighbors stand apart.
    for row in 0..<gridCount {
      for column in 0..<gridCount {
        let index = row * gridCount + column
        let isLight = (row + column).isMultiple(of: 2)
        let color = UIColor(
          hue: CGFloat(index) / CGFloat(gridCount * gridCount),
          saturation: 0.55,
          brightness: isLight ? 1 : 0.8,
          alpha: 1
        )
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell))
      }
    }

    // Grid lines and border.
    context.setStrokeColor(UIColor.black.cgColor)
    context.setLineWidth(2)
    for line in 0...gridCount {
      let offset = CGFloat(line) * cell
      context.strokeLineSegments(between: [
        CGPoint(x: offset, y: 0), CGPoint(x: offset, y: side),
        CGPoint(x: 0, y: offset), CGPoint(x: side, y: offset),
      ])
    }
    context.setLineWidth(6)
    context.stroke(CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: 3, dy: 3))

    // Concentric rings, one per cell of radius.
    context.setLineWidth(4)
    for ring in 1...(gridCount / 2) {
      let radius = CGFloat(ring) * cell
      context.strokeEllipse(in: CGRect(
        x: center.x - radius,
        y: center.y - radius,
        width: radius * 2,
        height: radius * 2
      ))
    }

    // Diagonals.
    context.setStrokeColor(UIColor.systemRed.cgColor)
    context.setLineWidth(3)
    context.strokeLineSegments(between: [
      .zero, CGPoint(x: side, y: side),
      CGPoint(x: side, y: 0), CGPoint(x: 0, y: side),
    ])

    // Center crosshair with ticks.
    context.setStrokeColor(UIColor.black.cgColor)
    context.setLineWidth(2)
    context.strokeLineSegments(between: [
      CGPoint(x: center.x, y: 0), CGPoint(x: center.x, y: side),
      CGPoint(x: 0, y: center.y), CGPoint(x: side, y: center.y),
    ])
    let tickSpacing = side / 32
    let tickLength = cell / 10
    for tick in 0...32 {
      let offset = CGFloat(tick) * tickSpacing
      let length = tick.isMultiple(of: 4) ? tickLength * 2 : tickLength
      context.strokeLineSegments(between: [
        CGPoint(x: offset, y: center.y - length), CGPoint(x: offset, y: center.y + length),
        CGPoint(x: center.x - length, y: offset), CGPoint(x: center.x + length, y: offset),
      ])
    }

    UIGraphicsPushContext(context)
    defer { UIGraphicsPopContext() }

    // Cell numbers.
    let numberAttributes: [NSAttributedString.Key: Any] = [
      .font: UIFont.monospacedDigitSystemFont(ofSize: cell * 0.3, weight: .heavy),
      .foregroundColor: UIColor.black,
    ]
    for row in 0..<gridCount {
      for column in 0..<gridCount {
        let number = NSAttributedString(
          string: "\(row * gridCount + column + 1)",
          attributes: numberAttributes
        )
        // Upper-left corner of the cell, clear of the crosshair, which runs along cell edges.
        number.draw(at: CGPoint(
          x: CGFloat(column) * cell + cell * 0.1,
          y: CGFloat(row) * cell + cell * 0.1
        ))
      }
    }

    // An arrow pointing to the top, in the middle so a cropped screen still shows it.
    let arrowHeight = cell * 0.9
    let arrowWidth = cell * 0.6
    let arrowTip = CGPoint(x: center.x, y: center.y - cell * 1.5)

    let topLabel = NSAttributedString(
      string: "TOP",
      attributes: [
        .font: UIFont.systemFont(ofSize: cell * 0.3, weight: .black),
        .foregroundColor: UIColor.black,
      ]
    )
    let labelSize = topLabel.size()
    let labelOrigin = CGPoint(x: center.x - labelSize.width / 2, y: arrowTip.y - labelSize.height)

    // A white plate behind the arrow and label, so the cell numbers underneath don't clash.
    let plate = CGRect(
      x: center.x - max(arrowWidth, labelSize.width) / 2,
      y: labelOrigin.y,
      width: max(arrowWidth, labelSize.width),
      height: labelSize.height + arrowHeight
    ).insetBy(dx: -cell * 0.08, dy: -cell * 0.08)
    context.setFillColor(UIColor.white.cgColor)
    context.addPath(CGPath(roundedRect: plate, cornerWidth: cell * 0.1, cornerHeight: cell * 0.1, transform: nil))
    context.fillPath()

    context.setFillColor(UIColor.black.cgColor)
    context.beginPath()
    context.move(to: arrowTip)
    context.addLine(to: CGPoint(x: arrowTip.x + arrowWidth / 2, y: arrowTip.y + arrowHeight * 0.5))
    context.addLine(to: CGPoint(x: arrowTip.x + arrowWidth / 6, y: arrowTip.y + arrowHeight * 0.5))
    context.addLine(to: CGPoint(x: arrowTip.x + arrowWidth / 6, y: arrowTip.y + arrowHeight))
    context.addLine(to: CGPoint(x: arrowTip.x - arrowWidth / 6, y: arrowTip.y + arrowHeight))
    context.addLine(to: CGPoint(x: arrowTip.x - arrowWidth / 6, y: arrowTip.y + arrowHeight * 0.5))
    context.addLine(to: CGPoint(x: arrowTip.x - arrowWidth / 2, y: arrowTip.y + arrowHeight * 0.5))
    context.closePath()
    context.fillPath()

    topLabel.draw(at: labelOrigin)
  }
}
#endif
