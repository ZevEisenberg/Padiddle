import ComposableArchitecture
import CoreGraphics.CGBase
import Foundation
import Models
import Synchronization
import Testing
import UIKit

@testable import PadiddleCore

@Suite
@MainActor
struct RootFeatureTests {
  @Test
  func appLifecycle() async {
    var startMotionUpdatesCallCount = 0
    var stopMotionUpdatesCallCount = 0

    // Not `ImmediateClock`: since Clocks 2.0 its `sleep` never suspends, so the spin-monitoring
    // timer started by `.deviceMotion(.start)` would spin forever on the main actor.
    let clock = TestClock()
    let store = withDependencies {
      $0.continuousClock = clock
      $0.deviceMotionClient.startMotionUpdates = {
        startMotionUpdatesCallCount += 1
      }
      $0.deviceMotionClient.stopMotionUpdates = {
        stopMotionUpdatesCallCount += 1
      }
    } operation: {
      TestStore(initialState: RootFeature.State()) {
        RootFeature()
      } changes: {
        // Mounting the toolbar starts the hint reminder.
        $0.toolbar.hint.hintState = .waitToShowRecordPrompt
      }
    }

    store.send(
      .screenChanged(
        ScreenMetrics(
          size: CGSize(width: 100, height: 100),
          scale: 2
        )
      )
    ) {
      $0.screenMetrics = ScreenMetrics(size: CGSize(width: 100, height: 100), scale: 2)
      $0.drawing.contextSideLength = 100
      $0.drawing.viewSize = CGSize(width: 100, height: 100)
    }

    // Configuring the bitmap context is async, so `.start` can take a moment to land.
    await store.receive(\.deviceMotion.start, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = true
    }

    #expect(startMotionUpdatesCallCount == 1)

    await clock.advance(by: HintFeature.Design.waitForRecordTimeout)
    await store.receive(\.toolbar.hint.showRecordPrompt) {
      $0.toolbar.hint.hintState = .promptForRecord
    }

    store.send(.scenePhaseChanged(.inactive))

    await store.receive(\.deviceMotion.stop) {
      $0.deviceMotion.isMonitoringForSufficientSpin = false
    }

    #expect(stopMotionUpdatesCallCount == 1)

    await store.dismount()
  }

