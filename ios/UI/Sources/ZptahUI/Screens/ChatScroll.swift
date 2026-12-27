import SwiftUI
import UIKit

/// Decides where a chat is read from: held at its end until the user moves away from it, and earlier messages asked
/// for only once the user is near the top. Pure, so it can be tested without a screen.
struct ChatScroll: Equatable {
    struct Metrics: Equatable {
        /// How much of the content is above and below what is on screen.
        var above: CGFloat
        var below: CGFloat
        /// The height of the content, and of the part of the screen it shows in.
        var content: CGFloat
        var page: CGFloat
        /// A finger is on the list, or it still moves from one.
        var byHand: Bool
        /// VoiceOver or Switch Control is on, which move the list without a finger.
        var assisted = false

        /// Not at the end: short of it, or past it with an empty strip under the margin, as when the message box shrank.
        /// A chat that does not fill the page is at its top.
        var isOffEnd: Bool { below > ChatScroll.held || below < -ChatScroll.held && above > ChatScroll.held }
    }

    enum Step: Equatable { case none, toEnd, loadOlder }

    /// Closer to the end than this is the end, for a user who comes back to it: less than one line.
    static let slack: CGFloat = 20
    /// The end is held this close, for sizes that are not whole pixels.
    static let held: CGFloat = 1

    /// New messages are followed: the user is at the end and has not gone away from it.
    private(set) var follows = true
    private(set) var atEnd = true
    /// The chat has been shown at the place it opens at.
    private(set) var opened = false
    private var last: Metrics?
    /// Steps up in a row without a finger.
    private var climbed = 0
    /// The height of the list without messages.
    private var bare: CGFloat?

    /// What to do about where the list is now. Nothing is decided before there are messages.
    mutating func moved(to now: Metrics, isEmpty: Bool, opensAtTop: Bool, hasOlder: Bool, isLoading: Bool) -> Step {
        if isEmpty { bare = now.content }
        // The list tells its height before it has laid out the first messages too: still that of the empty list.
        guard !isEmpty, now.content != bare else { return .none }
        bare = nil
        let before = last
        last = now
        if before == nil { follows = !opensAtTop }
        atEnd = now.below <= Self.slack
        if atEnd || !follows { opened = true }
        let up = now.above - (before?.above ?? now.above)
        climbed = up < 0 ? climbed + 1 : 0
        if now.byHand {
            follows = atEnd
        } else if !follows {
            // A chat that opens at its first message is not held at its end just because it is short.
            if atEnd, up > 0 { follows = true }
        } else if now.isOffEnd {
            // The status bar or a keyboard moves it up. A step alone is the list correcting a height it had guessed.
            if climbed >= (now.assisted ? 1 : 3) { follows = false }
            // Still, or its size changed below: back to the end. On its way there already: left alone.
            else if climbed == 0, up == 0 || before?.content != now.content || before?.page != now.page { return .toEnd }
        }
        return hasOlder && !isLoading && takesOlder(at: now) ? .loadOlder : .none
    }

    /// Earlier messages are asked for, and put in, only here: near the top, or in a chat that does not fill the screen.
    /// Put in further down, the heights guessed for them would move what is being read.
    func takesOlder(at now: Metrics) -> Bool {
        now.above < now.page && (!follows || now.above + now.below <= Self.slack)
    }

    /// Held at the end, and not there.
    var isLate: Bool { opened && follows && last?.isOffEnd == true }

    /// The user asked for the end.
    mutating func jumpToEnd() { follows = true }
}

