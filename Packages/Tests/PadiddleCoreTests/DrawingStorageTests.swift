import ComposableArchitecture
import CoreGraphics
import Foundation
import Synchronization
import Testing
import UIKit

@testable import PadiddleCore

@Suite
struct DrawingStorageTests {
  /// Restoring has to put every pixel back where it was, in the same color. Any drift would build up
  /// over repeated launches.
  @Test
  func roundTripIsExact() async {
    let storage = InMemoryStorage()
    let original = BitmapContextClient()
    #expect(await original.ensureSideLength(10, screenScale: 2))
    await original.fill(CGRect(x: 0, y: 0, width: 5, height: 5), red: 1, green: 0, blue: 0)
    await original.fill(CGRect(x: 5, y: 0, width: 5, height: 5), red: 0.2, green: 0.6, blue: 0.4)
    await original.saveDrawing(to: storage.client)

    let restored = BitmapContextClient()
    #expect(await restored.ensureSideLength(10, screenScale: 2))
    #expect(await restored.restoreDrawing(from: storage.client))

    #expect(await restored.bytes() == original.bytes())
    // Top left is drawn and bottom left isn't, so a flip can't pass.
    #expect(await restored.alpha(x: 0, y: 0) == 255)
    #expect(await restored.alpha(x: 0, y: 19) == 0)
  }

  /// Drawing after a restore must use the same coordinates as before it.
  @Test
  func restoringLeavesTheTransformAlone() async {
    let storage = InMemoryStorage()
    let original = BitmapContextClient()
    #expect(await original.ensureSideLength(10, screenScale: 2))
    await original.fill(CGRect(x: 0, y: 0, width: 1, height: 1), red: 1, green: 0, blue: 0)
    await original.saveDrawing(to: storage.client)

    let restored = BitmapContextClient()
    #expect(await restored.ensureSideLength(10, screenScale: 2))
    let before = await restored.contextOperation { $0.ctm }
    #expect(await restored.restoreDrawing(from: storage.client))
    #expect(await restored.contextOperation { $0.ctm } == before)
  }

  /// Saved on the Duo's inner display, restored on the cover: the bitmap grows to keep all of it.
  @Test
  func restoringALargerDrawingGrowsTheBitmap() async {
    let storage = InMemoryStorage()
    let original = BitmapContextClient()
    #expect(await original.ensureSideLength(20, screenScale: 3))
    await original.fill(CGRect(x: 0, y: 0, width: 1, height: 1), red: 1, green: 0, blue: 0)
    await original.saveDrawing(to: storage.client)

    let restored = BitmapContextClient()
    #expect(await restored.ensureSideLength(10, screenScale: 3))
    #expect(await restored.restoreDrawing(from: storage.client))
    #expect(await restored.contextSideLength == 20)
    #expect(await restored.bytes() == original.bytes())
  }

  /// Saved on the cover, restored on the inner display: same size, in the center.
  @Test
  func restoringASmallerDrawingCentersIt() async {
    let storage = InMemoryStorage()
    let original = BitmapContextClient()
    #expect(await original.ensureSideLength(10, screenScale: 1))
    await original.fill(CGRect(x: 0, y: 0, width: 10, height: 10), red: 1, green: 0, blue: 0)
    await original.saveDrawing(to: storage.client)

    let restored = BitmapContextClient()
    #expect(await restored.ensureSideLength(20, screenScale: 1))
    #expect(await restored.restoreDrawing(from: storage.client))
    #expect(await restored.contextSideLength == 20)
    #expect(await restored.alpha(x: 4, y: 4) == 0)
    #expect(await restored.alpha(x: 5, y: 5) == 255)
    #expect(await restored.alpha(x: 14, y: 14) == 255)
    #expect(await restored.alpha(x: 15, y: 15) == 0)
  }

