import ComposableArchitecture
import Foundation
import SwiftUI
import Utilities

@Feature
struct HintFeature {
  struct State {
    @Trigger var pause
    @Trigger var spunEnoughToHidePrompt
    @Trigger var start

    /// Screenshot runs start out `disabled`, so a slow one can't catch the record prompt.
    var hintState: HintState = UserDefaults.standard.bool(forKey: "FASTLANE_SNAPSHOT") ? .disabled : .initial

    /// When the app went to the background, or `nil` while it is in the foreground.
    var backgroundedAt: Date?

    enum HintState {
      case initial
      case waitToShowRecordPrompt
      case promptForRecord
      case waitToShowSpinPrompt
      case promptForSpin
      /// The user has spun enough to not need a prompt, until `isRecording` next changes.
      case disabled
    }

    mutating func enteredBackground(at date: Date) {
      backgroundedAt = backgroundedAt ?? date
    }

    /// Someone returning after a while may have forgotten how to start, so let the next `start` remind
    /// them even if they have recorded before.
    mutating func becameActive(at date: Date) {
      guard let backgroundedAt else {
        return
      }
      self.backgroundedAt = nil

      let timeAway: Duration = .seconds(date.timeIntervalSince(backgroundedAt))
      if hintState == .waitToShowSpinPrompt, timeAway >= Design.timeAwayBeforeRemindingAgain {
        hintState = .waitToShowRecordPrompt
      }
    }
  }

  @CasePathable
  enum Action: Hashable {
    case isRecordingChanged(Bool)

    case showRecordPrompt
    case showSpinPrompt
  }

  enum Design {
    static let timeAwayBeforeRemindingAgain: Duration = .seconds(5 * 60)
    static let waitForRecordTimeout: Duration = .seconds(5)
    static let waitForSpinTimeout: Duration = .seconds(3)
  }

  @Dependency(\DependencyValues.continuousClock) private var clock

  @StoreTaskID var waitToShowRecordPrompt
  @StoreTaskID var waitToShowSpinPrompt

  var body: some FeatureProtocol<State, Action> {
    Update { state, action in
      switch action {
      case .isRecordingChanged(let isRecording):
        /// When isRecording changes, we always revert to `waitToShowSpinPrompt`.
        /// Reasoning:
        /// - If `isRecording` changes to `true`, we wait to see if the user spins, and if they don’t, we show the prompt.
        /// - If `isRecording` changes to `false`, we want to:
        ///  - Hide the spin prompt if it happened to be visible.
        ///  - Cancel any pending spin prompt so it doesn’t show when we are not recording.
        ///  - _Not_ set the state to `disabled`, because the next time they start recording, we still want to be able to show the spin prompt if they don’t understand how spinning works.
        state.hintState = .waitToShowSpinPrompt

        store.addTask {
          waitToShowRecordPrompt.cancel()
          waitToShowSpinPrompt.cancel()
        }

        if isRecording {
          store.addTask(id: waitToShowSpinPrompt) {
            try await clock.sleep(for: Design.waitForSpinTimeout)
            try withAnimation {
              _ = try store.send(.showSpinPrompt)
            }
          }
        }

      case .showRecordPrompt:
        state.hintState = .promptForRecord

      case .showSpinPrompt:
        #if DEBUG
        @SharedReader(.isRecording) var isRecording
        precondition(isRecording, "we should never show the spin prompt when we are not recording")
        #endif
        state.hintState = .promptForSpin
      }
    }
    .onMount { _ in
      // Observing `isRecording` is scoped to the feature's lifetime, not to the reminder, so that
      // re-triggering `start` can't stack up duplicate observation loops.
      @SharedReader(.isRecording) var isRecording
      // Without `@MainActor`, the first read happens on a background thread. A change that beats it
      // is mistaken for the initial value and dropped.
      let obs = Observations { @MainActor in isRecording }

      store.addTask {
        for await value in obs.dropFirst() {
          try store.send(.isRecordingChanged(value))
        }
      }
    }
    .onTrigger(store.start) { state in
      if state.hintState == .initial {
        state.hintState = .waitToShowRecordPrompt
      }
      guard state.hintState == .waitToShowRecordPrompt else {
        return
      }

      // Restart the countdown from zero each time we're asked to remind the user.
      store.addTask { waitToShowRecordPrompt.cancel() }
      store.addTask(id: waitToShowRecordPrompt) {
        try await clock.sleep(for: Design.waitForRecordTimeout)
        try withAnimation(.spring) {
          _ = try store.send(.showRecordPrompt)
        }
      }
    }
    .onTrigger(store.pause) { _ in
      // `hintState` stays at `.waitToShowRecordPrompt`, so the next `start` restarts the countdown.
      store.addTask { waitToShowRecordPrompt.cancel() }
    }
    .onTrigger(store.spunEnoughToHidePrompt) { state in
      state.hintState = .disabled

      store.addTask {
        waitToShowRecordPrompt.cancel()
        waitToShowSpinPrompt.cancel()
      }
    }
  }
}
