import ComposableArchitecture
import Models
import SwiftUI
import Utilities

let brushDiameter = 12.0

@Feature
struct DrawingFeature {
  struct State {
    @Trigger var erase

    /// Moves the nib, and draws if recording. This is a trigger because it fires on every frame, and
    /// `_logChanges()` logs every action, but logs a trigger only if it changes the debug snapshot.
    @Trigger<PadiddleDeviceMotion> var processMotion

    /// Saves the drawing for the next launch, if it has changed.
    @Trigger var save

    var contextSideLength: CGFloat = 0

    // The `@DebugSnapshotIgnored` properties change every frame, which would flood `_logChanges()`.

    /// Where the nib is right now, relative to the center point.
    @DebugSnapshotIgnored
    var nibLocation: CGPoint = .zero

    var needToMoveNibToNewStartLocation = true

    /// A rolling buffer of the last _n_ points recorded. Used for Bézier path smoothing.
    @DebugSnapshotIgnored
    var points = Array(repeating: CGPoint.zero, count: 4)

    /// The size of the drawing view in points.
    var viewSize: CGSize?

    @DebugSnapshotIgnored
    var invalidateDrawingWhenThisChanges: Int = 0
  }

  enum Action {
    case onAppear

    /// The saved drawing is in the bitmap, which may have grown to fit it.
    case drawingRestored(contextSideLength: CGFloat)

    #if DEBUG
    /// Replaces the drawing with the static calibration image. See `TestPattern`.
    case drawTestPattern
    #endif
  }

  @Dependency(\.bitmapContextClient)
  private var bitmapContext

  @Dependency(\.drawingLayerClient.layer)
  private var drawingLayer

  @Dependency(\.drawingStorage)
  private var drawingStorage

  @Dependency(\.deviceMotionClient)
  private var motionClient

  @Dependency(\.imageIO)
  private var imageIO

  @SharedReader(.isRecording)
  private var isRecording

  @SharedReader(.colorGenerator)
  private var colorGenerator

  var body: some FeatureProtocol<State, Action> {
    Update { state, action in
      switch action {
      case .onAppear:
        // `viewSize` deliberately isn't read from this view's own geometry. The canvas sits behind
        // an `ArrangementView`, and on a folded device an arrangement lays its children out inside
        // a single page, so this view's proxy would report half the display. `RootFeature` sets
        // `viewSize` from the screen metrics instead, which stay whole in every pose.
        if UserDefaults.standard.bool(forKey: "FASTLANE_SNAPSHOT") {
          store.addTask { [drawingLayer] in
            let sideLength = await Int(bitmapContext.contextSideLength * bitmapContext.screenScale)
            let image = try imageIO.fetchImage(sideLengthPixels: sideLength)
            CATransaction.withoutAnimation {
              drawingLayer().contents = image
            }
          }
        }

      case .drawingRestored(let contextSideLength):
        // The screen may have changed while the drawing was loading, so don't shrink.
        state.contextSideLength = max(state.contextSideLength, contextSideLength)
        store.addTask { [drawingLayer, bitmapContext] in
          let image = await bitmapContext.contextOperation { $0.makeImage() }
          CATransaction.withoutAnimation {
            drawingLayer().contents = image
          }
        }

      #if DEBUG
      case .drawTestPattern:
        let sideLength = state.contextSideLength
        store.addTask { [bitmapContext, drawingLayer] in
          let image = await bitmapContext.contextOperation { context in
            TestPattern.draw(in: context, sideLength: sideLength)
            return context.makeImage()
          }
          CATransaction.withoutAnimation {
            drawingLayer().contents = image
          }
        }
      #endif
      }
    }
    .onChange(of: store.invalidateDrawingWhenThisChanges) { _, _, _ in
      store.addTask {
        if let deviceMotion = await motionClient.deviceMotion() {
          try store.processMotion(deviceMotion)
        }
      }
    }
    .onTrigger(store.processMotion) { motion, state in
      guard let viewSize = state.viewSize else {
        return
      }

      // Uncomment to record new drawing data
      //      if isRecording {
      //        let motionData = try! JSONEncoder().encode(motion)
      //        print("motionLog:", String(decoding: motionData, as: UTF8.self))
      //      }

      let zRotation = motion.rotationRateZ
      let maxRadius = max(viewSize.width, viewSize.height) / 2
      let radius = maxRadius / 30 * abs(zRotation)

      // Yaw is on the range [-π...π]. Remap to [0...π]
      let theta = motion.attitudeYaw + .pi

      let coordinate = ColorGenerator.Coordinate(
        radius: radius,
        theta: theta,
        maxRadius: maxRadius
      )

      let contextSideLength = state.contextSideLength
      let x = radius * cos(theta) + contextSideLength / 2
      let y = radius * sin(theta) + contextSideLength / 2
      let point = CGPoint(x: x, y: y)

      state.nibLocation = point
      if isRecording {
        if state.needToMoveNibToNewStartLocation {
          state.restart(at: point)
          state.needToMoveNibToNewStartLocation = false
        } else {
          state.addPoint(point)
        }

        let points = state.points
        store.addTask { [bitmapContext, colorGenerator, drawingLayer] in
          let image = await bitmapContext.draw { context in
            let pathSegment = CGPath.smoothedPathSegment(points: points)
            context.addPath(pathSegment)
            if let color = colorGenerator.color(at: coordinate).cgColor {
              context.setStrokeColor(color)
            }
            context.strokePath()
          }
          CATransaction.withoutAnimation {
            drawingLayer().contents = image
          }
        }
      } else {
        state.needToMoveNibToNewStartLocation = true
      }
    }
    .onTrigger(store.erase) { _ in
      store.addTask { [drawingLayer, bitmapContext, drawingStorage] in
        await bitmapContext.eraseDrawing()
        let image = await bitmapContext.contextOperation { $0.makeImage() }
        CATransaction.withoutAnimation {
          drawingLayer().contents = image
        }

        await drawingStorage.saveInBackgroundTask(bitmapContext)
      }
    }
    .onTrigger(store.save) { _ in
      store.addTask { [bitmapContext, drawingStorage] in
        await drawingStorage.saveInBackgroundTask(bitmapContext)
      }
    }
  }
}

