# Done

Finished work worth remembering — mostly findings from the TCA 2 port that aren't recoverable from
the diff. Open items live in [todo.md](todo.md).

## TCA 2 port (branch `tca2`)

Ported the app from TCA 1.x to TCA 2.0 (the `TCA26` package). The mechanical parts are visible in
the diff; these are the things that cost time to work out.

### Dependency graph

`xctest-dynamic-overlay` and `swift-issue-reporting` are **separate repos with separate HEADs** that
both vend an `IssueReporting` module. Mixing them produces
`Compilation search paths unable to resolve module dependency: 'IssueReportingPackageSupport'`,
because that module exists only in the old repo. Fixed by moving everything onto
`swift-issue-reporting` and updating `TCA26` to a `main` that had already dropped the old one.

Xcode will not re-resolve on its own after this kind of change — builds no-op in under a second and
`workspace-state.json` stays untouched. File ▸ Packages ▸ Update to Latest Package Versions is what
actually shakes it loose, and reopening the project clears the stale in-memory package graph that
produces phantom errors about files and products that no longer exist.

### Store tasks

- `someID.cancel()` traps if called synchronously from a feature body
  (`Can't cancel a store task synchronously from a feature body`). It must be deferred into
  `store.addTask { someID.cancel() }`. This diagnostic predates the version bump — it is not a
  regression from updating packages.
- `store.addTask(id:)` **accumulates** tasks under that id; there is no implicit cancel-in-flight.
  `cancel()` cancels every task attached to the id. To emulate 1.x's `cancelInFlight: true`, cancel
  in a deferred task immediately before starting the new one.

### `onMount` is not `onTask`

`main`'s `ToolbarView` started the hint flow from `.task { await store.send(.onTask).finish() }`,
which is scoped to **view visibility**. The port uses `.onMount`, which is scoped to **feature
lifetime**. TCA 2's lifecycle docs are explicit: "If another feature is presented on top of a
feature that uses `onMount`, the `onMount` is not invoked again when the new feature is dismissed."

Two consequences, both handled:

- The hint prompt no longer returned after a sheet or popover was dismissed. `ToolbarView` now
  re-triggers on `.onChange(of: store.destination)` when the destination goes non-nil → nil.
- `main`'s `RootFeatureTests` never saw any hint activity, because a `TestStore` has no view and
  therefore never ran the `.task`. Under `.onMount` the hint flow runs in tests, so both tests had
  to be rewritten around it.

While here, added a genuinely new behavior: foregrounding the app also re-triggers the hint
(`RootView`, `scenePhase == .active`). See [todo.md](todo.md) for the case it still doesn't cover.

### `isPresented` does not mean what the old guard assumed

`DeviceMotionFeature` carried `guard store.isPresented else { return }` at the top of `.start`. In
TCA 2, `_Core.isPresented` is `eventHandlers.hasHandler(for: DismissEventKey.self)` — it is the
equivalent of SwiftUI's `@Environment(\.isPresented)`, answering "am I presented by someone?", not
"is something covering me?". A root feature is never presented, so the guard was permanently false
and would have stopped motion updates in the shipping app, not just in tests. Removed.

`Tests/PadiddleCoreTests/Helpers/TestWrapper.swift` was built on the same misreading — its doc
comment claimed features "will only report `isPresented == true` if they are wrapped in another
feature," but a plain `Scope` installs no `DismissEventKey` handler, so wrapping changed nothing.
Deleted, and its two users converted to plain `TestStore(initialState:)`.

### Testing mount-time state

A feature that mutates state in `.onMount` needs the `TestStore(initialState:feature:changes:)`
overload — its closure is documented as "responsible for asserting against any initial mutations
made by the feature at mount time." Nothing else works: mount changes are attributed to the
construction site, so a `store.expect { }` after construction reports "State changes expected, but
none occurred" while the construction line separately flags the unasserted change.

This isn't in the docs — `TestingFeatures.md` is an empty stub, and TCA 2's own `OnMountTests` only
ever start tasks in `onMount`, never mutate state, so there's no example of it anywhere.

Tests that rely on lifetime-scoped tasks should end with `await store.dismount()`.

### The root store must be `@State`

