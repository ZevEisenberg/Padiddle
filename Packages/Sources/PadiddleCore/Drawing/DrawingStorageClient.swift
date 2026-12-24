import Dependencies
import DependenciesMacros
import os
import UIKit

private let logger = Logger(subsystem: "padiddle", category: "drawing storage")

/// Reads and writes the PNG that carries the drawing from one launch to the next.
@DependencyClient
struct DrawingStorageClient: Sendable {
  /// The saved drawing, or `nil` if there isn't one.
  var load: @Sendable () throws -> Data?

  var save: @Sendable (_ pngData: Data) throws -> Void

  /// Asks the system for time to finish saving after the app leaves the foreground. Call the
  /// returned closure when done.
  var beginBackgroundTask: @MainActor @Sendable () -> @MainActor @Sendable () -> Void = { {} }
}

extension DependencyValues {
  @DependencyEntry(
    liveValue: DrawingStorageClient.live,
    previewValue: DrawingStorageClient.disabled
  )
  var drawingStorage: DrawingStorageClient = .disabled
}

extension DrawingStorageClient {
  static var live: Self {
    // Screenshot runs and the test pattern put their own image on the canvas. They must neither show
    // the user's drawing nor overwrite it.
    if UserDefaults.standard.bool(forKey: "FASTLANE_SNAPSHOT") {
      return .disabled
    }
    #if DEBUG
    if TestPattern.isEnabled {
      return .disabled
    }
    #endif

    return .file(at: .applicationSupportDirectory.appending(component: "Drawing.png"))
  }

  static var disabled: Self {
    Self(load: { nil }, save: { _ in }, beginBackgroundTask: { {} })
  }

  static func file(at drawingURL: URL) -> Self {
    Self(
      load: {
        guard FileManager.default.fileExists(atPath: drawingURL.path(percentEncoded: false)) else {
          return nil
        }
        return try Data(contentsOf: drawingURL)
      },
      save: { pngData in
        try FileManager.default.createDirectory(
          at: drawingURL.deletingLastPathComponent(),
          withIntermediateDirectories: true
        )
        try pngData.write(to: drawingURL, options: .atomic)

        // An atomic write replaces the file, so this has to be set again after every save.
        var url = drawingURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
      },
      beginBackgroundTask: {
        let task = BackgroundTask()
        task.begin()
        return { task.end() }
      }
    )
  }
}

@MainActor
private final class BackgroundTask {
  private var identifier = UIBackgroundTaskIdentifier.invalid

  func begin() {
    identifier = UIApplication.shared.beginBackgroundTask(withName: "Save drawing") {
      self.end()
    }
  }

  func end() {
    guard identifier != .invalid else {
      return
    }
    UIApplication.shared.endBackgroundTask(identifier)
    identifier = .invalid
  }
}

// MARK: - Saving and restoring the bitmap

/// Writes drawings one at a time, and never an older one over a newer one.
///
/// Saves overlap: erasing right after pausing starts a second save while the first is still
/// encoding. A blank PNG encodes much faster, so without the revision check the old drawing could
/// land last and come back on the next launch.
actor DrawingSaver {
  private var savedRevision = 0

  func save(_ image: CGImage, revision: Int, to storage: DrawingStorageClient) {
    guard revision > savedRevision else {
      return
    }
    guard let pngData = UIImage(cgImage: image).pngData() else {
      logger.error("Could not make PNG data from the drawing")
      return
    }
    do {
      try storage.save(pngData: pngData)
      savedRevision = revision
    } catch {
      logger.error("Could not save the drawing: \(error)")
    }
  }
}

@MainActor
extension DrawingStorageClient {
  /// Saves the drawing if it has changed, even if the app is leaving the foreground.
  func saveInBackgroundTask(_ bitmapContext: BitmapContextClient) async {
    let endBackgroundTask = beginBackgroundTask()
    await bitmapContext.saveDrawing(to: self)
    endBackgroundTask()
  }
}

extension BitmapContextClient {
  /// Saves the drawing if it has changed since the last save.
  func saveDrawing(to storage: DrawingStorageClient) async {
    guard revision > 0, let image = context.makeImage() else {
      return
    }
    // Encoding happens on the saver's actor, so new strokes don't wait for it.
    await saver.save(image, revision: revision, to: storage)
  }

  /// Draws the saved drawing into the center of the bitmap, growing the bitmap if it's too small.
  ///
  /// The saved pixels are copied 1:1, never scaled, like `ensureSideLength` does when it grows.
  ///
  /// - Returns: Whether there was a drawing to restore.
  func restoreDrawing(from storage: DrawingStorageClient) -> Bool {
    let image: CGImage
    do {
      guard let data = try storage.load() else {
        return false
      }
      guard let decoded = UIImage(data: data)?.cgImage else {
        logger.error("Could not decode the saved drawing")
        return false
      }
      image = decoded
    } catch {
      logger.error("Could not load the saved drawing: \(error)")
      return false
    }

    let sideLength = CGFloat(max(image.width, image.height)) / screenScale
    guard ensureSideLength(sideLength, screenScale: screenScale) else {
      return false
    }

    context.saveGState()
    // Undo the points-and-y-down transform, to draw in raw pixel space.
    context.concatenate(context.ctm.inverted())
    context.drawCentered(image)
    context.restoreGState()
    return true
  }
}

extension CGContext {
  /// Draws `image` at its own pixel size in the center of the bitmap. The context must be in raw
  /// pixel space.
  func drawCentered(_ image: CGImage) {
    draw(
      image,
      in: CGRect(
        x: (width - image.width) / 2,
        y: (height - image.height) / 2,
        width: image.width,
        height: image.height
      )
    )
  }
}