  /// Backgrounding the app without drawing must not write a blank image over the saved drawing.
  @Test
  func onlySavesChanges() async {
    let storage = InMemoryStorage()
    let client = BitmapContextClient()
    await client.saveDrawing(to: storage.client) // before there is even a bitmap
    #expect(await client.ensureSideLength(10, screenScale: 1))
    await client.saveDrawing(to: storage.client)
    #expect(storage.saveCount == 0)

    await client.fill(CGRect(x: 0, y: 0, width: 5, height: 5), red: 1, green: 0, blue: 0)
    await client.saveDrawing(to: storage.client)
    await client.saveDrawing(to: storage.client)
    #expect(storage.saveCount == 1)

    await client.eraseDrawing()
    await client.saveDrawing(to: storage.client)
    #expect(storage.saveCount == 2)
  }

  @Test
  func olderSaveNeverReplacesANewerOne() async throws {
    let storage = InMemoryStorage()
    let client = BitmapContextClient()
    #expect(await client.ensureSideLength(10, screenScale: 1))
    let image = try #require(await client.contextOperation { $0.makeImage() })

    let saver = DrawingSaver()
    await saver.save(image, revision: 2, to: storage.client)
    await saver.save(image, revision: 1, to: storage.client)
    #expect(storage.saveCount == 1)
  }

  @Test
  func failedSaveIsRetried() async {
    struct DiskFull: Error {}
    let storage = InMemoryStorage()
    var failing = storage.client
    failing.save = { _ in throw DiskFull() }

    let client = BitmapContextClient()
    #expect(await client.ensureSideLength(10, screenScale: 1))
    await client.fill(CGRect(x: 0, y: 0, width: 5, height: 5), red: 1, green: 0, blue: 0)
    await client.saveDrawing(to: failing)
    await client.saveDrawing(to: storage.client)
    #expect(storage.saveCount == 1)
  }

  @Test
  func unreadableDrawingIsIgnored() async {
    let storage = InMemoryStorage(data: Data("not a PNG".utf8))
    let client = BitmapContextClient()
    #expect(await client.ensureSideLength(10, screenScale: 1))
    #expect(await client.restoreDrawing(from: storage.client) == false)
  }

  @Test
  func fileIsReplacedAndExcludedFromBackup() throws {
    let directory = URL.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }

    // The parent folder doesn't exist yet, like Application Support on a fresh install.
    let drawingURL = directory.appending(components: "Application Support", "Drawing.png")
    let client = DrawingStorageClient.file(at: drawingURL)
    #expect(try client.load() == nil)

    for contents in ["new", "newer"] {
      try client.save(pngData: Data(contents.utf8))
      #expect(try client.load() == Data(contents.utf8))
      // A fresh URL, because URLs cache their resource values.
      let values = try URL(filePath: drawingURL.path(percentEncoded: false))
        .resourceValues(forKeys: [.isExcludedFromBackupKey])
      #expect(values.isExcludedFromBackup == true)
    }
  }
}

@Suite
@MainActor
struct DrawingPersistenceFeatureTests {
  /// The saved drawing comes back on the first screen report, and `contextSideLength` follows the
  /// bitmap when it grows to fit. Later screen reports must not restore again.
  @Test
  func restoresOnFirstScreenReport() async {
    let storage = InMemoryStorage()
    let previousLaunch = BitmapContextClient()
    #expect(await previousLaunch.ensureSideLength(20, screenScale: 1))
    await previousLaunch.fill(CGRect(x: 0, y: 0, width: 20, height: 20), red: 1, green: 0, blue: 0)
    await previousLaunch.saveDrawing(to: storage.client)

    let bitmapContext = BitmapContextClient()
    let store = makeStore(bitmapContext: bitmapContext, storage: storage)

    let cover = ScreenMetrics(size: CGSize(width: 8, height: 10), scale: 1)
    store.send(.screenChanged(cover)) {
      $0.screenMetrics = cover
      $0.drawing.contextSideLength = 10
      $0.drawing.viewSize = cover.size
    }
    await store.receive(\.drawing.drawingRestored, timeout: .seconds(1)) {
      $0.drawing.contextSideLength = 20
    }
    await store.receive(\.deviceMotion.start, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = true
    }
    #expect(await bitmapContext.alpha(x: 0, y: 0) == 255)

    let inner = ScreenMetrics(size: CGSize(width: 15, height: 12), scale: 1)
    store.send(.screenChanged(inner)) {
      $0.screenMetrics = inner
      $0.drawing.viewSize = inner.size
    }
    await store.receive(\.deviceMotion.start, timeout: .seconds(1))
    #expect(storage.loadCount == 1)

    await tearDown(store)
    // Nothing was drawn, so nothing was saved.
    #expect(storage.saveCount == 1)
  }