`main` held the root store as a plain stored property — `let store = StoreOf<RootFeature>(...)` — on
`RootView`, and that survived 1.x fine. Under TCA 2 it makes the app loop forever on launch:
`RootView.init` ran ~60×/second, and because the store is a stored-property initializer, every one
of those inits built a **brand-new root store with fresh `.init()` state**. The evidence in the log
was a `RootFeature.toolbar: mount` / `dismount` pair every frame, where each dismount snapshot read
`hintState: .waitToShowRecordPrompt` (written by `.onMount`) and the very next mount snapshot read
`hintState: .initial` — state that has no business resetting unless the whole store is new.

It is self-feeding: the new store's `.onMount` writes state, that invalidates the view, SwiftUI
rebuilds `RootView`, which builds another store. Fix is `@State private var store = ...`, which is
what every store in TCA 2's own `Examples/` uses.

### Where to actually learn this

TCA 2 has no published documentation. In descending order of usefulness:
`Documentation.docc/Articles/FeatureFundamentals/FeatureFundamentals-Lifecycle.md` (solid),
`-StoreTaskManagement.md` (several sections still say "TODO: todo"), the repo's own test suite, and
the pull requests — #204 (which gated hooks off on test cores), #202, #186, #185.

## iPhone Duo book mode: toolbar on its own page

On a folded Duo, the toolbar moves onto the right-hand page while the drawing runs unbroken across
the whole inner display. This is `ArrangementView` (iOS 27.1) doing the work; the code that opts in
is a few lines in `RootView.arrangedContent`. These are the things that cost time to work out.

### The fold APIs are in SwiftUICore, not SwiftUI

`ArrangementView`, `OverlayArrangementViewStyle`, `ReservedRegion` and `DeviceHinge` all live in
**SwiftUICore**. Grepping `SwiftUI.framework`'s swiftinterface finds none of them and produces a
confident, wrong conclusion that the whole area is UIKit-only. It isn't: no `UIHostingController`
restructuring is needed.

The one genuine gap is `UITraitCollection.verticalBarEdge`, which has no SwiftUI equivalent and
needs a `UITraitBridgedEnvironmentKey` to cross over. Its `write(to:)` is a no-op, since the trait
is read-only. The protocol requirement is `inout any UIMutableTraits` — `some` does not satisfy it.

`DeviceHinge` has **no** environment key, only `View.onHingeChange(_:)`. The pose is available more
cheaply as `isActive` on `reservedRegions(kind: .division)`, which is what the spike measured with.

### In an overlay arrangement, the primary is the foreground

Not the other way round. With the canvas as primary the toolbar is invisible *and* untappable,
because the opaque canvas covers it and swallows its touches. Two independent confirmations: the
Tech Talk swaps primary and secondary when moving from `.split` to `.overlay`, and
`@Environment(\.overlayArrangementZIndex)` reports 1 for primary against 0 for secondary.

The same environment value doubles as a pose readout: `1 / 0` means the children are stacked, and
`0 / 0` means the system has split them one per page.

### The canvas can't be an arrangement child

An arrangement sizes and positions each child **within a single page**. The drawing takes its
square from whatever box it is laid out in, so as the secondary it came out one page wide and
centered on that page — 669pt at x 228 instead of 951pt centered on the display. The visible symptom
was a debug drawing that appeared only on the left page and a double-tap that only worked there.

It is not clipping. The arrangement does not forbid its children from crossing the fold; the
drawing simply never reached that far. So the canvas hangs off `.background` on the
`ArrangementView`, spanning the whole display, and the secondary is a `Color.clear` placeholder
whose only job is to occupy the page the toolbar vacated. An empty secondary is enough — the
arrangement still displaces the toolbar.

For the same reason `DrawingFeature.viewSize` no longer comes from `DrawingView`'s own
`GeometryProxy`. It is set from `ScreenMetrics` in `RootFeature`, which stays whole in every pose.

### Duo geometry, measured

| pose | window | each region | zIndex | division |
|---|---|---|---|---|
| inner, flat | 951×669 | 951×635, stacked | 1 / 0 | `off` x456 w40 |
| inner, book | 951×669 | 456×635, one per page | 0 / 0 | **`on`** x456 w40 |
| cover | 466×678 | 382×644, stacked | 1 / 0 | none; 2 active occlusions |

