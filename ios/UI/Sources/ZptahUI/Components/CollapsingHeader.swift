import SwiftUI
import UIKit

/// What the header of a tab screen shows, from how its list is scrolled.
///
/// At the top it is the whole header. Further down only a small title stays. A short scroll back up brings the whole
/// header and the filters back, floating over the list: in a long list the top can be many screens away, and the
/// filters have to stay in reach. The header lies over the list and the list keeps its insets, so nothing under it
/// moves when it changes.
struct HeaderCollapse: Equatable {
    enum Mode: Equatable { case expanded, compact, revealed }

    /// Past this the large title is under the header.
    static let collapseAt: CGFloat = 48
    /// Where the floating filters give way to the ones in the list.
    static let filtersAt: CGFloat = 60
    /// A list that scrolls less than this keeps its header: it would gain next to nothing, and only flicker.
    static let shortest: CGFloat = 96
    /// How far a finger goes up before the header comes back, and down before it leaves again.
    static let reveal: CGFloat = 24
    static let hide: CGFloat = 12

    private(set) var mode = Mode.expanded
    private var last: CGFloat = 0
    /// How far the list went in one direction.
    private var travel: CGFloat = 0

    /// `offset` is how far the list is from its top, `range` how far it can go. What rubber-bands beyond either end,
    /// as pull to refresh does, counts as the end. `byUser` is false when the list moved by itself.
    mutating func scrolled(to offset: CGFloat, range: CGFloat, byUser: Bool) {
        let y = min(max(offset, 0), max(range, 0))
        let delta = y - last
        last = y
        guard range >= Self.shortest, y > (mode == .revealed ? Self.filtersAt : Self.collapseAt) else {
            mode = .expanded
            travel = 0
            return
        }
        guard mode != .expanded else {
            mode = .compact
            travel = 0
            return
        }
        guard byUser, delta != 0 else { return }
        travel = (travel < 0) == (delta < 0) ? travel + delta : delta
        if travel <= -Self.reveal { mode = .revealed }
        if travel >= Self.hide { mode = .compact }
    }
}

/// Read by the header alone, so scrolling draws nothing else again.
@MainActor @Observable final class HeaderScroll {
    private(set) var mode = HeaderCollapse.Mode.expanded
    @ObservationIgnored private var collapse = HeaderCollapse()

    func scrolled(to offset: CGFloat, range: CGFloat, byUser: Bool) {
        collapse.scrolled(to: offset, range: range, byUser: byUser)
        if mode != collapse.mode { mode = collapse.mode }
    }
}

/// Placed in the content of a `ScrollView`, reports where it is scrolled to. iOS 17 has no other exact way to ask.
struct ScrollReporter: UIViewRepresentable {
    let report: @MainActor (_ offset: CGFloat, _ range: CGFloat, _ byUser: Bool) -> Void

    func makeUIView(context: Context) -> Probe { Probe(report) }
    func updateUIView(_ view: Probe, context: Context) { view.report = report }

    final class Probe: UIView {
        var report: @MainActor (CGFloat, CGFloat, Bool) -> Void
        private var observers: [NSKeyValueObservation] = []
        private weak var list: UIScrollView?

        init(_ report: @escaping @MainActor (CGFloat, CGFloat, Bool) -> Void) {
            self.report = report
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var view = superview
            while let found = view, !(found is UIScrollView) { view = found.superview }
            guard let scroll = view as? UIScrollView, scroll !== list else { return }
            list = scroll
            observers = [
                scroll.observe(\.contentOffset) { [weak self] list, _ in self?.read(list) },
                scroll.observe(\.contentSize) { [weak self] list, _ in self?.read(list) },
            ]
        }

        private func read(_ list: UIScrollView) {
            let inset = list.adjustedContentInset
            let offset = list.contentOffset.y + inset.top
            let range = list.contentSize.height + inset.top + inset.bottom - list.bounds.height
            let byUser = list.isTracking || list.isDecelerating
            // The list moves during layout too, where state must not change.
            DispatchQueue.main.async { [weak self] in self?.report(offset, range, byUser) }
        }
    }
}

/// The header of a tab screen: whole, a small title, or whole with the filters under it.
struct TabHeader: View {
    let title: String
    let header: WorkspaceHeader
    let filters: AnyView?
    let scroll: HeaderScroll
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        // VoiceOver reads the page as a list of things: they stay where they are.
        let mode = voiceOver ? .expanded : scroll.mode
        VStack(spacing: 0) {
            if mode == .compact {
                small
            } else {
                header
                if mode == .revealed, let filters {
                    filters
                        .padding(.horizontal, Metric.margin)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        // Clear of where the fade lets the list through.
                        .padding(.bottom, 10)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("floating-filters")
                        .transition(.opacity)
                }
            }
        }
        .background { HeaderFade() }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: mode)
    }

    private var small: some View {
        HStack(spacing: 6) {
            if header.computer.status != .online { Circle().fill(header.computer.status.color).frame(width: 8, height: 8) }
            Text(title).type(.headline).lineLimit(1)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(maxWidth: .infinity, minHeight: 32)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(header.computer.status == .online ? title : "\(title), \(header.computer.status.label)")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("compact-title")
        .transition(.opacity)
    }
}
