import ComposableArchitecture
import Models
import Synchronization
import Testing

@testable import PadiddleCore

@Suite
@MainActor
struct ToolbarFeatureTests {
  @Test
  func basics() throws {
    @Shared(.colorGenerator) var colorGenerator = .tangerine

    let clock = TestClock()
    try withExhaustivity(.none) {
      let store = withDependencies {
        $0.continuousClock = clock
      } operation: {
        TestStore(
          initialState: .init(colorGenerator: $colorGenerator)
        ) {
          ToolbarFeature(delegate: { _ in })
        }
      }

      try store.hint.start()

      store.expect {
        $0.hint.hintState = .waitToShowRecordPrompt
      }
    }
  }

  @Test
  func colorPickerCancel() {
    @Shared(.colorGenerator) var colorGenerator = .blackWidow

    let store = withDependencies {
      $0.continuousClock = ImmediateClock()
    } operation: {
      TestStore(
        initialState: .init(
          colorGenerator: $colorGenerator
        )
      ) {
        ToolbarFeature(disableHintsForTesting: true, delegate: { _ in })
      }
    }

    store.send(.colorButtonTapped) {
      $0.destination = .colorPicker(.init(currentSelection: ColorGenerator.blackWidow.id))
    }

    store.send(.destination(.colorPicker(.delegate(.cancelTapped)))) {
      $0.destination = nil
    }
  }

  @Test
  func colorPickerHoldsRecordPrompt() async {
    @Shared(.colorGenerator) var colorGenerator = .blackWidow

    let clock = TestClock()
    let store = withDependencies {
      $0.continuousClock = clock
    } operation: {
      TestStore(
        initialState: .init(
          colorGenerator: $colorGenerator
        )
      ) {
        ToolbarFeature(delegate: { _ in })
      } changes: {
        $0.hint.hintState = .waitToShowRecordPrompt
      }
    }

    await clock.advance(by: .seconds(1))
    store.send(.colorButtonTapped) {
      $0.destination = .colorPicker(.init(currentSelection: ColorGenerator.blackWidow.id))
    }

    // An unexpected `showRecordPrompt` here would fail the exhaustive store.
    await clock.advance(by: HintFeature.Design.waitForRecordTimeout * 2)
    #expect(store.hint.hintState == .waitToShowRecordPrompt)

    store.send(.destination(.colorPicker(.delegate(.cancelTapped)))) {
      $0.destination = nil
    }

    await clock.advance(by: HintFeature.Design.waitForRecordTimeout)
    await store.receive(\.hint.showRecordPrompt) {
      $0.hint.hintState = .promptForRecord
    }

    await store.dismount()
  }

  @Test
  func colorPickerPick() {
    @Shared(.colorGenerator) var colorGenerator = .monsters
    let store = withDependencies {
      $0.continuousClock = ImmediateClock()
    } operation: {
      TestStore(
        initialState: .init(
          colorGenerator: $colorGenerator
        )
      ) {
        ToolbarFeature(disableHintsForTesting: true, delegate: { _ in })
      }
    }

    store.send(.colorButtonTapped) {
      $0.destination = .colorPicker(.init(currentSelection: ColorGenerator.monsters.id))
    }

    store.send(.destination(.colorPicker(.colorPicked(.merlin)))) {
      $0.destination = nil
      $0.colorGenerator = .merlin
    }
  }

  @Test
  func eraseConfirmationAsksDelegateToErase() async {
    let eraseCount = Mutex(0)

    let store = withDependencies {
      $0.continuousClock = ImmediateClock()
    } operation: {
      TestStore(initialState: .init()) {
        ToolbarFeature(disableHintsForTesting: true, delegate: { action in
          switch action {
          case .eraseDrawing:
            eraseCount.withLock { $0 += 1 }
          }
        })
      }
    }

    store.send(.eraseButtonTapped) {
      $0.destination = .clearConfirmation(.init())
    }

    store.send(.destination(.clearConfirmation(.eraseDrawingTapped))) {
      $0.destination = nil
    }

    await store.dismount()

    #expect(eraseCount.withLock { $0 } == 1)
  }
}