  @Test
  func savesWhenRecordingStops() async throws {
    let storage = InMemoryStorage()
    let bitmapContext = BitmapContextClient()
    let store = makeStore(bitmapContext: bitmapContext, storage: storage)
    await reportScreen(to: store)
    await bitmapContext.fill(CGRect(x: 0, y: 0, width: 5, height: 5), red: 1, green: 0, blue: 0)

    store.send(.toolbar(.recordButtonTapped)) {
      $0.toolbar.isRecording = true
    }
    await store.receive(\.toolbar.hint.isRecordingChanged, timeout: .seconds(1)) {
      $0.toolbar.hint.hintState = .waitToShowSpinPrompt
    }
    await store.receive(\.deviceMotion.recordingStarted, timeout: .seconds(1))
    #expect(storage.saveCount == 0)

    store.send(.toolbar(.recordButtonTapped)) {
      $0.toolbar.isRecording = false
    }
    await store.receive(\.toolbar.hint.isRecordingChanged, timeout: .seconds(1))
    try await storage.waitForSave(count: 1)

    await tearDown(store)
  }

  @Test
  func savesWhenLeavingTheForeground() async throws {
    let storage = InMemoryStorage()
    let bitmapContext = BitmapContextClient()
    let store = makeStore(bitmapContext: bitmapContext, storage: storage)
    await reportScreen(to: store)
    await bitmapContext.fill(CGRect(x: 0, y: 0, width: 5, height: 5), red: 1, green: 0, blue: 0)

    store.send(.scenePhaseChanged(.background)) {
      $0.toolbar.hint.backgroundedAt = Date(timeIntervalSinceReferenceDate: 0)
    }
    await store.receive(\.deviceMotion.stop) {
      $0.deviceMotion.isMonitoringForSufficientSpin = false
    }
    try await storage.waitForSave(count: 1)

    await store.dismount()
  }

  /// Motion stops while the app is away, so coming back must not continue the old stroke from
  /// wherever the phone has turned to.
  @Test
  func leavingTheForegroundPausesRecording() async throws {
    let storage = InMemoryStorage()
    let store = makeStore(bitmapContext: BitmapContextClient(), storage: storage)
    await reportScreen(to: store)

    store.send(.toolbar(.recordButtonTapped)) {
      $0.toolbar.isRecording = true
    }
    await store.receive(\.toolbar.hint.isRecordingChanged, timeout: .seconds(1)) {
      $0.toolbar.hint.hintState = .waitToShowSpinPrompt
    }
    await store.receive(\.deviceMotion.recordingStarted, timeout: .seconds(1))
    try store.drawing.processMotion(.zero)
    store.expect {
      $0.drawing.needToMoveNibToNewStartLocation = false
    }

    store.send(.scenePhaseChanged(.inactive)) {
      $0.toolbar.isRecording = false
      $0.drawing.needToMoveNibToNewStartLocation = true
    }
    await store.receive(\.deviceMotion.stop, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = false
    }
    await store.receive(\.toolbar.hint.isRecordingChanged, timeout: .seconds(1))
    try await storage.waitForSave(count: 1)

    // Already paused, so nothing changes.
    store.send(.scenePhaseChanged(.background)) {
      $0.toolbar.hint.backgroundedAt = Date(timeIntervalSinceReferenceDate: 0)
    }
    await store.receive(\.deviceMotion.stop, timeout: .seconds(1))

    await store.dismount()
  }