  /// Moving to a smaller screen (e.g. folding the iPhone Duo) must not shrink the bitmap, or the
  /// drawing would be erased. The spiral still follows the current screen through `viewSize`.
  @Test
  func smallerScreenKeepsTheLargerBitmap() async {
    let bitmapContext = BitmapContextClient()

    let store = withDependencies {
      $0.continuousClock = TestClock()
      $0.bitmapContextClient = bitmapContext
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

    let inner = ScreenMetrics(size: CGSize(width: 951, height: 669), scale: 1)
    store.send(.screenChanged(inner)) {
      $0.screenMetrics = inner
      $0.drawing.contextSideLength = 951
      $0.drawing.viewSize = inner.size
    }

    await store.receive(\.deviceMotion.start, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = true
    }

    let cover = ScreenMetrics(size: CGSize(width: 466, height: 678), scale: 1)
    store.send(.screenChanged(cover)) {
      $0.screenMetrics = cover
      $0.drawing.viewSize = cover.size
    }

    await store.receive(\.deviceMotion.start, timeout: .seconds(1))

    #expect(await bitmapContext.contextSideLength == 951)

    // tear down
    store.send(.scenePhaseChanged(.inactive))

    await store.receive(\.deviceMotion.stop) {
      $0.deviceMotion.isMonitoringForSufficientSpin = false
    }

    await store.dismount()
  }

  /// Confirming Erase in the toolbar clears the bitmap: toolbar delegate → root → drawing trigger.
  @Test
  func confirmingEraseClearsTheBitmap() async {
    let bitmapContext = BitmapContextClient()

    let store = withDependencies {
      $0.continuousClock = TestClock()
      $0.bitmapContextClient = bitmapContext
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

    let metrics = ScreenMetrics(size: CGSize(width: 10, height: 10), scale: 2)
    store.send(.screenChanged(metrics)) {
      $0.screenMetrics = metrics
      $0.drawing.contextSideLength = 10
      $0.drawing.viewSize = metrics.size
    }

    await store.receive(\.deviceMotion.start, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = true
    }

    // Paint the whole bitmap, corners included, so a partial erase would show.
    await bitmapContext.contextOperation { context in
      context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
      context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
    }
    #expect(await bitmapContext.alpha(x: 0, y: 0) == 255)
    #expect(await bitmapContext.alpha(x: 19, y: 19) == 255)

    store.send(.toolbar(.eraseButtonTapped)) {
      $0.toolbar.destination = .clearConfirmation(.init())
    }

    store.send(.toolbar(.destination(.clearConfirmation(.eraseDrawingTapped)))) {
      $0.toolbar.destination = nil
    }

    // tear down, which also lets the erase task finish
    store.send(.scenePhaseChanged(.inactive))

    await store.receive(\.deviceMotion.stop) {
      $0.deviceMotion.isMonitoringForSufficientSpin = false
    }

    await store.dismount()

    #expect(await bitmapContext.alpha(x: 0, y: 0) == 0)
    #expect(await bitmapContext.alpha(x: 10, y: 10) == 0)
    #expect(await bitmapContext.alpha(x: 19, y: 19) == 0)
  }

  /// A repeated report of the same screen must not reconfigure the bitmap or restart motion.
  @Test
  func sameScreenTwiceIsIgnored() async {
    var startMotionUpdatesCallCount = 0

    let store = withDependencies {
      $0.continuousClock = TestClock()
      $0.deviceMotionClient.startMotionUpdates = {
        startMotionUpdatesCallCount += 1
      }
      $0.deviceMotionClient.stopMotionUpdates = {}
    } operation: {
      TestStore(initialState: RootFeature.State()) {
        RootFeature()
      } changes: {
        // Mounting the toolbar starts the hint reminder.
        $0.toolbar.hint.hintState = .waitToShowRecordPrompt
      }
    }

    let metrics = ScreenMetrics(size: CGSize(width: 100, height: 100), scale: 2)
    store.send(.screenChanged(metrics)) {
      $0.screenMetrics = metrics
      $0.drawing.contextSideLength = 100
      $0.drawing.viewSize = CGSize(width: 100, height: 100)
    }

    await store.receive(\.deviceMotion.start, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = true
    }

    store.send(.screenChanged(metrics))

    // tear down. An extra `.start` from the duplicate would be received before this `.stop`.
    store.send(.scenePhaseChanged(.inactive))

    await store.receive(\.deviceMotion.stop) {
      $0.deviceMotion.isMonitoringForSufficientSpin = false
    }

    #expect(startMotionUpdatesCallCount == 1)

    await store.dismount()
  }

  /// The toolbar's share renderer needs the orientation the canvas is counter-rotated against.
  @Test
  func interfaceOrientationReachesToolbar() async {
    let store = withDependencies {
      $0.continuousClock = TestClock()
    } operation: {
      TestStore(initialState: RootFeature.State()) {
        RootFeature()
      } changes: {
        // Mounting the toolbar starts the hint reminder.
        $0.toolbar.hint.hintState = .waitToShowRecordPrompt
      }
    }

    store.send(.interfaceOrientationChanged(.landscapeLeft)) {
      $0.toolbar.interfaceOrientation = .landscapeLeft
    }

    await store.dismount()
  }

  @Test
  func stopRecordingBeforeSpinPromptShows() async {
    var startMotionUpdatesCallCount = 0
    var stopMotionUpdatesCallCount = 0

    let clock = TestClock()

    let store = withDependencies {
      $0.continuousClock = clock
      $0.deviceMotionClient.startMotionUpdates = {
        startMotionUpdatesCallCount += 1
      }
      $0.deviceMotionClient.stopMotionUpdates = {
        stopMotionUpdatesCallCount += 1
      }
    } operation: {
      TestStore(initialState: RootFeature.State()) {
        RootFeature()
      } changes: {
        // Mounting the toolbar starts the hint reminder.
        $0.toolbar.hint.hintState = .waitToShowRecordPrompt
      }
    }

    store.send(
      .screenChanged(
        ScreenMetrics(
          size: CGSize(width: 100, height: 100),
          scale: 2
        )
      )
    ) {
      $0.screenMetrics = ScreenMetrics(size: CGSize(width: 100, height: 100), scale: 2)
      $0.drawing.contextSideLength = 100
      $0.drawing.viewSize = CGSize(width: 100, height: 100)
    }

    await store.receive(\.deviceMotion.start) {
      $0.deviceMotion.isMonitoringForSufficientSpin = true
    }

    #expect(startMotionUpdatesCallCount == 1)

    store.send(.toolbar(.recordButtonTapped)) {
      $0.toolbar.isRecording = true
    }

    await store.receive(\.toolbar.hint.isRecordingChanged) {
      $0.toolbar.hint.hintState = .waitToShowSpinPrompt
    }
    await store.receive(\.deviceMotion.recordingStarted, timeout: .seconds(1))

    await clock.advance(by: .seconds(2)) // not enough for prompt to show

    store.send(.toolbar(.recordButtonTapped)) {
      $0.toolbar.isRecording = false
    }

    await store.receive(\.toolbar.hint.isRecordingChanged)

    await clock.advance(by: .seconds(2)) // enough time for prompt to show if it were going to

    // n.b. I never actually got this test to fail, but I fixed the issue it was supposed to test, and who knows, maybe it'll catch it or some other regression if it crops up again
    #expect(store.toolbar.hint.hintState == .waitToShowSpinPrompt)

    // tear down
    store.send(.scenePhaseChanged(.inactive))

    await store.receive(\.deviceMotion.stop) {
      $0.deviceMotion.isMonitoringForSufficientSpin = false
    }

    #expect(stopMotionUpdatesCallCount == 1)

    await store.dismount()
  }

  @Test
  func spinningHidesSpinPrompt() async {
    let clock = TestClock()
    let motionToGet = Mutex<PadiddleDeviceMotion?>(.zero)

    let store = withDependencies {
      $0.continuousClock = clock
      $0.deviceMotionClient.startMotionUpdates = {}
      $0.deviceMotionClient.stopMotionUpdates = {}
      $0.deviceMotionClient.deviceMotion = { motionToGet.withLock { $0 } }
    } operation: {
      TestStore(initialState: RootFeature.State()) {
        RootFeature()
      } changes: {
        // Mounting the toolbar starts the hint reminder.
        $0.toolbar.hint.hintState = .waitToShowRecordPrompt
      }
    }

    store.send(
      .screenChanged(
        ScreenMetrics(
          size: CGSize(width: 100, height: 100),
          scale: 2
        )
      )
    ) {
      $0.screenMetrics = ScreenMetrics(size: CGSize(width: 100, height: 100), scale: 2)
      $0.drawing.contextSideLength = 100
      $0.drawing.viewSize = CGSize(width: 100, height: 100)
    }

    // Configuring the bitmap context is async, so `.start` can take a moment to land.
    await store.receive(\.deviceMotion.start, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = true
    }

    store.send(.toolbar(.recordButtonTapped)) {
      $0.toolbar.isRecording = true
    }

    await store.receive(\.toolbar.hint.isRecordingChanged) {
      $0.toolbar.hint.hintState = .waitToShowSpinPrompt
    }
    await store.receive(\.deviceMotion.recordingStarted, timeout: .seconds(1))

    await clock.advance(by: HintFeature.Design.waitForSpinTimeout)

    await store.receive(\.toolbar.hint.showSpinPrompt) {
      $0.toolbar.hint.hintState = .promptForSpin
    }

    // The user finally spins the device.
    motionToGet.withLock { $0 = PadiddleDeviceMotion(rotationRateZ: 4, attitudeYaw: 2) }

    await clock.advance(by: .seconds(1.0 / 60))

    store.expect {
      $0.deviceMotion.isMonitoringForSufficientSpin = false
      $0.toolbar.hint.hintState = .disabled
    }

    // tear down
    store.send(.scenePhaseChanged(.inactive)) {
      $0.toolbar.isRecording = false
    }

    await store.receive(\.deviceMotion.stop)
    await store.receive(\.toolbar.hint.isRecordingChanged, timeout: .seconds(1)) {
      $0.toolbar.hint.hintState = .waitToShowSpinPrompt
    }

    await store.dismount()
  }

  /// Someone who has recorded before is reminded how to start only after a long enough absence.
  ///
  /// Serialized because a test's cases share one in-memory `isRecording`.
  @Test(.serialized, arguments: [
    (timeAway: HintFeature.Design.timeAwayBeforeRemindingAgain - .seconds(1), remindsAgain: false),
    (timeAway: HintFeature.Design.timeAwayBeforeRemindingAgain, remindsAgain: true),
  ])
  func recordPromptAfterTimeAway(timeAway: Duration, remindsAgain: Bool) async {
    let clock = TestClock()
    let leftAt = Date(timeIntervalSinceReferenceDate: 0)
    let now = Mutex(leftAt)

    let store = withDependencies {
      $0.continuousClock = clock
      $0.date = DateGenerator { now.withLock { $0 } }
      $0.deviceMotionClient.startMotionUpdates = {}
      $0.deviceMotionClient.stopMotionUpdates = {}
      $0.deviceMotionClient.deviceMotion = { nil }
    } operation: {
      TestStore(initialState: RootFeature.State()) {
        RootFeature()
      } changes: {
        // Mounting the toolbar starts the hint reminder.
        $0.toolbar.hint.hintState = .waitToShowRecordPrompt
      }
    }

    store.send(.toolbar(.recordButtonTapped)) {
      $0.toolbar.isRecording = true
    }
    await store.receive(\.toolbar.hint.isRecordingChanged, timeout: .seconds(1)) {
      $0.toolbar.hint.hintState = .waitToShowSpinPrompt
    }
    await store.receive(\.deviceMotion.recordingStarted, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = true
    }
    store.send(.toolbar(.recordButtonTapped)) {
      $0.toolbar.isRecording = false
    }
    await store.receive(\.toolbar.hint.isRecordingChanged, timeout: .seconds(1))

    store.send(.scenePhaseChanged(.background)) {
      $0.toolbar.hint.backgroundedAt = leftAt
    }
    await store.receive(\.deviceMotion.stop, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = false
    }

    now.withLock { $0 = leftAt.addingTimeInterval(timeAway / .seconds(1)) }

    // Returning passes through `.inactive`, which must not lose track of the time away.
    store.send(.scenePhaseChanged(.inactive))
    await store.receive(\.deviceMotion.stop, timeout: .seconds(1))
    store.send(.scenePhaseChanged(.active)) {
      $0.toolbar.hint.backgroundedAt = nil
      if remindsAgain {
        $0.toolbar.hint.hintState = .waitToShowRecordPrompt
      }
    }
    await store.receive(\.deviceMotion.start, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = true
    }

    // When not reminding, an unexpected `showRecordPrompt` would fail the exhaustive store.
    await clock.advance(by: HintFeature.Design.waitForRecordTimeout)
    if remindsAgain {
      await store.receive(\.toolbar.hint.showRecordPrompt, timeout: .seconds(1)) {
        $0.toolbar.hint.hintState = .promptForRecord
      }
    }

    // tear down
    store.send(.scenePhaseChanged(.inactive))
    await store.receive(\.deviceMotion.stop, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = false
    }

    await store.dismount()
  }

  /// Spinning only hides the prompt for the current recording. The next one watches afresh, from
  /// whichever way the device is then facing.
  @Test
  func spinPromptReturnsOnNextRecording() async {
    let clock = TestClock()
    let motionToGet = Mutex<PadiddleDeviceMotion?>(.zero)

    let store = withDependencies {
      $0.continuousClock = clock
      $0.deviceMotionClient.startMotionUpdates = {}
      $0.deviceMotionClient.stopMotionUpdates = {}
      $0.deviceMotionClient.deviceMotion = { motionToGet.withLock { $0 } }
    } operation: {
      TestStore(initialState: RootFeature.State()) {
        RootFeature()
      } changes: {
        // Mounting the toolbar starts the hint reminder.
        $0.toolbar.hint.hintState = .waitToShowRecordPrompt
      }
    }

    store.send(
      .screenChanged(
        ScreenMetrics(
          size: CGSize(width: 100, height: 100),
          scale: 2
        )
      )
    ) {
      $0.screenMetrics = ScreenMetrics(size: CGSize(width: 100, height: 100), scale: 2)
      $0.drawing.contextSideLength = 100
      $0.drawing.viewSize = CGSize(width: 100, height: 100)
    }

    // Configuring the bitmap context is async, so `.start` can take a moment to land.
    await store.receive(\.deviceMotion.start, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = true
    }

    store.send(.toolbar(.recordButtonTapped)) {
      $0.toolbar.isRecording = true
    }

    await store.receive(\.toolbar.hint.isRecordingChanged) {
      $0.toolbar.hint.hintState = .waitToShowSpinPrompt
    }
    await store.receive(\.deviceMotion.recordingStarted, timeout: .seconds(1))

    await clock.advance(by: HintFeature.Design.waitForSpinTimeout)

    await store.receive(\.toolbar.hint.showSpinPrompt) {
      $0.toolbar.hint.hintState = .promptForSpin
    }

    // The user finally spins the device.
    motionToGet.withLock { $0 = PadiddleDeviceMotion(rotationRateZ: 4, attitudeYaw: 2) }

    await clock.advance(by: .seconds(1.0 / 60))

    store.expect {
      $0.deviceMotion.isMonitoringForSufficientSpin = false
      $0.toolbar.hint.hintState = .disabled
    }

    // The device comes to rest facing away from where it started.
    motionToGet.withLock { $0 = PadiddleDeviceMotion(rotationRateZ: 0, attitudeYaw: 3) }

    store.send(.toolbar(.recordButtonTapped)) {
      $0.toolbar.isRecording = false
    }
    await store.receive(\.toolbar.hint.isRecordingChanged, timeout: .seconds(1)) {
      $0.toolbar.hint.hintState = .waitToShowSpinPrompt
    }

    store.send(.toolbar(.recordButtonTapped)) {
      $0.toolbar.isRecording = true
    }
    await store.receive(\.toolbar.hint.isRecordingChanged, timeout: .seconds(1))
    await store.receive(\.deviceMotion.recordingStarted, timeout: .seconds(1)) {
      $0.deviceMotion.isMonitoringForSufficientSpin = true
    }

    await clock.advance(by: HintFeature.Design.waitForSpinTimeout)
    await store.receive(\.toolbar.hint.showSpinPrompt) {
      $0.toolbar.hint.hintState = .promptForSpin
    }

    // Spinning hides it again.
    motionToGet.withLock { $0 = PadiddleDeviceMotion(rotationRateZ: 4, attitudeYaw: 3) }
    await clock.advance(by: .seconds(1.0 / 60))
    store.expect {
      $0.deviceMotion.isMonitoringForSufficientSpin = false
      $0.toolbar.hint.hintState = .disabled
    }

    // tear down
    store.send(.scenePhaseChanged(.inactive)) {
      $0.toolbar.isRecording = false
    }

    await store.receive(\.deviceMotion.stop)
    await store.receive(\.toolbar.hint.isRecordingChanged, timeout: .seconds(1)) {
      $0.toolbar.hint.hintState = .waitToShowSpinPrompt
    }

    await store.dismount()
  }
}