The fold is 40pt at x 456–496. `GeometryProxy.size` excludes safe-area insets while
`reservedRegions` frames do not, which is why the region heights are 34pt short of the window.

### `verticalBarEdge` is not a pose signal

It reports `.trailing` in **all three** poses, including the closed cover display in portrait. It
never returns `.unspecified` and never flips to `.leading`. So it answers "which side, if you show
one," not "should you show one" — the decision to go vertical would have been entirely ours.

This is what ruled out the alternative design (a bar that moves to the leading/trailing edge
depending on pose). Measured on one beta simulator; the header documents `.unspecified` for
contexts where no vertical bar is used, so this may just be unimplemented in the beta.

### A cutout insets the whole height

`safeAreaInsets` applies a display cutout's full width down the entire scene, not just the rows it
occupies. On the cover display that is an 84pt trailing inset for a camera whose occlusion region
is `382,0 84x82` — the top corner only — and it pushed the bottom bar 42pt off center. The toolbar
takes `.ignoresSafeArea(.container, edges: .horizontal)`, which is safe only because the bar is
narrow and centered and so never reaches a cutout at either end.

## Moving between displays keeps the drawing (branch `resizability`)

On a Duo, folding or unfolding now resizes the canvas without erasing it. `ScreenReader` used to
report `ScreenMetrics` only once, from `didMoveToWindow`, so the drawing kept its launch size.
These are the things that cost time to work out.

### Why the bitmap is grow-only

Making `ScreenReader` reactive on its own would have been worse than the bug. `.screenChanged` set
`contextSideLength`, which called `BitmapContextClient.configure`, and that allocated a **new**
`CGContext` and dropped the old one, so every fold would have erased the drawing. The one-shot
reader was accidentally what protected the artwork.

So the path is split in two:

- `drawing.viewSize` follows the current screen. It only scales the spiral radius, so updating it
  live costs nothing.
- The bitmap only grows. `configure` became `ensureSideLength(_:screenScale:)`: a smaller or equal
  side is ignored, and a larger one draws the old image, centered, into the new context before
  swapping it in. The old image is drawn before the flip/scale transforms, in raw pixel space, so no
  y-flip is needed. The first `screenScale` sticks, because mixing scales would put old pixels at
  the wrong physical size. (Both Duo displays are @3x, so this never triggers there.)
- `RootFeature` keeps `contextSideLength = max(old, w, h)`, so it always equals the bitmap's side,
  not the current screen's. It stores `screenMetrics` and ignores repeated reports, so duplicates
  don't re-run `ensureSideLength` or `.deviceMotion(.start)`.
- `RootView.canvas` sizes the square from `max(contextSideLength, max(proxy.size))`. The square stays
  centered and overflows the screen, so a smaller display shows the middle of the drawing at 1:1
  instead of squashing the whole bitmap.

`ScreenReportingView` observes `windowScene.effectiveGeometry` with KVO, re-armed in every
`didMoveToWindow`. That alone was enough; the scene-delegate fallback wasn't needed. On the Duo the
inner display's `screen.bounds` is portrait (669×951) while the scene is landscape (951×669), which
`max(w, h)` doesn't care about. Closed → book → flat produced **one** report, not two.

### Nib points are already in square coordinates

Strokes were drawing off-center from the nib on non-square screens. When `viewSize` moved from
`DrawingView`'s own geometry (the square) to `ScreenMetrics` (the screen), the old
`convertViewPointToContextCoordinates` started shifting every point by
`(contextSideLength - viewSize) / 2`, which had always been zero before: 227pt on a 390×844 phone.
Nib points are already centered on `contextSideLength / 2`, so the conversion was removed.
`viewSize` means "the current screen" and is used only for the spiral radius. Don't use it for
coordinates.

### Tooling notes

- `BitmapContextClient.testValue` is its `liveValue`, so tests can draw into the real context and
  read pixels back (`BitmapContextClientTests`).
- The Xcode MCP's `DeviceInteractionInstallAndRun` rewrites `Padiddle.xcscheme` (debugger off,
  PosixSpawn launcher). Revert that before committing. `RunProject` leaves the scheme alone. On the
  Duo Padiddle simulator, device interaction captured only blank screenshots, so visual checks were
  done by eye.

