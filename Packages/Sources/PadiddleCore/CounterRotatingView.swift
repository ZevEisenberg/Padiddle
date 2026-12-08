import IssueReporting
import SwiftUI
import UIKit

extension View {
  /// - Parameter onInterfaceOrientationChange: Called with the interface orientation the content is
  ///   counter-rotated against: once it's in a window, and again after each rotation finishes.
  @ContentBuilder
  func counterRotating(
    longestSideLength: CGFloat,
    onInterfaceOrientationChange: @escaping (UIInterfaceOrientation) -> Void = { _ in }
  ) -> some View {
    CounterRotatingViewControllerRepresentable(
      longestSideLength: longestSideLength,
      onInterfaceOrientationChange: onInterfaceOrientationChange,
      content: self
    )
  }
}

private struct CounterRotatingViewControllerRepresentable<Content: View>: UIViewControllerRepresentable {
  let longestSideLength: CGFloat
  let onInterfaceOrientationChange: (UIInterfaceOrientation) -> Void
  let content: Content

  func makeUIViewController(
    context: Context
  ) -> CounterRotatingViewController<Content> {
    CounterRotatingViewController<Content>(
      longestSideLength: longestSideLength,
      onInterfaceOrientationChange: onInterfaceOrientationChange,
      content: content
    )
  }

  func updateUIViewController(
    _ uiViewController: CounterRotatingViewController<Content>,
    context: Context
  ) {
    uiViewController.contentViewController.rootView = content
    uiViewController.onInterfaceOrientationChange = onInterfaceOrientationChange
    for constraint in uiViewController.contentSizeConstraints {
      constraint.constant = longestSideLength
    }
  }
}

class CounterRotatingViewController<Content: View>: UIViewController {
  let longestSideLength: CGFloat
  var onInterfaceOrientationChange: (UIInterfaceOrientation) -> Void
  let contentViewController: UIHostingController<Content>
  private let windowNotifyingView = WindowNotifyingView()
  var contentSizeConstraints: [NSLayoutConstraint] = []

  init(
    longestSideLength: CGFloat,
    onInterfaceOrientationChange: @escaping (UIInterfaceOrientation) -> Void,
    content: Content
  ) {
    self.longestSideLength = longestSideLength
    self.onInterfaceOrientationChange = onInterfaceOrientationChange
    self.contentViewController = UIHostingController(rootView: content)
    contentViewController.safeAreaRegions = []
    super.init(nibName: nil, bundle: nil)
  }

