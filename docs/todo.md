# Todo

Open work and open questions. Finished items move to [done.md](done.md).

## Re-prompt on resume after a completed recording

Once the user has recorded and stopped, `HintFeature.State.hintState` is `.waitToShowSpinPrompt`,
and the guard in `.onTrigger(store.start)` only restarts the countdown from `.waitToShowRecordPrompt`.
So foregrounding the app, or dismissing a sheet, will **not** bring the record prompt back for
someone who used the app earlier and is returning cold.

This matches the behavior on `main`, so it was preserved deliberately during the TCA 2 port rather
than changed silently. But the app is unintuitive enough that a returning user probably does need
reminding again — "first tap the spin button, then spin your device."

Open question: what should reset it? Options, roughly in order of how much they change:

- Let `start` also restart from `.waitToShowSpinPrompt` (one-line change to the guard) — but that
  re-prompts on every sheet dismissal too, which is probably too chatty.
- Reset to `.waitToShowRecordPrompt` only on foreground, and only after some gap (say, the app was
  backgrounded for more than a few minutes).
- Persist "this user has seen the prompts and spun successfully" and stop reminding entirely once
  they've demonstrated they understand.

`.disabled` isn't enough for the last case: it's in memory, and only lasts until recording next starts
or stops.

## Revisit the TCA26 pin

`Packages/Package.swift` pins `TCA26` to `branch: "main"`, which is a moving target — the port
already had to chase one breaking change mid-stream. Switch to an exact tag once the beta publishes
one. `swift-dependencies` is on `branch: "clocks-2"` only because `TCA26` requires it; move it back to
a release when `TCA26` does.

## `TestStore.receive` spins forever after an earlier `receive` times out

When a `receive` in a test times out, the next `receive` in that test can busy-loop inside
`TestCore.receive` at about 98% CPU instead of failing, so one failing test looks like a hung run.
Seen with `HintFeatureTests` on the TCA 2 beta, only ever after a failure. Next step: a minimal repro
project, to file upstream.

## Is `Observations` the right way to watch shared state from a feature?

`HintFeature` watches `.isRecording` with `Observations { @MainActor in isRecording }` and
`dropFirst()`. Before the closure was `@MainActor`, its first read could lose a race with a change,
which then got dropped as if it were the initial value. Find out whether this is the canonical
approach, assuming we want to avoid Combine, or whether Sharing or TCA 2 offers something better.

Possible leads for either item, not yet looked into:

- https://github.com/pointfreeco/swift-sharing/issues/243
- https://github.com/pointfreeco/swift-sharing/pull/232
- https://github.com/pointfreeco/swift-sharing/discussions/194

## Drawing turns 90° when moving between the Duo's inner and cover displays (minor)

Folding or unfolding the Duo turns the drawing 90° relative to the hardware. Probably because the
inner display is landscape-shaped (scene 951×669) while the cover is portrait-shaped (466×678), so
the same physical hold maps to different interface orientations on the two displays. Rotation within
either display is fine. Decide whether the drawing should stay put through a fold, and if so,
counter-rotate by the difference in the two displays' natural orientations.

## Use Display P3 colors in some presets

Some `ColorGenerator` presets could use Display P3 for more saturated colors on screens that
support it. Things to work out: which presets benefit, whether `ColorGenerator` builds its colors in
a way that can express P3 (for example, extended-range components), and whether the drawing bitmap
(`CGColorSpaceCreateDeviceRGB()`, 8 bits per component) and the PNG export need a P3 color space
too, or the extra range is clamped away.
