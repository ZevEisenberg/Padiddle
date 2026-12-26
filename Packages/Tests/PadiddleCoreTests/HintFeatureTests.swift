import ComposableArchitecture
import Testing

@testable import PadiddleCore

@Suite
@MainActor
struct HintFeatureTests {
  @Test
  func allHints() async throws {
    let store = TestStore(
      initialState: HintFeature.State()
    ) {
      withDependencies {
        $0.continuousClock = ImmediateClock()
      } operation: {
        HintFeature()
      }
    }

    try store.start()

    store.expect { state in
      state.hintState = .waitToShowRecordPrompt
    }

    await store.receive(\.showRecordPrompt) {
      $0.hintState = .promptForRecord
    }

    @Shared(.isRecording) var isRecording
    $isRecording.withLock { $0 = true }

    await store.receive(\.isRecordingChanged, timeout: .seconds(1)) {
      $0.hintState = .waitToShowSpinPrompt
    }

    await store.receive(\.showSpinPrompt) {
      $0.hintState = .promptForSpin
    }

    try store.spunEnoughToHidePrompt()
    store.expect {
      $0.hintState = .disabled
    }

    await store.dismount()
  }

  @Test
  func tappedRecordBeforeRecordHint() async throws {
    let clock = TestClock()

    let store = TestStore(
      initialState: HintFeature.State()
    ) {
      withDependencies {
        $0.continuousClock = clock
      } operation: {
        HintFeature()
      }
    }

    try store.start()

    store.expect {
      $0.hintState = .waitToShowRecordPrompt
    }

    // not enough to trigger the hint
    await clock.advance(by: .seconds(1))

    @Shared(.isRecording) var isRecording
    $isRecording.withLock { $0 = true }

    await store.receive(\.isRecordingChanged, timeout: .seconds(1)) {
      $0.hintState = .waitToShowSpinPrompt
    }

    // More than enough for both hints. An unexpected `showRecordPrompt` would fail the exhaustive store.
    await clock.advance(by: .seconds(10))

    await store.receive(\.showSpinPrompt) {
      $0.hintState = .promptForSpin
    }

    try store.spunEnoughToHidePrompt()
    store.expect {
      $0.hintState = .disabled
    }

    await store.dismount()
  }

  @Test
  func spunBeforeSpinHint() async throws {
    let clock = TestClock()

    let store = TestStore(
      initialState: HintFeature.State()
    ) {
      withDependencies {
        $0.continuousClock = clock
      } operation: {
        HintFeature()
      }
    }

    try store.start()

    store.expect {
      $0.hintState = .waitToShowRecordPrompt
    }

    // not enough to trigger the hint
    await clock.advance(by: .seconds(1))

    @Shared(.isRecording) var isRecording
    $isRecording.withLock { $0 = true }

    await store.receive(\.isRecordingChanged, timeout: .seconds(1)) {
      $0.hintState = .waitToShowSpinPrompt
    }

    // not enough to trigger the hint
    await clock.advance(by: .seconds(1))

    try store.spunEnoughToHidePrompt()
    store.expect {
      $0.hintState = .disabled
    }

    // An unexpected `showSpinPrompt` here would fail the exhaustive store.
    await clock.advance(by: HintFeature.Design.waitForSpinTimeout * 2)
    #expect(store.hintState == .disabled)

    await store.dismount()
  }

  @Test
  func stoppedRecordingWhileSpinHintIsVisible() async throws {
    let store = TestStore(
      initialState: HintFeature.State()
    ) {
      withDependencies {
        $0.continuousClock = ImmediateClock()
      } operation: {
        HintFeature()
      }
    }

    try store.start()

    store.expect {
      $0.hintState = .waitToShowRecordPrompt
    }

    await store.receive(\.showRecordPrompt) {
      $0.hintState = .promptForRecord
    }

    @Shared(.isRecording) var isRecording
    $isRecording.withLock { $0 = true }

    await store.receive(\.isRecordingChanged, timeout: .seconds(1)) {
      $0.hintState = .waitToShowSpinPrompt
    }

    await store.receive(\.showSpinPrompt) {
      $0.hintState = .promptForSpin
    }

    $isRecording.withLock { $0 = false }

    await store.receive(\.isRecordingChanged, timeout: .seconds(1)) {
      $0.hintState = .waitToShowSpinPrompt
    }

    await store.dismount()
  }
}
