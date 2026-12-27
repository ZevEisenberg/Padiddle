# Todo

Open work and open questions. Finished items move to [done.md](done.md).

## Tag the 3.1 release once Apple approves it

The 3.1 build was uploaded on 2026-12-27. When it's approved, tag these commits `3.1`, whatever has
landed on `main` since, and push the tags. Earlier release tags are lightweight.

- Padiddle: `86ee4b7cab6e3a67f57fec65e874dc0238dc7fe0`
- `padiddle-metadata`: `109ec4e49f8149504e5f5a8e4f98e0527c770f5c`

If Apple rejects this build and another one ships, tag the commits that one was built from instead.

## Keep the full fastlane log of every run

fastlane's console output is only in the terminal, so once that's gone there's no way to look into an
error from a finished run, such as a 503 during an App Store upload. `fastlane/report.xml` has only
step names and timings, and the logs in `~/Library/Logs` cover only the Xcode steps. Save the whole
output of each run to a git-ignored file, one per run with the date and lane in its name, so Claude
can read it afterward. Make sure it works for failed runs too, and that no secrets end up in it.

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