## The drawing rotated with the UI instead of staying fixed (branch `resizability`)

The drawing sometimes counter-rotated the wrong way and kept its relationship with the toolbar
instead of the hardware. Found and fixed 2026-12-05 on iPhone Duo hardware.

### `interfaceOrientation` is already the new one in `viewWillTransition`

`CounterRotatingView.viewWillTransition` read `effectiveGeometry.interfaceOrientation` assuming it
was still the *pre*-rotation orientation. On the Duo it has already updated, so the rotation was
applied twice: launched in landscape-left (+90°), rotated to upside-down, and landed at -90° instead
of 180°. The resulting -180° delta also isn't covered by the shortest-path special case, hence the
spin the wrong way.

The fix derives the new transform from the view's current transform
(`transform.concatenating(targetTransform.inverted())`) rather than from the orientation, and the
transition's completion snaps to the settled orientation's counter-rotation as a backstop. Confirmed
on the Duo over 25 rotations through all four orientations, plus folding and unfolding; the backstop
never fired.

### The first-rotation squish is a debugger artifact

With the debugger attached over Wi-Fi, the first rotation after launch took about 1s instead of
0.33s: the system rotated a stretched snapshot of the whole screen, then showed the landscape UI
with the drawing still turned with it, and only then ran the counter-rotation. That's UIKit's
fallback when the app can't produce its new layout in time. It doesn't happen when launched from
the Home Screen without the debugger, nor on the simulator with or without it, so it was left
alone.

### The test pattern

`-DebugTestPattern YES` (an unchecked argument in the `Padiddle` scheme) fills the canvas with a
numbered grid, rings and diagonals at launch (`Drawing/TestPattern.swift`). Screen-record a
rotation and read off frames: cell numbers and the arrow give orientation, the diagonals give the
angle mid-animation, and the rings show any squish. It also stands in for a drawing while
persistence is missing.

## Dependency update to TCA 2 `main`, Clocks 2.0 and Ruby 4 (branch `resizability`)

Moved `TCA26` to the latest `main` along with everything else (SwiftFormat 0.64.7,
swift-package-list 5, Ruby 4.0.10, fastlane 2.242.0).

### TCA

- The `ComposableArchitecture1` / `ComposableArchitecture2` modules are gone. The 1.x-shaped surface
  is now the `ComposableArchitecture1` **package trait** on the `ComposableArchitecture` product,
  imported as plain `import ComposableArchitecture`.
- `TCA26` requires `swift-dependencies` on `branch: "clocks-2"` (and, transitively, `clocks-2` of
  swift-clocks, `protocol-case-paths` of swift-case-paths, `case-paths-2` of swift-navigation). Our
  exact 1.17.2 pin conflicted, and Xcode's Update to Latest Package Versions failed **silently**
  rather than reporting it. That branch doesn't carry the 1.17.2 macro fix we had pinned for.
- `TestExhaustivity.$current.withValue(.off)` → `withExhaustivity(.none)`.
- `.ifLet(\.destination, action: \.destination)` and `$store.scope(state:action:)` are deprecated in
  favor of the single-key-path forms `.ifLet(\.destination)` and `$store.scope(\.destination)`.

### Clocks 2.0

- `TestClock.checkSuspension()` (async) → `checkSleeps()` (sync, throws).
- **`ImmediateClock.sleep` no longer suspends** — it checks cancellation, moves `now`, and returns.
  Any `for await _ in clock.timer(…)` loop on an immediate clock now spins forever on the main
  actor, and the cancel that would stop it never gets to run. `RootFeatureTests.appLifecycle` hung
  the test run at 100% simulator CPU this way, via `DeviceMotionFeature`'s 60 Hz spin timer. Use
  `TestClock` for anything that starts a timer; `ImmediateClock` is still fine for one-shot sleeps.
- Switching that test to `TestClock` exposed an ordering race: `.deviceMotion.start` lands only
  after the async bitmap configuration, so receive it (with a timeout) before advancing the clock.

### Xcode package resolution

