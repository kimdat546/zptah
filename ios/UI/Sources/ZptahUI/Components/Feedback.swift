import SwiftUI
import UIKit

/// The light taps the phone gives: when the tab changes and when a message is sent. Nothing else taps.
@MainActor public enum Haptics {
    public enum Kind: String, CaseIterable, Sendable { case tabChange, send }

    /// How often each was asked for since the app started, for the tests: a simulator cannot be felt.
    public private(set) static var played: [Kind: Int] = [:]
    private static let generator = UIImpactFeedbackGenerator(style: .light)

    static func play(_ kind: Kind) {
        played[kind, default: 0] += 1
        generator.impactOccurred()
    }
}

/// A pressed button or row sinks a little. Every button style of the app uses this one, and it stays put with Reduce
/// Motion, where the styles' change of colour or opacity is what says it is pressed.
struct Sink: ViewModifier {
    enum Depth: CGFloat {
        /// Buttons, pills, chips and tabs.
        case button = 0.97
        /// Rows: as wide as the screen, so the same share would move their edges much further.
        case row = 0.98
    }

    let isPressed: Bool
    var depth = Depth.button
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func scale(pressed: Bool, depth: Depth, reduceMotion: Bool) -> CGFloat { pressed && !reduceMotion ? depth.rawValue : 1 }

    func body(content: Content) -> some View {
        content
            .scaleEffect(Self.scale(pressed: isPressed, depth: depth, reduceMotion: reduceMotion))
            .animation(.easeOut(duration: 0.12), value: isPressed)
    }
}

/// The press and hold of a row that is not a button (it swipes), with the sink and the light of a pressed row.
private struct HoldSink: ViewModifier {
    let action: () -> Void
    @State private var down = false
    @State private var waiting: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .modifier(Sink(isPressed: down, depth: .row))
            .background(down ? Color.white.opacity(0.05) : .clear)
            .onLongPressGesture(perform: action) { pressing in
                waiting?.cancel()
                guard pressing else { down = false; return }
                // A moment later, as the system does for a button: a finger that starts to scroll presses nothing.
                waiting = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(100))
                    if !Task.isCancelled { down = true }
                }
            }
    }
}

extension View {
    func sinks(_ isPressed: Bool, depth: Sink.Depth = .button) -> some View { modifier(Sink(isPressed: isPressed, depth: depth)) }

    /// A long press that shows the row under the finger sinking.
    func onHoldSinking(perform action: @escaping () -> Void) -> some View { modifier(HoldSink(action: action)) }
}
