import SwiftUI
import UIKit
import ZptahUI

/// `-measure YES`: where the message box and the chat are scrolled to, for the UI tests, as the label of an invisible
/// element. Read from UIKit's own views each time it is asked for, so it says what is on screen and not what was meant.
struct ScrollMeasure: UIViewRepresentable {
    func makeUIView(context: Context) -> Meter { Meter() }
    func updateUIView(_ view: Meter, context: Context) {}

    final class Meter: UIView {
        init() {
            super.init(frame: .zero)
            isAccessibilityElement = true
            accessibilityIdentifier = "measure"
            isUserInteractionEnabled = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        private static func isList(_ view: UIScrollView) -> Bool { !(view is UITextView) && view.bounds.width > 300 && view.bounds.height > 300 }

        private func below(_ list: UIScrollView) -> CGFloat {
            list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.maxY
        }

        private func views<T: UIView>(_ type: T.Type) -> [T] {
            var found: [T] = []
            func walk(_ view: UIView) {
                if let view = view as? T { found.append(view) }
                view.subviews.forEach(walk)
            }
            if let window { walk(window) }
            return found
        }

        override var accessibilityLabel: String? {
            get {
                var values: [String: Double] = [:]
                for kind in Haptics.Kind.allCases { values["haptic-\(kind.rawValue)"] = Double(Haptics.played[kind] ?? 0) }
                if let list = views(UIScrollView.self).last(where: Self.isList) {
                    values["below"] = below(list)
                    values["above"] = list.contentOffset.y + list.adjustedContentInset.top
                    values["content"] = list.contentSize.height
                    values["page"] = list.bounds.height - list.adjustedContentInset.top - list.adjustedContentInset.bottom
                }
                if let box = views(UITextView.self).last {
                    box.layoutIfNeeded()
                    // What can be seen of the words: the box, or the mask that keeps its margin.
                    let seen = box.layer.mask?.frame ?? box.bounds
                    values["boxHeight"] = box.bounds.height
                    values["boxOffset"] = box.contentOffset.y
                    values["boxContent"] = box.contentSize.height
                    values["boxScrolls"] = box.isScrollEnabled ? 1 : 0
                    values["marginTop"] = box.textContainerInset.top
                    values["marginBottom"] = box.textContainerInset.bottom
                    if let place = box.selectedTextRange?.end {
                        let cursor = box.caretRect(for: place)
                        values["cursorHeight"] = cursor.height
                        // Positive: inside. To the edge of the box, and to the edge of what is drawn.
                        values["underCursor"] = box.bounds.maxY - cursor.maxY
                        values["overCursor"] = cursor.minY - box.bounds.minY
                        values["seenUnderCursor"] = seen.maxY - cursor.maxY
                        values["seenOverCursor"] = cursor.minY - seen.minY
                    }
                }
                let data = try? JSONSerialization.data(withJSONObject: values.mapValues { ($0 * 100).rounded() / 100 }, options: .sortedKeys)
                return data.flatMap { String(data: $0, encoding: .utf8) }
            }
            set {}
        }
    }
}