// Points are already in context coordinates: `processMotion` centers them on the square context,
// not on `viewSize`, which is the (usually non-square) screen.
extension DrawingFeature.State {
  mutating func addPoint(_ point: CGPoint) {
    let distance = CGPoint.distanceBetween(points[3], point)
    if distance > 2.25 {
      points.removeFirst()
      points.append(point)
    }
  }

  mutating func restart(at point: CGPoint) {
    points = Array(repeating: point, count: points.count)
  }
}

struct DrawingView: View {
  let store: StoreOf<DrawingFeature>

  @Dependency(\.drawingLayerClient.layer)
  private var drawingLayer

  var body: some View {
    GeometryReader { _ in
      TimelineView(.animation) { context in
        LayerHostingViewRepresentable(hostedLayer: drawingLayer())
          .onChange(of: context.date) { _, _ in
            @Bindable var store = store
            $store.invalidateDrawingWhenThisChanges.wrappedValue &+= 1 // wrapping increment
          }
      }
      .overlay(alignment: .topLeading) {
        Circle()
          .stroke(Color(UIColor.systemBackground), lineWidth: 1)
          .fill(Color(UIColor.label))
          .frame(width: brushDiameter)
          .alignmentGuide(.top) { $0[VerticalAlignment.center] }
          .alignmentGuide(.leading) { $0[HorizontalAlignment.center] }
          .offset(store.nibLocation)
      }
      .onAppear {
        store.send(.onAppear)
      }
    }
  }
}

@DependencyClient
struct DrawingLayerClient: DependencyKey {
  var layer: @Sendable () -> CALayer = { CALayer() }

  static var testValue: Self {
    liveValue
  }
}

extension DrawingLayerClient {
  static var liveValue: Self {
    MainActor.assertIsolated()
    nonisolated(unsafe) let layer = CALayer()
    return Self(layer: { layer })
  }
}

extension DependencyValues {
  var drawingLayerClient: DrawingLayerClient {
    get { self[DrawingLayerClient.self] }
    set { self[DrawingLayerClient.self] = newValue }
  }
}

extension CATransaction {
  static func withoutAnimation(_ block: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    block()
    CATransaction.commit()
  }
}

#Preview {
  DrawingView(
    store: .init(
      initialState: .init(
        nibLocation: CGPoint(x: 0, y: 0)
      )
    ) {
      DrawingFeature()
    }
  )
}
