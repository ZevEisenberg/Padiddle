# Todo

Open work and open questions. Finished items move to [done.md](done.md).

## Release blockers

These must be fixed or verified before the next release:

- [Erase doesn't erase](#erase-doesnt-erase)
- [Shared image is upside down](#shared-image-is-upside-down)
- [Exercise the new hint re-triggers by hand](#exercise-the-new-hint-re-triggers-by-hand)
- [Persist the drawing across launches](#persist-the-drawing-across-launches)
- [Reduce the action-log noise the TCA 2 way](#reduce-the-action-log-noise-the-tca-2-way) (the
  `#warning` in `RootView.swift`)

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

`.disabled` already exists for the last case — it's set from `spunEnoughToHidePrompt` — but it's
in-memory per launch, not persisted.

### Decided: show the spin prompt on *every* record-without-spin

Observing real users, people don't get this app the first couple of times — that's fine, it's
esoteric, but they need a nudge. So the spin prompt should reappear **every time** the user taps
record and then doesn't spin, not just the first time per launch.

That means `spunEnoughToHidePrompt` should stop being a one-way latch to `.disabled`. The natural
shape: keep `.disabled` for the current recording only, and let `isRecordingChanged(true)` put the
state back to `.waitToShowSpinPrompt` the way it already does — i.e. drop the `.disabled` terminal
state, or make `.onTrigger(store.spunEnoughToHidePrompt)` set something that `isRecordingChanged`
clears.

Watch out for two things when doing this:

- `HintFeature`'s `spunEnoughToHidePrompt` handler currently cancels `spunEnoughToHideSpinPrompt`,
  which is the `@StoreTaskID` of the `isRecording` *observation loop* — so today the feature stops
  observing `isRecording` for good after a successful spin. That cancel has to go, or the prompt
  can never come back.
- `DeviceMotionFeature` sets `isMonitoringForSufficientSpin = false` after a successful spin and
  only restarts monitoring on the next `.start`. It needs to re-arm per recording session too.

## Reduce the action-log noise the TCA 2 way

`RootView.swift` carries a `#warning`: the old `_printChanges` printer that filtered out the noisy
per-frame `.drawing(.updateMotion)` / `.drawing(.processMotion)` actions is commented out, and
`_logChanges()` currently logs everything. TCA 2 has action/trigger/delegate/event/private
distinctions that should make most of that noise not be actions at all — redo the filtering by
moving the per-frame motion path off the action channel instead of filtering it after the fact.

## Exercise the new hint re-triggers by hand

The two new re-trigger paths are covered by reasoning, not by a test that drives real view
lifecycle:

- foregrounding the app (`RootView`, `scenePhase == .active` → `try store.toolbar.hint.start()`)
- dismissing a sheet or popover over the toolbar (`ToolbarView`, `.onChange(of: store.destination)`)

Worth running on device once to confirm the prompt actually reappears, and that it doesn't
double-fire when a sheet dismissal and a foreground happen close together.

## Revisit the TCA26 pin

`Packages/Package.swift` pins `TCA26` to `branch: "main"`, which is a moving target — the port
already had to chase one breaking change mid-stream. Switch to an exact tag once the beta publishes
one. `swift-dependencies` is on `branch: "clocks-2"` only because `TCA26` requires it; move it back to
a release when `TCA26` does.

## Erase doesn't erase

Tapping Erase and confirming leaves the drawing on screen. Seen 2026-09-22 on the Duo Padiddle
simulator (cover display, DEBUG sample replay, no folding) and on a real iPhone, with both the
sample and a real drawing. So it's not caused by the grow-only canvas work. It probably broke early
in the TCA 2 port.

The path: `ToolbarFeature` handles `.destination(.clearConfirmation(.eraseDrawingTapped))` by calling
`delegate(.eraseDrawing)` inside `store.addTask`. `RootFeature`'s delegate closure fires
`try store.drawing.erase()`, and `DrawingFeature`'s `.onTrigger(store.erase)` calls
`bitmapContext.eraseDrawing()` and pushes a new image to the layer. Find which link drops it. The
`spunSufficiently` comment in `RootView.swift` about triggers silently dropped outside an update
phase is a likely lead. Add a `RootFeatureTests` test that erases and reads the bitmap back.

**Fixed, pending a check on device.** The cause was in the view, not the reducer chain: the
confirmation dialog's Erase button sent `.eraseButtonTapped` (which just reopens the dialog) instead
of `.destination(.clearConfirmation(.eraseDrawingTapped))`. On `main` the dialog was a
`ConfirmationDialogState` that mapped its own actions, and the hand-written buttons got the wrong
one in the port. The reducer now also clears `destination` on confirm. Covered by
`RootFeatureTests.confirmingEraseClearsTheBitmap` and
`ToolbarFeatureTests.eraseConfirmationAsksDelegateToErase`. The reducer tests can't see which
action the button sends, so confirm on device that tapping Erase clears the drawing.

## Shared image is upside down

Share/export produces a vertically flipped image (seen on a real iPhone, with a real drawing).
`BitmapContextClient.renderedImageData` has the bug, and it predates the `resizability` branch.

Core Graphics' native coordinate system has its origin at the **bottom**-left, with y going up.
UIKit hides that by giving its contexts (including `UIGraphicsImageRenderer`'s) a flipped transform,
so drawing code sees top-left and y-down. `CGContext.draw(_:in:)` draws a `CGImage` in the native
orientation, so inside a UIKit context it comes out upside down. The drawing bitmap looks right on
screen because it applies its own flip (`translateBy` + `scaleBy(y: -scale)`) and its image is
shown through `CALayer.contents`, not redrawn.

The likely fix: `UIImage(cgImage: cgImage).draw(in: fullRect)` instead of
`rendererContext.cgContext.draw(cgImage, in: fullRect)`. `UIImage.draw` accounts for the flip. Add
a test that renders a known asymmetric pixel and checks where it lands.

## Persist the drawing across launches

The drawing doesn't survive a relaunch on this branch: persistence wasn't reinstated in the
rewrite. `main` saved and restored it. Until this is back, every on-device test run starts with a
blank canvas (the DEBUG test pattern, `-DebugTestPattern YES`, works around that for rotation
testing).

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

## Read release credentials from 1Password in fastlane

The `release` lane currently stops unless `FASTLANE_APPLE_APPLICATION_SPECIFIC_PASSWORD` is set in
the environment, which means copying it out of 1Password by hand each time. Instead, have the
Fastfile read credentials itself with the 1Password CLI, as ClownSchool's `fastlane/Fastfile` does:
an `op_read(reference)` helper that runs `op read op://…` with `log: false` and explains how to
install and enable `op` when it's missing. ClownSchool reads an App Store Connect API key (key ID,
issuer ID and base64 of the `.p8`) rather than an app-specific password; consider switching to that
too, since `upload_to_app_store` and `pilot` both accept an API key.