  override func viewDidLoad() {
    view.addSubview(windowNotifyingView)
    windowNotifyingView.frame = view.bounds
    windowNotifyingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    windowNotifyingView.isHidden = true

    contentViewController.willMove(toParent: self)
    view.addSubview(contentViewController.view)

    contentViewController.view.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      contentViewController.view.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      contentViewController.view.centerYAnchor.constraint(equalTo: view.centerYAnchor),
    ])

    contentSizeConstraints = [
      contentViewController.view.widthAnchor.constraint(equalToConstant: longestSideLength),
      contentViewController.view.heightAnchor.constraint(equalToConstant: longestSideLength),
    ]
    NSLayoutConstraint.activate(contentSizeConstraints)

    contentViewController.didMove(toParent: self)

    windowNotifyingView.didMoveToWindowCallback = { [weak self] window in
      guard let self, let window else {
        return
      }

      guard let statusBarOrientation = window.windowScene?.effectiveGeometry.interfaceOrientation else {
        fatalError("status bar orientation should never be unavailable when the window is non-nil")
      }
      contentViewController.view.transform = statusBarOrientation.counterRotatingTransform
      onInterfaceOrientationChange(statusBarOrientation)
    }

    super.viewDidLoad()
  }

  override func viewWillTransition(
    to size: CGSize,
    with coordinator: any UIViewControllerTransitionCoordinator
  ) {
    // Amount of rotation relative to the previous interface orientation.
    let targetTransform = coordinator.targetTransform

    // Undo the interface rotation on top of the current counter-rotation. Deliberately not derived
    // from `effectiveGeometry.interfaceOrientation`: by the time this is called, the scene can
    // already report the *new* orientation (seen on the iPhone Duo), and treating that as the old
    // one applies the rotation twice. The current transform is always the old counter-rotation.
    let newTransform = contentViewController.view.transform.concatenating(targetTransform.inverted())

    let oldAngle = contentViewController.view.transform.angle.zeroIfCloseToZero
    let newAngle = newTransform.angle.zeroIfCloseToZero
    let delta = newAngle - oldAngle

    coordinator.animate(alongsideTransition: { _ in
      // Note: though this is not explicitly a keyframe animation context, adding keyframes seems to work fine, so let's go with it I guess!
      UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.5) {
        // The midpoint of the two-step rotation animation
        var average = (oldAngle + newAngle) / 2

        // Handle two edge cases that cause undesirable reverse counter-rotation,
        // where the counter-rotating view makes a full 360° or 270° rotation
        // instead of taking the 180° or 90° shortest path.
        // The edge cases are as follows:
        //     1. if the delta is +180° (+π rad)
        //     2. if the delta is ±270° (±3π/2 rad)
        // In both cases, we subtract 180° (π rad) so it will take the shortest path.
        if delta.closeEnough(to: .pi) || abs(delta).closeEnough(to: 3 * .pi / 2) {
          average -= .pi
        }

        self.contentViewController.view.transform = CGAffineTransform(rotationAngle: average.zeroIfCloseToZero)
      }

      UIView.addKeyframe(withRelativeStartTime: 0.5, relativeDuration: 0.5) {
        self.contentViewController.view.transform = newTransform
      }
    }, completion: { [weak self] _ in
      guard let self else {
        return
      }
      guard let after = view.window?.windowScene?.effectiveGeometry.interfaceOrientation,
            after != .unknown
      else {
        return
      }
      // Backstop: once the transition is over, the orientation is settled, so snap to its
      // counter-rotation if anything above went wrong.
      let expected = after.counterRotatingTransform
      if !expected.angle.isSameRotation(as: contentViewController.view.transform.angle) {
        contentViewController.view.transform = expected
      }
      onInterfaceOrientationChange(after)
    })
  }

  @available(*, unavailable)
  required init?(coder aDecoder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}

private final class WindowNotifyingView: UIView {
  var didMoveToWindowCallback: ((UIWindow?) -> Void) = unimplemented("\(WindowNotifyingView.self).didMoveToWindowCallback")

  override func didMoveToWindow() {
    didMoveToWindowCallback(window)
    super.didMoveToWindow()
  }
}

extension UIInterfaceOrientation {
  /// How far the drawing is rotated relative to the interface, in radians, so that it stays fixed
  /// to the hardware. Exports rotate by the same angle so they match what's on screen.
  var counterRotationAngle: CGFloat {
    switch self {
    case .portrait,
         .unknown:
      return 0
    case .portraitUpsideDown:
      return .pi
    case .landscapeLeft:
      return .pi / 2
    case .landscapeRight:
      return -.pi / 2
    @unknown default:
      assertionFailure("Unknown status bar orientation \(readableName)")
      return 0
    }
  }
}

private extension UIInterfaceOrientation {
  var counterRotatingTransform: CGAffineTransform {
    CGAffineTransform(rotationAngle: counterRotationAngle)
  }
}

private extension CGFloat {
  /// Whether two angles in radians are the same rotation, so +180° and -180° count as equal.
  func isSameRotation(as other: CGFloat) -> Bool {
    Foundation.remainder(self - other, 2 * .pi).zeroIfCloseToZero == 0
  }
}

private extension UIInterfaceOrientation {
  var readableName: String {
    switch self {
    case .unknown:
      return "Unknown"
    case .portrait:
      return "Portrait"
    case .portraitUpsideDown:
      return "PortraitUpsideDown"
    case .landscapeLeft:
      return "LandscapeLeft"
    case .landscapeRight:
      return "LandscapeRight"
    @unknown default:
      assertionFailure("Unknown orientation \(self)")
      return "Unknown orientation \(rawValue)"
    }
  }
}