  /// An erased drawing must stay erased on the next launch.
  @Test
  func savesAfterErasing() async throws {
    let storage = InMemoryStorage()
    let bitmapContext = BitmapContextClient()
    let store = makeStore(bitmapContext: bitmapContext, storage: storage)
    await reportScreen(to: store)
    await bitmapContext.fill(CGRect(x: 0, y: 0, width: 10, height: 10), red: 1, green: 0, blue: 0)
    await bitmapContext.saveDrawing(to: storage.client)

    store.send(.toolbar(.eraseButtonTapped)) {
      $0.toolbar.destination = .clearConfirmation(.init())
    }
    store.send(.toolbar(.destination(.clearConfirmation(.eraseDrawingTapped)))) {
      $0.toolbar.destination = nil
    }
    try await storage.waitForSave(count: 2)

    let nextLaunch = BitmapContextClient()
    #expect(await nextLaunch.ensureSideLength(10, screenScale: 1))
    #expect(await nextLaunch.restoreDrawing(from: storage.client))
    #expect(await nextLaunch.bytes().allSatisfy { $0 == 0 })

    await tearDown(store)
  }

  private func makeStore(
    bitmapContext: BitmapContextClient,
    storage: InMemoryStorage
  ) -> TestStore<RootFeature> {
    withDependencies {
      $0.continuousClock = TestClock()
      $0.date.now = Date(timeIntervalSinceReferenceDate: 0)
      $0.bitmapContextClient = bitmapContext
      $0.drawingStorage = storage.client
      $0.deviceMotionClient.startMotionUpdates = {}
      $0.deviceMotionClient.stopMotionUpdates = {}
    } operation: {
      TestStore(initialState: RootFeature.State()) {
        RootFeature()
      } changes: {
        // Mounting the toolbar starts the hint reminder.
        $0.toolbar.hint.hintState = .waitToShowRecordPrompt
      }
    }
  }

  private func reportScreen(to store: TestStore<RootFeature>) async {
    let metrics = ScreenMetrics(size: CGSize(width: 10, height: 10), scale: 1)
    store.send(.screenChanged(metrics)) {
      $0.screenMetrics = metrics
      $0.drawing.contextSideLength = 10
      $0.drawing.viewSize = metrics.size
    }
    await store.receive(\.deviceMotion.start, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = true
    }
  }

  private func tearDown(_ store: TestStore<RootFeature>) async {
    store.send(.scenePhaseChanged(.inactive))
    await store.receive(\.deviceMotion.stop) {
      $0.deviceMotion.isMonitoringForSufficientSpin = false
    }
    await store.dismount()
  }
}

private final class InMemoryStorage: Sendable {
  private struct State {
    var data: Data?
    var loadCount = 0
    var saveCount = 0
  }

  private let state: Mutex<State>

  init(data: Data? = nil) {
    self.state = Mutex(State(data: data))
  }

  var loadCount: Int {
    state.withLock { $0.loadCount }
  }

  var saveCount: Int {
    state.withLock { $0.saveCount }
  }

  var client: DrawingStorageClient {
    DrawingStorageClient(
      load: {
        self.state.withLock {
          $0.loadCount += 1
          return $0.data
        }
      },
      save: { data in
        self.state.withLock {
          $0.saveCount += 1
          $0.data = data
        }
      },
      beginBackgroundTask: { {} }
    )
  }

  func waitForSave(count: Int) async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while saveCount < count, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(saveCount == count)
  }
}

private extension BitmapContextClient {
  func fill(_ rect: CGRect, red: CGFloat, green: CGFloat, blue: CGFloat) {
    _ = draw { context in
      context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
      context.fill(rect)
    }
  }

  func bytes() -> [UInt8] {
    contextOperation { context in
      Array(UnsafeRawBufferPointer(start: context.data!, count: context.bytesPerRow * context.height))
    }
  }
}