- After the bump, Xcode reported that `tca26` didn't declare the `ComposableArchitecture1` trait: its
  checkout was stuck on an old commit. Clearing the pins from `Package.resolved`, wiping the package
  caches, and restarting Xcode (more than once) fixed it.
- swift-package-list 5 renamed its config to `.swift-package-list.json` (schema v2), and the plugin
  had to be trusted again in Xcode.

### Ruby

- Ruby 3.4.4 under mise couldn't load OpenSSL after Homebrew moved to openssl@4. Ruby 4.0.10's
  prebuilt binary bundles its own OpenSSL.
- fastlane now declares the gems Ruby unbundled (abbrev, base64, benchmark, nkf, ostruct, …), so the
  `Gemfile` is back to just `gem 'fastlane'`.
- The `release` lane had a literal `???` placeholder for the app-specific password, which was a
  syntax error that broke every lane. It now requires `FASTLANE_APPLE_APPLICATION_SPECIFIC_PASSWORD`
  in the environment; see the 1Password item in [todo.md](todo.md).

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

**Fixed, confirmed on device 2026-12-06.** The cause was in the view, not the reducer chain: the
confirmation dialog's Erase button sent `.eraseButtonTapped` (which just reopens the dialog) instead
of `.destination(.clearConfirmation(.eraseDrawingTapped))`. On `main` the dialog was a
`ConfirmationDialogState` that mapped its own actions, and the hand-written buttons got the wrong
one in the port. The reducer now also clears `destination` on confirm. Covered by
`RootFeatureTests.confirmingEraseClearsTheBitmap` and
`ToolbarFeatureTests.eraseConfirmationAsksDelegateToErase`. The reducer tests can't see which
action the button sends; that was checked by hand.

## Hint re-triggers checked by hand

The two new re-trigger paths are covered by reasoning, not by a test that drives real view
lifecycle:

- foregrounding the app (`RootView`, `scenePhase == .active` → `try store.toolbar.hint.start()`)
- dismissing a sheet or popover over the toolbar (`ToolbarView`, `.onChange(of: store.destination)`)

Run on device 2026-12-06: the prompt reappears on both paths.

## Shared image was upside down, and ignored the interface orientation

Two bugs in `BitmapContextClient.renderedImageData`:

- **Flipped.** It drew the bitmap's `CGImage` into a `UIGraphicsImageRenderer` with
  `CGContext.draw(_:in:)`, which draws in Core Graphics' bottom-left-origin space inside UIKit's
  top-left-origin renderer context. Fixed by drawing through `UIImage(cgImage:).draw(in:)`.
- **Always hardware-portrait.** The canvas is counter-rotated to stay fixed to the hardware, so in
  landscape the drawing sits rotated relative to the UI. `main` rotated exports by the interface
  orientation (`DrawingViewModel.snapshot(_:destination:)`), and the rewrite dropped that. Now
  `CounterRotatingView` reports the orientation it counter-rotates against (on entering a window,
  and when each rotation finishes), `RootView` sends it as `.interfaceOrientationChanged` the same
  way it sends `.screenChanged`, and `RootFeature` stores it in `ToolbarFeature.State`, where the
  share button hands it to the renderer. The renderer rotates by
  `UIInterfaceOrientation.counterRotationAngle`, the same angle the canvas uses on screen. SwiftUI
  has no interface-orientation environment value of its own (`InterfaceOrientation` is for previews
  only), and the toolbar is a sibling of the canvas rather than inside it, so the value goes up to
  `RootFeature` and back down.

`BitmapContextClientTests.portraitExportIsNotFlipped` and `exportMatchesCounterRotation` fill the
drawing's top-left corner and check which corner of the PNG it lands in. The portrait test failed
before the flip fix.

The export also changes the color space: pure device-RGB red comes back as roughly `[255, 38, 0]`,
so the tests check for "roughly red" rather than exact bytes.

Verified on a real device on 2026-12-08: shares match the screen in each orientation.

## Persist the drawing across launches

The rewrite had dropped saving and restoring. `DrawingStorageClient` now keeps the drawing in
`Application Support/Drawing.png`, excluded from backup. It saves when recording stops, when the
scene leaves the foreground, and after an erase, and restores on the first screen report, before
motion starts.