/// Reads and moves the scroll view around the chat. `ScrollViewReader` can do neither exactly: it does not say where
/// the list is or whether a finger moves it, and iOS 17 has no other API for it.
@MainActor
final class ScrollDriver {
    /// Kept here and not in the view: it changes with every frame of a scroll, and the view draws none of it.
    var scroll = ChatScroll()
    /// From the top of the list to the first message, while the row of earlier messages is above it.
    var aboveFirst: CGFloat = 0
    /// The row at the end is laid out.
    var endShown = false
    var fillsEnd = false
    /// Held at the end, and that is not there.
    var isEmptyAtEnd: Bool {
        guard !endShown, scroll.opened, scroll.follows, let now = metrics else { return false }
        return !now.byHand && !now.isOffEnd
    }
    /// Called after a change of the offset or of a size, once the layout that made it is done.
    var changed: (() -> Void)?
    /// What "Add to chat" does with selected text.
    var selected: ((SelectionMenu.Selected) -> (() -> Void)?)?
    private weak var view: UIScrollView?
    private var observers: [NSKeyValueObservation] = []
    private var waiting = false
    private var rechecks = false

    var metrics: ChatScroll.Metrics? {
        guard let view, view.bounds.height > 0 else { return nil }
        let inset = view.adjustedContentInset
        let page = view.bounds.height - inset.top - inset.bottom
        let above = view.contentOffset.y + inset.top
        return .init(above: above, below: view.contentSize.height - page - above, content: view.contentSize.height, page: page,
                     byHand: view.isTracking || view.isDragging || view.isDecelerating,
                     assisted: UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning)
    }

    /// Returns once earlier messages can be put in without a jump: the list is still, near its top.
    func restNearTop() async {
        var last: CGFloat?
        while let now = metrics {
            if !now.byHand, now.above == last, scroll.takesOlder(at: now) { return }
            last = now.above
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Moves the list by this much, within its content. Down is positive.
    func move(by distance: CGFloat) {
        guard let view, let now = metrics else { return }
        view.contentOffset.y += min(max(distance, -now.above), max(0, now.below))
    }

    /// Stops a list that still glides from a swipe. It would go on over a jump, and count as the user going away again.
    func stopGliding() {
        guard let view, view.isDecelerating, !view.isTracking else { return }
        view.setContentOffset(view.contentOffset, animated: false)
    }

    /// Returns when what was changed just now is laid out.
    func layout() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        view?.layoutIfNeeded()
    }

    /// Returns once the list has been scrolled down from `above`, and is laid out there. `ScrollViewReader` scrolls with
    /// a later update of the views, which may be after the next layout. `false` when it did not: there was nowhere to go.
    func landed(below above: CGFloat, within limit: Duration = .milliseconds(500)) async -> Bool {
        let end = ContinuousClock.now + limit
        while true {
            await layout()
            if let now = metrics, now.above > above + 1 { return true }
            guard view != nil, ContinuousClock.now < end else { return false }
            // Asleep and not in a loop, which could keep the views from being updated.
            try? await Task.sleep(for: .milliseconds(4))
        }
    }

    func attach(_ found: UIScrollView) {
        guard view !== found else { return }
        view = found
        let note: @Sendable () -> Void = { [weak self] in MainActor.assumeIsolated { self?.note() } }
        observers = [
            found.observe(\.contentOffset) { _, _ in note() },
            found.observe(\.contentSize) { _, _ in note() },
            found.observe(\.bounds) { _, _ in note() },
        ]
        note()
    }

    func note() {
        guard !waiting else { return }
        waiting = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            waiting = false
            changed?()
            // Held at the end and not there: looked at again once it may have come to rest.
            guard scroll.isLate, !rechecks else { return }
            rechecks = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.rechecks = false
                self?.note()
            }
        }
    }
}

/// Put behind the content of a scroll view; hands that scroll view to the driver.
struct ScrollProbe: UIViewRepresentable {
    let driver: ScrollDriver

    func makeUIView(context: Context) -> Probe { Probe(driver) }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView {
        private let driver: ScrollDriver

        init(_ driver: ScrollDriver) {
            self.driver = driver
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var up = superview
            while let view = up {
                if let scroll = view as? UIScrollView { return driver.attach(scroll) }
                up = view.superview
            }
        }
    }
}
