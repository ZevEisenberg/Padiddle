import ComposableArchitecture
import CoreGraphics.CGBase
import Testing

@testable import PadiddleCore

@Suite
@MainActor
struct DrawingFeatureTests {
  /// On a non-square screen, a stroke must land on the nib, not shifted by the difference between
  /// the screen and the canvas square.
  @Test
  func strokeStartsUnderTheNibOnANonSquareScreen() async throws {
    let bitmapContext = BitmapContextClient()
    _ = await bitmapContext.ensureSideLength(844, screenScale: 1)

    @Shared(.isRecording) var isRecording
    $isRecording.withLock { $0 = true }

    var state = DrawingFeature.State()
    state.viewSize = CGSize(width: 390, height: 844)
    state.contextSideLength = 844

    let store = withDependencies {
      $0.bitmapContextClient = bitmapContext
    } operation: {
      TestStore(initialState: state) {
        DrawingFeature()
      }
    }

    // No spin, so the radius is 0 and the nib sits at the center of the square.
    let center = CGPoint(x: 422, y: 422)
    try store.processMotion(.zero)
    store.expect {
      $0.needToMoveNibToNewStartLocation = false
    }
    #expect(store.nibLocation == center)
    #expect(store.points == Array(repeating: center, count: 4))

    await store.dismount()
  }

  /// The nib keeps moving while paused, so recording again must start a new stroke under it, not
  /// join it to the end of the old one.
  @Test
  func recordingAgainAfterAPauseStartsANewStroke() async throws {
    let bitmapContext = BitmapContextClient()
    _ = await bitmapContext.ensureSideLength(844, screenScale: 1)

    @Shared(.isRecording) var isRecording
    $isRecording.withLock { $0 = true }

    var state = DrawingFeature.State()
    state.viewSize = CGSize(width: 390, height: 844)
    state.contextSideLength = 844

    let store = withDependencies {
      $0.bitmapContextClient = bitmapContext
    } operation: {
      TestStore(initialState: state) {
        DrawingFeature()
      }
    }

    try store.processMotion(PadiddleDeviceMotion(rotationRateZ: 4, attitudeYaw: 0))
    store.expect {
      $0.needToMoveNibToNewStartLocation = false
    }

    $isRecording.withLock { $0 = false }
    try store.processMotion(PadiddleDeviceMotion(rotationRateZ: 4, attitudeYaw: 1))
    store.expect {
      $0.needToMoveNibToNewStartLocation = true
    }

    $isRecording.withLock { $0 = true }
    try store.processMotion(PadiddleDeviceMotion(rotationRateZ: 4, attitudeYaw: 2))
    store.expect {
      $0.needToMoveNibToNewStartLocation = false
    }
    #expect(store.points == Array(repeating: store.nibLocation, count: 4))

    await store.dismount()
  }

  /// Motion arrives every frame, so moving the nib must not touch the debug snapshot, or
  /// `_logChanges()` floods the log. `TestStore` diffs the same snapshot, so it would fail here.
  @Test
  func movingTheNibIsNotLogged() async throws {
    var state = DrawingFeature.State()
    state.viewSize = CGSize(width: 390, height: 844)
    state.contextSideLength = 844

    let store = TestStore(initialState: state) {
      DrawingFeature()
    }

    try store.processMotion(PadiddleDeviceMotion(rotationRateZ: 4, attitudeYaw: 2))
    let firstLocation = store.nibLocation
    #expect(firstLocation != .zero)

    try store.processMotion(PadiddleDeviceMotion(rotationRateZ: 5, attitudeYaw: 2.5))
    #expect(store.nibLocation != firstLocation)

    await store.dismount()
  }
}