- **Only changes are saved.** `BitmapContextClient.revision` counts strokes and erases. Without it,
  backgrounding the app before the restore finished would write a blank image over the drawing.
- **An older save can't replace a newer one.** Encoding runs off the bitmap's actor so strokes don't
  wait for it, which means saves can overlap. A blank PNG encodes much faster than a drawing, so
  erasing right after pausing could otherwise bring the old drawing back. `DrawingSaver` compares
  revisions.
- **One file for every display.** The old filename included the pixel size. On the Duo, a drawing
  saved on the inner display has to open on the cover, so the bitmap grows to fit it, and
  `.drawingRestored` updates `contextSideLength` to match.
- **Drawings from 2.x are deliberately not migrated.** 3.0 and 3.0.1 never saved the drawing, so a
  leftover 2.x file in Documents predates November 2025, and showing it now would look like a bug.
- **The canvas grew with an animation.** `LayerHostingView` hosts a standalone `CALayer`, which Core
  Animation animates by default, so on the Duo's cover the restored drawing slid into place. Its
  layout now runs with actions disabled. Confirmed fixed on the Duo 2026-12-23.
- Screenshot runs and `-DebugTestPattern YES` turn storage off, so they neither show nor overwrite
  the user's drawing.

## TCA 2 `main` as of 2026-12-24

- Nothing is cancelled automatically anymore ([#360](https://github.com/pointfreeco/TCA26/pull/360)).
  Before, a new task from the same place, or with the same `StoreTaskID`, cancelled the previous one,
  so each frame's drawing task could cancel the one before it.
- Sending an action, firing a trigger, or modifying state from a cancelled task now throws
  `CancellationError`.
- `Equatable` feature state now warns, because reading it can observe every change. None of our
  features needed it.
- After editing the pins in `Package.resolved` by hand, Xcode kept building the old checkouts until
  the project was reopened, and then needed File ▸ Packages to clear a stale checkout error.

## Action-log noise

### Root logging was silently off

`_logChanges()` only works inside a feature's `body`, where TCA has a debug configuration in scope.
`RootFeature._logChanges()` was called in the store's builder closure in `RootView`, where it does
nothing, so only `ToolbarFeature` was logging. It now runs in `RootFeature.body`, and the root's log
covers the toolbar too.

### Keeping per-frame work out of the log

With root logging on, ten seconds on the simulator logged 565 entries, 9 of them useful. Now it's
just the 9.

- Sending an action always logs. Triggers, bindings, `modify` and `onChange` log only when the state's
  debug snapshot changes. So `processMotion` is a `@Trigger`, not an action.
- `nibLocation`, `points` and `invalidateDrawingWhenThisChanges` are `@DebugSnapshotIgnored`.
  `TestStore` compares the same snapshot, so tests have to check those properties directly.
- Don't put a trailing `//` comment on a line with `@DebugSnapshotIgnored`. The macro copies it into
  the generated code, which then doesn't compile.
- Motion no longer emits a signpost every frame, because `RootFeature` only emits them for actions.

## The spin prompt returns on every recording without a spin

People don't get this app the first couple of times, so the spin prompt now shows whenever someone
records without spinning, not just until their first successful spin per launch.

- `HintFeature` observes `isRecording` for its whole lifetime. A successful spin used to end that.
- Yaw is measured from wherever the device pointed when motion updates started, so after one spin it
  can rest past the 90° threshold. Each recording therefore measures its turn from its own starting
  yaw. Otherwise the prompt would be dismissed before it ever showed.
- `RootFeature` restarts spin monitoring on the hint's `isRecordingChanged(true)`, not on the button
  tap, so a spin can't be detected before the hint is ready to hear about it.

## Erase confirmation is a popover, not a `confirmationDialog`

Erase lagged because SwiftUI runs a `confirmationDialog` button's action about 0.55 s after the
finger lifts, apparently once the dialog has finished dismissing. Our own path, from the action to
the cleared layer, took 20 to 30 ms. A button in a `.popover` runs its action within a few
milliseconds. Measured on the iPhone 18 Pro simulator, 2026-12-24.

On iOS, `arrowEdge` is the edge of the popover, not of the anchor as the documentation says. `.bottom`
puts the popover above the button. `.top` puts it below, where the toolbar leaves no room for it.
