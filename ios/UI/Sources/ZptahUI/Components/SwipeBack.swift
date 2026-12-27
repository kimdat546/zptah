import SwiftUI
import UIKit

extension View {
    /// Keeps the swipe from the left edge on a page whose navigation bar is hidden (the design draws its own header).
    func swipeToGoBack(_ enabled: Bool = true) -> some View { background { SwipeBack(enabled: enabled).accessibilityHidden(true) } }
}

private struct SwipeBack: UIViewControllerRepresentable {
    /// False while leaving would lose something, so only the back button, which asks, leaves.
    var enabled = true

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.enabled = enabled }

    /// Stands in for the system's delegate of the recognizers that go back, which refuse while the bar is hidden. From
    /// iOS 26 there are two: the one of the edge, and one for the whole page that takes the swipe when the first does
    /// not. Both are limited to the edge here, or a swipe anywhere would leave.
    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        /// How far from the left edge a swipe may start.
        private static let edge: CGFloat = 24
        private var previous: [(gesture: UIGestureRecognizer, delegate: UIGestureRecognizerDelegate?)] = []
        var enabled = true

        private var gestures: [UIGestureRecognizer] {
            var all = [navigationController?.interactivePopGestureRecognizer]
            if #available(iOS 26, *) { all.append(navigationController?.interactiveContentPopGestureRecognizer) }
            return all.compactMap { $0 }
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            for gesture in gestures where gesture.delegate !== self {
                previous.append((gesture, gesture.delegate))
                gesture.delegate = self
                gesture.isEnabled = true
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            for (gesture, delegate) in previous where gesture.delegate === self { gesture.delegate = delegate }
            previous = []
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touch.location(in: navigationController?.view).x <= Self.edge
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            enabled && (navigationController?.viewControllers.count ?? 0) > 1
        }

        /// A block of code that scrolls sideways reaches the edge: there the swipe goes back and the block waits.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}
